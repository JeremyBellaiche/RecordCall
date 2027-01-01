import Foundation
import RecordCallAudio
import RecordCallCore

enum TranscriptionQueueError: Error {
    case meetingNotFound
    case notTranscribed
    case invalidWebhookURL
}

enum TranscriptionOutcome: Sendable {
    /// Transcript written; `webhookFailed` if sending to the (optional) webhook failed.
    case done(Meeting, webhookFailed: Bool)
    case failed(Meeting?, Error)
}

/// Transcribes meetings one by one, in order of arrival, and writes the results.
actor TranscriptionQueue {
    static let transcriptFileName = "transcription.md"

    private let engine: WhisperEngine
    private let voices: VoiceRecognizer
    private let store: MeetingStore
    private let settings: AppSettings
    private let sender: WebhookSender
    private let onFinished: @Sendable (URL, TranscriptionOutcome) -> Void

    private var waiting: [URL] = []
    private var draining = false
    /// While paused, no new meeting is started; the one in progress finishes.
    private var paused = false
    private var current: URL?

    init(
        engine: WhisperEngine,
        voices: VoiceRecognizer = VoiceRecognizer(),
        store: MeetingStore,
        settings: AppSettings,
        sender: WebhookSender = WebhookSender(transport: URLSessionTransport()),
        onFinished: @Sendable @escaping (URL, TranscriptionOutcome) -> Void
    ) {
        self.engine = engine
        self.voices = voices
        self.store = store
        self.settings = settings
        self.sender = sender
        self.onFinished = onFinished
    }

    var isBusy: Bool { draining }

    /// A meeting is being transcribed right now.
    var isTranscribing: Bool { current != nil }

    /// Live transcription uses Whisper during a call: the queue waits, so that two
    /// models never run at once.
    func setPaused(_ paused: Bool) {
        self.paused = paused
        guard !paused, !draining, !waiting.isEmpty else { return }
        draining = true
        Task { await self.drain() }
    }

    func enqueue(folder: URL) {
        guard !waiting.contains(folder) else { return }
        waiting.append(folder)
        guard !draining, !paused else { return }
        draining = true
        Task { await self.drain() }
    }

    private func drain() async {
        while !waiting.isEmpty, !paused {
            let folder = waiting.removeFirst()
            current = folder
            defer { current = nil }
            do {
                var meeting = try await transcribe(folder: folder)
                var webhookFailed = false
                // The webhook is optional: its failure never calls the local transcript into question.
                if WebhookURL.validate(settings.webhookURL) != nil {
                    do {
                        meeting = try await sendWebhook(folder: folder)
                    } catch {
                        NSLog("RecordCall : webhook en échec : %@", String(describing: error))
                        webhookFailed = true
                    }
                }
                onFinished(folder, .done(meeting, webhookFailed: webhookFailed))
            } catch {
                var failed = store.load(folder: folder)
                failed?.status = .failed
                if let failed { try? store.save(failed, in: folder) }
                onFinished(folder, .failed(failed, error))
            }
        }
        draining = false
    }

    /// Sends (or resends) a meeting's transcript to the configured webhook.
    @discardableResult
    func sendWebhook(folder: URL) async throws -> Meeting {
        guard let url = WebhookURL.validate(settings.webhookURL) else { throw TranscriptionQueueError.invalidWebhookURL }
        guard var meeting = store.load(folder: folder) else { throw TranscriptionQueueError.meetingNotFound }
        guard meeting.status == .transcribed else { throw TranscriptionQueueError.notTranscribed }
        let markdown = (try? String(contentsOf: folder.appendingPathComponent(Self.transcriptFileName), encoding: .utf8))
            ?? MarkdownRenderer.render(meeting)
        try await sender.send(WebhookPayload(meeting: meeting, markdown: markdown), to: url)
        meeting.webhookDelivered = true
        try store.save(meeting, in: folder)
        return meeting
    }

    private func transcribe(folder: URL) async throws -> Meeting {
        guard var meeting = store.load(folder: folder) else { throw TranscriptionQueueError.meetingNotFound }
        // Never download the selected model while another one is already on disk: use that one.
        let onDisk = Set(ModelCatalog.all.filter { engine.isDownloaded($0) }.map(\.id))
        let usableID = ModelCatalog.usableID(selected: settings.modelID, downloaded: onDisk)
        if usableID != settings.modelID { settings.modelID = usableID }
        let model = ModelCatalog.model(id: usableID) ?? ModelCatalog.all[1]
        let language = settings.language
        let (rawMic, system) = try AudioFinalizer.loadChannels(folder.appendingPathComponent(AudioFiles.output))
        // On speakerphone, the microphone picks up the others again: we remove this bleed, otherwise
        // their sentences are transcribed a second time under "Me".
        let mic = EchoSuppressor.clean(mic: rawMic, system: system)

        // A silent track is not sent to the model: Whisper makes up text on silence.
        let micResult = SilenceCheck.isSilent(mic) ? nil : try await engine.transcribe(mic, model: model, language: language)
        let systemResult = SilenceCheck.isSilent(system) ? nil : try await engine.transcribe(system, model: model, language: language)

        var systemSegments = TranscriptMerger.removingSegmentsOverSilence(systemResult?.segments ?? [], samples: system)
        // Who is speaking, among the others? Without an answer (model unavailable, offline on
        // first use), the transcript simply stays under "Others".
        if !systemSegments.isEmpty {
            do {
                systemSegments = VoiceAttribution.assign(systemSegments, turns: try await voices.turns(in: system))
            } catch {
                NSLog("RecordCall : reconnaissance des voix en échec : %@", String(describing: error))
            }
        }
        let micSegments = TranscriptMerger.removingEcho(
            mic: TranscriptMerger.removingSegmentsOverSilence(micResult?.segments ?? [], samples: mic),
            system: systemSegments
        )

        meeting.segments = TranscriptMerger.merge(mic: micSegments, system: systemSegments)
        meeting.language = TranscriptMerger.language(
            setting: language,
            micDetected: micSegments.isEmpty ? nil : micResult?.language,
            systemDetected: systemSegments.isEmpty ? nil : systemResult?.language
        )
        meeting.status = .transcribed
        meeting.webhookDelivered = false
        // A new transcription renumbers the voices: the names given before no longer apply.
        meeting.speakerNames = nil

        try MarkdownRenderer.render(meeting)
            .write(to: folder.appendingPathComponent(Self.transcriptFileName), atomically: true, encoding: .utf8)
        try store.save(meeting, in: folder)
        return meeting
    }
}

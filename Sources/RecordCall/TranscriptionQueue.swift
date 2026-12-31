import Foundation
import RecordCallAudio
import RecordCallCore

enum TranscriptionQueueError: Error {
    case meetingNotFound
    case notTranscribed
    case invalidWebhookURL
}

enum TranscriptionOutcome: Sendable {
    /// Transcription écrite ; `webhookFailed` si l'envoi au webhook (optionnel) a échoué.
    case done(Meeting, webhookFailed: Bool)
    case failed(Meeting?, Error)
}

/// Transcrit les réunions une par une, dans l'ordre d'arrivée, et écrit les résultats.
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

    func enqueue(folder: URL) {
        guard !waiting.contains(folder) else { return }
        waiting.append(folder)
        guard !draining else { return }
        draining = true
        Task { await self.drain() }
    }

    private func drain() async {
        while !waiting.isEmpty {
            let folder = waiting.removeFirst()
            do {
                var meeting = try await transcribe(folder: folder)
                var webhookFailed = false
                // Le webhook est optionnel : son échec ne remet jamais en cause la transcription locale.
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

    /// Envoie (ou renvoie) la transcription d'une réunion au webhook réglé.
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
        let model = ModelCatalog.model(id: settings.modelID) ?? ModelCatalog.all[1]
        let language = settings.language
        let (rawMic, system) = try AudioFinalizer.loadChannels(folder.appendingPathComponent(AudioFiles.output))
        // En haut-parleur, le micro réentend les autres : on retire ce retour, sinon
        // leurs phrases sont transcrites une seconde fois sous « Moi ».
        let mic = EchoSuppressor.clean(mic: rawMic, system: system)

        // Une piste silencieuse n'est pas envoyée au modèle : Whisper invente du texte sur du silence.
        let micResult = SilenceCheck.isSilent(mic) ? nil : try await engine.transcribe(mic, model: model, language: language)
        let systemResult = SilenceCheck.isSilent(system) ? nil : try await engine.transcribe(system, model: model, language: language)

        var systemSegments = TranscriptMerger.removingSegmentsOverSilence(systemResult?.segments ?? [], samples: system)
        // Qui parle, parmi les autres ? Sans réponse (modèle indisponible, hors ligne au
        // premier usage), la transcription reste simplement sous « Autres ».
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

        try MarkdownRenderer.render(meeting)
            .write(to: folder.appendingPathComponent(Self.transcriptFileName), atomically: true, encoding: .utf8)
        try store.save(meeting, in: folder)
        return meeting
    }
}

import Foundation
import RecordCallCore

enum LiveStatus: Equatable {
    case ok
    /// A final transcription was running when the call started: live waits for it.
    case waitingForTranscription
    /// The live Whisper model is loading.
    case loading
    /// The language model cannot be used; the text says why.
    case unavailable(String)
    case unsupportedLanguage
    case failing

    /// What the panel says instead of replies; nil when there is nothing to say.
    var message: String? {
        switch self {
        case .ok: nil
        case .waitingForTranscription: tr("live.panel.waiting")
        case .loading: tr("live.panel.loading")
        case let .unavailable(reason): reason
        case .unsupportedLanguage: tr("live.panel.unsupportedLanguage")
        case .failing: tr("live.panel.failing")
        }
    }
}

/// What the live panel shows.
@MainActor
final class LiveModel: ObservableObject {
    static let maxLines = 50

    @Published var lines: [LiveLine] = []
    @Published var replies: [String] = []
    /// The replies answered something "me" is now answering: they are about to go.
    @Published var repliesStale = false
    @Published var status: LiveStatus = .loading
}

/// One call's live transcript and suggested replies (beta). Lives from the start
/// to the end of a recording; nothing it produces is kept.
@MainActor
final class LiveSession {
    nonisolated static let whisperModel = ModelCatalog.all[0]

    let model = LiveModel()
    private let settings: AppSettings
    private let queue: TranscriptionQueue
    private let provider: SuggestionProvider
    private let whisperModel: TranscriptionModel
    /// Its own engine: the final transcription keeps its model loaded in the other one.
    private let engine = WhisperEngine()
    private var transcriber: LiveTranscriber?
    private var panel: LivePanel?
    private var shortcut: GlobalHotKey?
    private var startup: Task<Void, Never>?
    private var generation: Task<Void, Never>?
    private var meSpeaking = false
    private var streak = FailureStreak()
    private var ready = false

    init(settings: AppSettings, queue: TranscriptionQueue, provider: SuggestionProvider, whisperModel: TranscriptionModel = LiveSession.whisperModel) {
        self.whisperModel = whisperModel
        self.settings = settings
        self.queue = queue
        self.provider = provider
    }

    /// Before `recorder.start()`: the recorder hands over a copy of what it captures.
    func attach(to recorder: Recorder) {
        recorder.onSamples = makeSink()
    }

    /// Where the captured audio goes (48 kHz mono, seconds since the start); callable from any thread.
    func makeSink() -> (LiveSpeaker, [Float], Double) -> Void {
        let transcriber = LiveTranscriber(engine: engine, model: whisperModel, language: settings.language)
        transcriber.onLine = { [weak self] line, language in self?.received(line, language: language) }
        transcriber.onMeSpeaking = { [weak self] speaking in self?.meSpeaks(speaking) }
        self.transcriber = transcriber
        return { speaker, samples, seconds in transcriber.ingest(speaker, samples, at: seconds) }
    }

    func start(showingPanel: Bool = true) {
        if showingPanel {
            // Hidden until asked for: a panel popping up during a screen share would be seen by everyone.
            let panel = LivePanel(model: model)
            self.panel = panel
            shortcut = GlobalHotKey { [weak panel] in panel?.toggle() }
        }
        let queue = self.queue
        let engine = self.engine
        let whisperModel = self.whisperModel
        let provider = self.provider
        startup = Task { [weak self] in
            // Two Whisper models never run at once: the queue starts nothing new, and a
            // transcription already running is left to finish first.
            await queue.setPaused(true)
            if await queue.isTranscribing {
                self?.model.status = .waitingForTranscription
                while await queue.isTranscribing {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { return }
                }
            }
            self?.model.status = .loading
            do {
                try await engine.prepare(whisperModel)
            } catch {
                NSLog("RecordCall : modèle du direct indisponible : %@", String(describing: error))
                self?.model.status = .failing
                return
            }
            await provider.prepare()
            guard !Task.isCancelled, let self else { return }
            self.ready = true
            self.refreshStatus()
            self.transcriber?.start()
        }
    }

    func stop() async {
        startup?.cancel()
        generation?.cancel()
        transcriber?.stop()
        transcriber = nil
        shortcut?.invalidate()
        shortcut = nil
        panel?.hide()
        panel = nil
        await engine.unload()
        await queue.setPaused(false)
    }

    /// The panel was closed for this call; the menu can bring it back.
    func showPanel() {
        panel?.show()
    }

    private func received(_ line: LiveLine, language: String) {
        model.lines.append(line)
        if model.lines.count > LiveModel.maxLines { model.lines.removeFirst(model.lines.count - LiveModel.maxLines) }
        switch line.speaker {
        case .me:
            // "Me" has answered: the replies offered for that moment are over.
            generation?.cancel()
            model.replies = []
            model.repliesStale = false
        case .others:
            guard provider.availability == .available else { return refreshStatus() }
            guard provider.supports(language: language) else {
                model.replies = []
                model.status = .unsupportedLanguage
                return
            }
            if model.status == .unsupportedLanguage { model.status = .ok }
            if SuggestionTrigger.shouldSuggest(after: line, meSpeaking: meSpeaking) { suggest() }
        }
    }

    private func meSpeaks(_ speaking: Bool) {
        meSpeaking = speaking
        if speaking, !model.replies.isEmpty { model.repliesStale = true }
    }

    private func suggest() {
        // Only the latest moment matters: a generation in progress is dropped.
        generation?.cancel()
        model.repliesStale = !model.replies.isEmpty
        let provider = self.provider
        let request = SuggestionPrompt.request(model.lines)
        generation = Task { [weak self] in
            do {
                for try await text in provider.suggest(instructions: SuggestionPrompt.instructions, request: request) {
                    if Task.isCancelled { return }
                    let replies = SuggestionParser.replies(from: text)
                    guard !replies.isEmpty, let self else { continue }
                    self.model.replies = replies
                    self.model.repliesStale = false
                }
                if Task.isCancelled { return }
                self?.generationEnded(success: true)
            } catch {
                if Task.isCancelled || error is CancellationError { return }
                NSLog("RecordCall : suggestion en échec : %@", String(describing: error))
                self?.generationEnded(success: false)
            }
        }
    }

    private func generationEnded(success: Bool) {
        streak.record(success: success)
        if !success { model.replies = [] }
        refreshStatus()
    }

    private func refreshStatus() {
        guard ready, model.status != .unsupportedLanguage else { return }
        let availability = provider.availability
        if let reason = availability.message {
            model.status = .unavailable(reason)
        } else {
            model.status = streak.isFailing ? .failing : .ok
        }
    }
}

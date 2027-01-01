#if DEBUG || RECORDCALL_DIAGNOSTICS
import AVFoundation
import RecordCallAudio
import RecordCallCore

/// Diagnostic commands run from the terminal (see README).
enum Diagnostics {
    /// `--transcribe-test <mic> <system>`: builds a meeting from two
    /// audio files and runs it through the whole chain (finalization, model,
    /// merge, Markdown), with no microphone or permission.
    static func transcribeTest(micFile: String, systemFile: String) async -> Int32 {
        do {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("recordcall-diagnostic-\(UUID().uuidString)", isDirectory: true)
            let suite = "recordcall-diagnostic-\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = AppSettings(defaults: defaults)
            settings.meetingsFolder = root
            settings.modelID = AppSettings().modelID
            settings.language = AppSettings().language
            let store = MeetingStore(settings: settings, fallbackRoot: root)

            var (meeting, folder) = try store.create(app: nil, at: Date())
            try writeTrack(from: micFile, to: folder.appendingPathComponent(AudioFiles.mic))
            try writeTrack(from: systemFile, to: folder.appendingPathComponent(AudioFiles.system))
            let result = try AudioFinalizer.finalize(folder: folder)
            meeting.durationSeconds = result.durationSeconds
            meeting.status = .recorded
            try store.save(meeting, in: folder)
            print("Audio : \(result.audioURL.path) (\(result.durationSeconds) s)")

            let engine = WhisperEngine()
            let model = ModelCatalog.model(id: settings.modelID)!
            if !engine.isDownloaded(model) {
                print("Téléchargement du modèle \(model.id) (\(model.approxSize))…")
                let lastTenth = LastTenth()
                try await engine.download(model) { fraction in
                    if lastTenth.advance(to: Int(fraction * 10)) { print("  \(Int(fraction * 100)) %") }
                }
            }

            let started = Date()
            let outcome: (Meeting?, Error?) = await withCheckedContinuation { continuation in
                let queue = TranscriptionQueue(engine: engine, store: store, settings: settings) { _, outcome in
                    switch outcome {
                    case let .done(meeting, _): continuation.resume(returning: (meeting, nil))
                    case let .failed(meeting, error): continuation.resume(returning: (meeting, error))
                    }
                }
                Task { await queue.enqueue(folder: folder) }
            }
            if let error = outcome.1 { throw error }
            print("Transcrit en \(Int(Date().timeIntervalSince(started))) s, langue : \(outcome.0?.language ?? "?")")
            print(try String(contentsOf: folder.appendingPathComponent(TranscriptionQueue.transcriptFileName), encoding: .utf8))
            return 0
        } catch {
            print("Échec : \(error)")
            return 1
        }
    }

    /// `--record-test <seconds> <log>`: records mic + system sound for
    /// a few seconds and writes what was captured to the log.
    static func recordTest(seconds: Double, logPath: String) async -> Int32 {
        var lines: [String] = []
        func finish(_ code: Int32) -> Int32 {
            try? lines.joined(separator: "\n").appending("\n").write(toFile: logPath, atomically: true, encoding: .utf8)
            return code
        }
        do {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("recordcall-record-test-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let recorder = Recorder(folder: folder)
            try await recorder.start()
            lines.append("démarré")
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            let result = try await recorder.stop()
            lines.append("audio=\(result.audioURL.path)")
            lines.append("durée=\(result.durationSeconds)")
            lines.append("microSilencieux=\(result.micSilent)")
            lines.append("systèmeSilencieux=\(result.systemSilent)")
            return finish(0)
        } catch {
            lines.append("échec=\(error)")
            return finish(1)
        }
    }

    /// `--webhook-test <url>`: sends the test payload.
    /// `--live-test <mic> <system> [model]`: replays two audio files in real time through
    /// the live mode (utterances, live Whisper, suggested replies) and prints what the
    /// panel would show, with no microphone, permission or window.
    @MainActor
    static func liveTest(micFile: String, systemFile: String, modelID: String?) async -> Int32 {
        do {
            // A capture never stops dead: two seconds of silence end the last utterance.
            let tail = [Float](repeating: 0, count: Int(AudioFiles.sampleRate * 2))
            var mic = try monoTrack(from: micFile)
            var system = try monoTrack(from: systemFile)
            let length = max(mic.count, system.count)
            mic += [Float](repeating: 0, count: length - mic.count) + tail
            system += [Float](repeating: 0, count: length - system.count) + tail
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("recordcall-diagnostic-\(UUID().uuidString)", isDirectory: true)
            let suite = "recordcall-diagnostic-\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = AppSettings(defaults: defaults)
            settings.meetingsFolder = root
            settings.language = AppSettings().language
            let store = MeetingStore(settings: settings, fallbackRoot: root)
            let queue = TranscriptionQueue(engine: WhisperEngine(), store: store, settings: settings) { _, _ in }
            let model = modelID.flatMap(ModelCatalog.model(id:)) ?? LiveSession.whisperModel
            guard WhisperEngine().isDownloaded(model) else {
                print("Modèle \(model.id) non téléchargé.")
                return 1
            }
            let provider = SuggestionProviders.make()
            print("Modèle de langage : \(provider.availability.message ?? "disponible") ; Whisper : \(model.id)")
            let session = LiveSession(settings: settings, queue: queue, provider: provider, whisperModel: model)
            let sink = session.makeSink()
            session.start(showingPanel: false)
            while session.model.status == .loading || session.model.status == .waitingForTranscription {
                try await Task.sleep(nanoseconds: 200_000_000)
            }

            let started = Date()
            var printedLines = 0
            var printedReplies: [String] = []
            var printedStatus = LiveStatus.ok
            func report() {
                let elapsed = String(format: "%5.1f s", Date().timeIntervalSince(started))
                for line in session.model.lines.dropFirst(printedLines) {
                    print("\(elapsed)  [\(String(format: "%.1f-%.1f", line.start, line.end))] \(line.speaker == .me ? "Moi   " : "Autres") \(line.text)")
                }
                printedLines = session.model.lines.count
                if session.model.replies != printedReplies {
                    printedReplies = session.model.replies
                    print("\(elapsed)  répliques : \(printedReplies.isEmpty ? "(aucune)" : printedReplies.joined(separator: " | "))")
                }
                if session.model.status != printedStatus {
                    printedStatus = session.model.status
                    print("\(elapsed)  état : \(printedStatus.message ?? "ok")")
                }
            }
            // A tenth of a second at a time, like the capture does.
            let block = Int(AudioFiles.sampleRate / 10)
            var offset = 0
            while offset < max(mic.count, system.count) {
                let seconds = Double(offset) / AudioFiles.sampleRate
                if offset < mic.count { sink(.me, Array(mic[offset..<min(offset + block, mic.count)]), seconds) }
                if offset < system.count { sink(.others, Array(system[offset..<min(offset + block, system.count)]), seconds) }
                offset += block
                try await Task.sleep(nanoseconds: 100_000_000)
                report()
            }
            for _ in 0..<100 {
                try await Task.sleep(nanoseconds: 100_000_000)
                report()
            }
            await session.stop()
            return 0
        } catch {
            print("Échec : \(error)")
            return 1
        }
    }

    /// `--suggest-test <transcript.json>`: goes through a written call
    /// (`[{"speaker": "me" | "others", "text": "…"}]`) and prints what would be suggested
    /// after each line of the others, with the real instructions and model.
    static func suggestTest(transcriptFile: String, model: SuggestionModelChoice = .apple) async -> Int32 {
        struct Turn: Decodable {
            let speaker: String
            let text: String
        }
        do {
            let turns = try JSONDecoder().decode([Turn].self, from: Data(contentsOf: URL(fileURLWithPath: transcriptFile)))
            let provider = SuggestionProviders.make(model)
            await provider.prepare()
            if let reason = provider.availability.message {
                print("Modèle de langage indisponible : \(reason)")
                return 1
            }
            var lines: [LiveLine] = []
            for (index, turn) in turns.enumerated() {
                let line = LiveLine(speaker: turn.speaker == "me" ? .me : .others, start: Double(index), end: Double(index) + 1, text: turn.text)
                lines.append(line)
                print("\(line.speaker == .me ? "MOI   " : "AUTRES") \(turn.text)")
                guard SuggestionTrigger.shouldSuggest(after: line, meSpeaking: false) else { continue }
                let started = Date()
                do {
                    var text = ""
                    for try await partial in provider.suggest(instructions: SuggestionPrompt.instructions, request: SuggestionPrompt.request(lines)) {
                        text = partial
                    }
                    let replies = SuggestionParser.replies(from: text)
                    for reply in replies { print("        → \(reply)") }
                    if replies.isEmpty { print("        → (rien)") }
                    print(String(format: "        (%.1f s)", Date().timeIntervalSince(started)))
                } catch {
                    print("        ✗ \(error.localizedDescription)")
                }
            }
            return 0
        } catch {
            print("Échec : \(error)")
            return 1
        }
    }

    /// A whole audio file as 48 kHz mono samples.
    private static func monoTrack(from path: String) throws -> [Float] {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw AudioFinalizerError.cannotCreateBuffer
        }
        try file.read(into: buffer)
        let resampler = try MonoResampler(inputRate: file.processingFormat.sampleRate)
        return resampler.process(PCMBufferTools.monoSamples(from: buffer))
    }

    static func webhookTest(url: String) async -> Int32 {
        guard let target = WebhookURL.validate(url) else {
            print("URL refusée")
            return 1
        }
        do {
            try await WebhookSender(transport: URLSessionTransport(), retryDelays: []).send(.sample(), to: target)
            print(tr("settings.webhook.sent"))
            return 0
        } catch {
            print("Échec : \(error)")
            return 1
        }
    }

    private static func writeTrack(from path: String, to url: URL) throws {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let format = file.processingFormat
        let resampler = try MonoResampler(inputRate: format.sampleRate)
        let writer = try TrackWriter(url: url)
        defer { writer.close() }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000) else { return }
        while file.framePosition < file.length {
            try file.read(into: buffer)
            if buffer.frameLength == 0 { break }
            let samples = resampler.process(PCMBufferTools.monoSamples(from: buffer))
            writer.append(samples, at: Double(writer.framesWritten) / AudioFiles.sampleRate)
        }
    }

    private final class LastTenth: @unchecked Sendable {
        private let lock = NSLock()
        private var value = -1
        func advance(to tenth: Int) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard tenth > value else { return false }
            value = tenth
            return true
        }
    }
}
#endif

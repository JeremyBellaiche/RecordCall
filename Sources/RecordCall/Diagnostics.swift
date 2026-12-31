import AVFoundation
import RecordCallAudio
import RecordCallCore

/// Commandes de diagnostic lancées depuis le terminal (voir README).
enum Diagnostics {
    /// `--transcribe-test <micro> <système>` : fabrique une réunion à partir de deux
    /// fichiers audio et la fait passer par toute la chaîne (finalisation, modèle,
    /// fusion, Markdown), sans micro ni autorisation.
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

    /// `--record-test <secondes> <journal>` : enregistre micro + son système pendant
    /// quelques secondes et écrit ce qui a été capté dans le journal.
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

    /// `--webhook-test <url>` : envoie la charge utile d'essai.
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

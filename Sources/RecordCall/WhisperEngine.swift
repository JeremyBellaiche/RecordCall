import Foundation
import RecordCallCore
import WhisperKit

enum WhisperEngineError: Error {
    case noResult
}

/// Local transcription with WhisperKit. Keeps the model loaded between two meetings.
actor WhisperEngine {
    private static let completeMarker = ".recordcall-complete"

    static var modelsFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RecordCall/Models", isDirectory: true)
    }

    /// Folder where WhisperKit stores a variant under `modelsFolder`.
    private static func folder(for model: TranscriptionModel) -> URL {
        modelsFolder.appendingPathComponent("models/argmaxinc/whisperkit-coreml/\(model.whisperKitVariant)", isDirectory: true)
    }

    private var loaded: (id: String, kit: WhisperKit)?

    /// A model is "downloaded" only once its download has finished entirely.
    nonisolated func isDownloaded(_ model: TranscriptionModel) -> Bool {
        FileManager.default.fileExists(atPath: Self.folder(for: model).appendingPathComponent(Self.completeMarker).path)
    }

    func download(_ model: TranscriptionModel, progress: @Sendable @escaping (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: Self.modelsFolder, withIntermediateDirectories: true)
        let folder = try await WhisperKit.download(
            variant: model.whisperKitVariant,
            downloadBase: Self.modelsFolder,
            progressCallback: { progress($0.fractionCompleted) }
        )
        FileManager.default.createFile(atPath: folder.appendingPathComponent(Self.completeMarker).path, contents: nil)
        progress(1)
    }

    func transcribe(
        _ samples: [Float],
        model: TranscriptionModel,
        language: TranscriptionLanguage
    ) async throws -> (segments: [RawSegment], language: String) {
        let kit = try await kit(for: model)
        let options = DecodingOptions(
            language: language == .auto ? nil : language.rawValue,
            detectLanguage: language == .auto,
            skipSpecialTokens: true,
            // Word-level timestamps: without them, a segment starts at the beginning of the background
            // noise and not at the first speech, which skews the order of the lines.
            wordTimestamps: true,
            chunkingStrategy: .vad
        )
        let results: [TranscriptionResult] = try await kit.transcribe(audioArray: samples, decodeOptions: options)
        guard let first = results.first else { throw WhisperEngineError.noResult }
        if ProcessInfo.processInfo.environment["RECORDCALL_DEBUG_SEGMENTS"] != nil {
            for segment in results.flatMap(\.segments) {
                print(String(format: "  [%.1f-%.1f] noSpeech=%.2f logprob=%.2f compression=%.2f %@",
                             segment.start, segment.end, segment.noSpeechProb, segment.avgLogprob, segment.compressionRatio, segment.text))
            }
        }
        let segments = results.flatMap(\.segments).map { segment in
            let words = (segment.words ?? []).filter { !$0.word.trimmingCharacters(in: .whitespaces).isEmpty }
            return RawSegment(
                start: Double(words.first?.start ?? segment.start),
                end: Double(words.last?.end ?? segment.end),
                text: segment.text,
                words: words.map { RawWord(start: Double($0.start), end: Double($0.end), text: $0.word) }
            )
        }
        return (segments.sorted { $0.start < $1.start }, first.language)
    }

    /// Loads a model ahead of its first use.
    func prepare(_ model: TranscriptionModel) async throws {
        _ = try await kit(for: model)
    }

    /// Frees the loaded model.
    func unload() {
        loaded = nil
    }

    /// One short utterance, for the live transcript: text only, as fast as possible.
    func transcribeLive(
        _ samples: [Float],
        model: TranscriptionModel,
        language: TranscriptionLanguage
    ) async throws -> (text: String, language: String) {
        let kit = try await kit(for: model)
        let options = DecodingOptions(
            language: language == .auto ? nil : language.rawValue,
            detectLanguage: language == .auto,
            skipSpecialTokens: true,
            withoutTimestamps: true
        )
        let results: [TranscriptionResult] = try await kit.transcribe(audioArray: samples, decodeOptions: options)
        // Whisper makes up text over noise: a segment it doubts is speech is left out.
        let text = results.flatMap(\.segments)
            .filter { $0.noSpeechProb < 0.6 }
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return (text, results.first?.language ?? "")
    }

    private func kit(for model: TranscriptionModel) async throws -> WhisperKit {
        if let loaded, loaded.id == model.id { return loaded.kit }
        if !isDownloaded(model) {
            try await download(model, progress: { _ in })
        }
        loaded = nil
        let config = WhisperKitConfig(
            modelFolder: Self.folder(for: model).path,
            // Without this, WhisperKit stores the tokenizer in ~/Documents/huggingface:
            // a folder protected by macOS, outside the app's own.
            tokenizerFolder: Self.modelsFolder,
            verbose: false,
            logLevel: .error,
            prewarm: false,
            load: true,
            download: false
        )
        let kit = try await WhisperKit(config)
        loaded = (model.id, kit)
        return kit
    }
}

import Foundation
import RecordCallCore
import WhisperKit

enum WhisperEngineError: Error {
    case noResult
}

/// Transcription locale avec WhisperKit. Garde le modèle chargé entre deux réunions.
actor WhisperEngine {
    private static let completeMarker = ".recordcall-complete"

    static var modelsFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RecordCall/Models", isDirectory: true)
    }

    /// Dossier où WhisperKit range une variante sous `modelsFolder`.
    private static func folder(for model: TranscriptionModel) -> URL {
        modelsFolder.appendingPathComponent("models/argmaxinc/whisperkit-coreml/\(model.whisperKitVariant)", isDirectory: true)
    }

    private var loaded: (id: String, kit: WhisperKit)?

    /// Un modèle n'est « téléchargé » qu'une fois son téléchargement terminé en entier.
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
            // Horodatage mot à mot : sans lui, un segment démarre au début du bruit de
            // fond et non à la première parole, ce qui fausse l'ordre des répliques.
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

    private func kit(for model: TranscriptionModel) async throws -> WhisperKit {
        if let loaded, loaded.id == model.id { return loaded.kit }
        if !isDownloaded(model) {
            try await download(model, progress: { _ in })
        }
        loaded = nil
        let config = WhisperKitConfig(
            modelFolder: Self.folder(for: model).path,
            // Sans cela, WhisperKit range le tokenizer dans ~/Documents/huggingface :
            // un dossier protégé par macOS, hors de celui de l'app.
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

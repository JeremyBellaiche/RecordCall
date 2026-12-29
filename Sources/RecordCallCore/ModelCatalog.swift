import Foundation

public struct TranscriptionModel: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let approxSize: String
    /// Nom de la variante dans le dépôt de modèles de WhisperKit.
    public let whisperKitVariant: String
}

public enum ModelCatalog {
    public static let defaultID = "large-v3-turbo"

    public static let all: [TranscriptionModel] = [
        TranscriptionModel(id: "small", label: "Rapide", approxSize: "500 Mo", whisperKitVariant: "openai_whisper-small"),
        TranscriptionModel(id: "large-v3-turbo", label: "Recommandé", approxSize: "1,5 Go", whisperKitVariant: "openai_whisper-large-v3-v20240930"),
        TranscriptionModel(id: "large-v3", label: "Le plus précis", approxSize: "3 Go", whisperKitVariant: "openai_whisper-large-v3"),
    ]

    public static func model(id: String) -> TranscriptionModel? {
        all.first { $0.id == id }
    }
}

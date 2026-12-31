import Foundation

public struct TranscriptionModel: Identifiable, Equatable, Sendable {
    public let id: String
    let labelKey: String
    let approxBytes: Int64
    /// Nom de la variante dans le dépôt de modèles de WhisperKit.
    public let whisperKitVariant: String

    public var label: String { tr(labelKey) }

    /// « 1,5 Go », « 1.5 GB » : selon la langue.
    public var approxSize: String {
        approxBytes.formatted(.byteCount(style: .file).locale(L10n.locale))
    }
}

public enum ModelCatalog {
    public static let defaultID = "large-v3-turbo"

    public static let all: [TranscriptionModel] = [
        TranscriptionModel(id: "small", labelKey: "model.fast", approxBytes: 500_000_000, whisperKitVariant: "openai_whisper-small"),
        TranscriptionModel(id: "large-v3-turbo", labelKey: "model.recommended", approxBytes: 1_500_000_000, whisperKitVariant: "openai_whisper-large-v3-v20240930"),
        TranscriptionModel(id: "large-v3", labelKey: "model.accurate", approxBytes: 3_000_000_000, whisperKitVariant: "openai_whisper-large-v3"),
    ]

    public static func model(id: String) -> TranscriptionModel? {
        all.first { $0.id == id }
    }
}

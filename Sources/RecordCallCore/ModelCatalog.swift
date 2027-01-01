import Foundation

public struct TranscriptionModel: Identifiable, Equatable, Sendable {
    public let id: String
    let labelKey: String
    let approxBytes: Int64
    /// Name of the variant in WhisperKit's model repository.
    public let whisperKitVariant: String

    public var label: String { tr(labelKey) }

    /// "1,5 Go", "1.5 GB": depending on the language.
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

    /// The model to use given what is on disk: the selected one when it is there, or when
    /// nothing is (it is then downloaded on first use); otherwise a model already on disk,
    /// the recommended one first, then the most accurate.
    public static func usableID(selected: String, downloaded: Set<String>) -> String {
        if downloaded.contains(selected) { return selected }
        if downloaded.contains(defaultID) { return defaultID }
        return all.last { downloaded.contains($0.id) }?.id ?? selected
    }
}

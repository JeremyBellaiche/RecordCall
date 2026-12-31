import Foundation

/// Langue parlée dans les réunions : détectée par le modèle (`auto`), ou imposée parmi
/// celles que Whisper sait transcrire.
public struct TranscriptionLanguage: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    /// `nil` pour un code que Whisper ne connaît pas.
    public init?(rawValue: String) {
        guard rawValue == "auto" || Self.whisperCodes.contains(rawValue) else { return nil }
        self.rawValue = rawValue
    }

    private init(code: String) { rawValue = code }

    public static let auto = TranscriptionLanguage(code: "auto")
    public static let fr = TranscriptionLanguage(code: "fr")
    public static let en = TranscriptionLanguage(code: "en")

    public var isAuto: Bool { self == .auto }

    /// Les langues que l'on peut imposer, dans l'ordre alphabétique de la langue affichée.
    public static var all: [TranscriptionLanguage] {
        let locale = L10n.locale
        return whisperCodes.map(TranscriptionLanguage.init(code:))
            .map { (language: $0, name: $0.displayName) }
            .sorted { $0.name.compare($1.name, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) == .orderedAscending }
            .map(\.language)
    }

    /// Nom de la langue dans celle de l'utilisateur : « Français », « Japonais ».
    public var displayName: String {
        if isAuto { return tr("language.auto") }
        let locale = L10n.locale
        // Whisper appelle le javanais « jw » ; son code normalisé est « jv ».
        let code = rawValue == "jw" ? "jv" : rawValue
        guard let name = locale.localizedString(forLanguageCode: code), !name.isEmpty, name != code else {
            return rawValue.uppercased()
        }
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }

    /// Codes de langue communs à tous les modèles multilingues de Whisper.
    static let whisperCodes: [String] = [
        "en", "zh", "de", "es", "ru", "ko", "fr", "ja", "pt", "tr", "pl", "ca", "nl", "ar", "sv", "it", "id", "hi",
        "fi", "vi", "he", "uk", "el", "ms", "cs", "ro", "da", "hu", "ta", "no", "th", "ur", "hr", "bg", "lt", "la",
        "mi", "ml", "cy", "sk", "te", "fa", "lv", "bn", "sr", "az", "sl", "kn", "et", "mk", "br", "eu", "is", "hy",
        "ne", "mn", "bs", "kk", "sq", "sw", "gl", "mr", "pa", "si", "km", "sn", "yo", "so", "af", "oc", "ka", "be",
        "tg", "sd", "gu", "am", "yi", "lo", "uz", "fo", "ht", "ps", "tk", "nn", "mt", "sa", "lb", "my", "bo", "tl",
        "mg", "as", "tt", "haw", "ln", "ha", "ba", "jw", "su",
    ]
}

import Foundation

/// Language spoken in meetings: detected by the model (`auto`), or forced among
/// those Whisper can transcribe.
public struct TranscriptionLanguage: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    /// `nil` for a code Whisper does not know.
    public init?(rawValue: String) {
        guard rawValue == "auto" || Self.whisperCodes.contains(rawValue) else { return nil }
        self.rawValue = rawValue
    }

    private init(code: String) { rawValue = code }

    public static let auto = TranscriptionLanguage(code: "auto")
    public static let fr = TranscriptionLanguage(code: "fr")
    public static let en = TranscriptionLanguage(code: "en")

    public var isAuto: Bool { self == .auto }

    /// The languages that can be forced, in alphabetical order of the displayed language.
    public static var all: [TranscriptionLanguage] {
        let locale = L10n.locale
        return whisperCodes.map(TranscriptionLanguage.init(code:))
            .map { (language: $0, name: $0.displayName) }
            .sorted { $0.name.compare($1.name, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) == .orderedAscending }
            .map(\.language)
    }

    /// Name of the language in the user's own: "French", "Japanese".
    public var displayName: String {
        if isAuto { return tr("language.auto") }
        let locale = L10n.locale
        // Whisper calls Javanese "jw"; its standard code is "jv".
        let code = rawValue == "jw" ? "jv" : rawValue
        guard let name = locale.localizedString(forLanguageCode: code), !name.isEmpty, name != code else {
            return rawValue.uppercased()
        }
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }

    /// Language codes common to all of Whisper's multilingual models.
    static let whisperCodes: [String] = [
        "en", "zh", "de", "es", "ru", "ko", "fr", "ja", "pt", "tr", "pl", "ca", "nl", "ar", "sv", "it", "id", "hi",
        "fi", "vi", "he", "uk", "el", "ms", "cs", "ro", "da", "hu", "ta", "no", "th", "ur", "hr", "bg", "lt", "la",
        "mi", "ml", "cy", "sk", "te", "fa", "lv", "bn", "sr", "az", "sl", "kn", "et", "mk", "br", "eu", "is", "hy",
        "ne", "mn", "bs", "kk", "sq", "sw", "gl", "mr", "pa", "si", "km", "sn", "yo", "so", "af", "oc", "ka", "be",
        "tg", "sd", "gu", "am", "yi", "lo", "uz", "fo", "ht", "ps", "tk", "nn", "mt", "sa", "lb", "my", "bo", "tl",
        "mg", "as", "tt", "haw", "ln", "ha", "ba", "jw", "su",
    ]
}

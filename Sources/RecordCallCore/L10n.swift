import Foundation

/// Translated texts. The translations are in `Resources/<language>.lproj/Localizable.strings`,
/// one key per text; English is the fallback when a key is missing in a language.
public enum L10n {
    /// Forces a language for the current task (tests): `L10n.$language.withValue("fr") { … }`.
    @TaskLocal public static var language: String?

    /// Forces a language for the whole process: `RECORDCALL_LANG` environment variable.
    private static let processLanguage: String? = {
        let value = ProcessInfo.processInfo.environment["RECORDCALL_LANG"] ?? ""
        return value.isEmpty ? nil : value
    }()

    /// In the assembled app, the `.lproj` folders are in the main bundle (macOS then picks
    /// the language, and also translates its own panels); otherwise, in the package's bundle.
    private static let root: Bundle = {
        Bundle.main.url(forResource: "Localizable", withExtension: "strings") != nil ? .main : .module
    }()

    /// One bundle per language, indexed by lowercase code ("pt-br").
    private static let bundles: [String: Bundle] = {
        var result: [String: Bundle] = [:]
        for name in root.localizations where name != "Base" {
            if let path = root.path(forResource: name, ofType: "lproj"), let bundle = Bundle(path: path) {
                result[name.lowercased()] = bundle
            }
        }
        return result
    }()

    /// Codes of the available languages.
    public static var availableLanguages: [String] {
        root.localizations.filter { $0 != "Base" }.sorted()
    }

    private static var forcedLanguage: String? { language ?? processLanguage }

    /// Language actually displayed.
    public static var currentLanguage: String {
        if let forced = forcedLanguage, bundles[forced.lowercased()] != nil { return forced }
        return root.preferredLocalizations.first ?? "en"
    }

    /// Short code of the displayed language ("fr", "pt", "zh").
    public static var languageCode: String {
        Locale.Language(identifier: currentLanguage).languageCode?.identifier ?? "en"
    }

    /// Locale for dates and numbers: the user's own if it speaks the displayed language,
    /// so as not to mix two languages on screen.
    public static var locale: Locale {
        let shown = currentLanguage
        if forcedLanguage == nil, Locale.current.language.languageCode == Locale.Language(identifier: shown).languageCode {
            return .current
        }
        return Locale(identifier: shown)
    }

    public static func string(_ key: String) -> String {
        let missing = "\u{1}"
        let bundle = forcedLanguage.flatMap { bundles[$0.lowercased()] } ?? root
        let found = bundle.localizedString(forKey: key, value: missing, table: nil)
        if found != missing { return found }
        let fallback = bundles["en"]?.localizedString(forKey: key, value: missing, table: nil) ?? missing
        return fallback == missing ? key : fallback
    }

    /// The same text in every available language.
    public static func allTranslations(of key: String) -> [String: String] {
        bundles.mapValues { $0.localizedString(forKey: key, value: key, table: nil) }
    }

    /// The keys of a language, to check that no translation is missing.
    public static func table(for language: String) -> [String: String] {
        guard let url = bundles[language.lowercased()]?.url(forResource: "Localizable", withExtension: "strings"),
              let table = NSDictionary(contentsOf: url) as? [String: String] else { return [:] }
        return table
    }
}

/// Translated text, with its values if any (`%@`, `%d`).
public func tr(_ key: String, _ arguments: CVarArg...) -> String {
    let format = L10n.string(key)
    return arguments.isEmpty ? format : String(format: format, locale: L10n.locale, arguments: arguments)
}

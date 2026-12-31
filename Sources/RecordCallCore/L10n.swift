import Foundation

/// Textes traduits. Les traductions sont dans `Resources/<langue>.lproj/Localizable.strings`,
/// une clé par texte ; l'anglais sert de repli quand une clé manque dans une langue.
public enum L10n {
    /// Force une langue pour la tâche en cours (tests) : `L10n.$language.withValue("fr") { … }`.
    @TaskLocal public static var language: String?

    /// Force une langue pour tout le processus : variable d'environnement `RECORDCALL_LANG`.
    private static let processLanguage: String? = {
        let value = ProcessInfo.processInfo.environment["RECORDCALL_LANG"] ?? ""
        return value.isEmpty ? nil : value
    }()

    /// Dans l'app assemblée, les `.lproj` sont dans le bundle principal (macOS choisit alors
    /// la langue, et traduit aussi ses propres panneaux) ; sinon, dans le bundle du paquet.
    private static let root: Bundle = {
        Bundle.main.url(forResource: "Localizable", withExtension: "strings") != nil ? .main : .module
    }()

    /// Un bundle par langue, indexé par code en minuscules (« pt-br »).
    private static let bundles: [String: Bundle] = {
        var result: [String: Bundle] = [:]
        for name in root.localizations where name != "Base" {
            if let path = root.path(forResource: name, ofType: "lproj"), let bundle = Bundle(path: path) {
                result[name.lowercased()] = bundle
            }
        }
        return result
    }()

    /// Codes des langues disponibles.
    public static var availableLanguages: [String] {
        root.localizations.filter { $0 != "Base" }.sorted()
    }

    private static var forcedLanguage: String? { language ?? processLanguage }

    /// Langue réellement affichée.
    public static var currentLanguage: String {
        if let forced = forcedLanguage, bundles[forced.lowercased()] != nil { return forced }
        return root.preferredLocalizations.first ?? "en"
    }

    /// Code court de la langue affichée (« fr », « pt », « zh »).
    public static var languageCode: String {
        Locale.Language(identifier: currentLanguage).languageCode?.identifier ?? "en"
    }

    /// Locale des dates et des nombres : celle de l'utilisateur si elle parle la langue affichée,
    /// pour ne pas mêler deux langues à l'écran.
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

    /// Le même texte dans chaque langue disponible.
    public static func allTranslations(of key: String) -> [String: String] {
        bundles.mapValues { $0.localizedString(forKey: key, value: key, table: nil) }
    }

    /// Les clés d'une langue, pour vérifier qu'aucune traduction ne manque.
    public static func table(for language: String) -> [String: String] {
        guard let url = bundles[language.lowercased()]?.url(forResource: "Localizable", withExtension: "strings"),
              let table = NSDictionary(contentsOf: url) as? [String: String] else { return [:] }
        return table
    }
}

/// Texte traduit, avec ses éventuelles valeurs (`%@`, `%d`).
public func tr(_ key: String, _ arguments: CVarArg...) -> String {
    let format = L10n.string(key)
    return arguments.isEmpty ? format : String(format: format, locale: L10n.locale, arguments: arguments)
}

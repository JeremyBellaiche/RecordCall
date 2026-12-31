import Foundation

public enum TranscriptionLanguage: String, CaseIterable, Sendable {
    case auto, fr, en
}

/// Réglages de l'app, conservés dans UserDefaults.
public final class AppSettings: @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Apps qui tiennent le micro sans être des appels : jamais proposées.
    public static let builtInExcludedBundleIDs: Set<String> = [
        "dev.recordcall.app",
        "com.apple.SpeechRecognitionCore.speechrecognitiond",
        "com.apple.assistantd",
        "com.apple.Siri",
        "com.apple.corespeechd",
        "com.apple.CoreSpeech",
    ]

    public static var defaultMeetingsFolder: URL {
        defaultMeetingsFolder(in: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0])
    }

    /// Le dossier porte le nom de la langue affichée (« Réunions », « Meetings »…). Si des réunions
    /// existent déjà sous le nom d'une autre langue, on continue de s'en servir : changer de langue
    /// ne doit pas faire disparaître les réunions.
    static func defaultMeetingsFolder(in documents: URL, fileManager: FileManager = .default) -> URL {
        let current = documents.appendingPathComponent(tr("folder.meetings"), isDirectory: true)
        if fileManager.fileExists(atPath: current.path) { return current }
        let others = Set(L10n.allTranslations(of: "folder.meetings").values).sorted()
        for name in others {
            let candidate = documents.appendingPathComponent(name, isDirectory: true)
            let children = (try? fileManager.contentsOfDirectory(at: candidate, includingPropertiesForKeys: nil)) ?? []
            let holdsMeetings = children.contains {
                fileManager.fileExists(atPath: $0.appendingPathComponent(MeetingStore.meetingFileName).path)
            }
            if holdsMeetings { return candidate }
        }
        return current
    }

    public var meetingsFolder: URL {
        get {
            guard let path = defaults.string(forKey: "meetingsFolder"), !path.isEmpty else {
                return Self.defaultMeetingsFolder
            }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        set { defaults.set(newValue.path, forKey: "meetingsFolder") }
    }

    public var modelID: String {
        get {
            guard let id = defaults.string(forKey: "modelID"), ModelCatalog.model(id: id) != nil else {
                return ModelCatalog.defaultID
            }
            return id
        }
        set { defaults.set(newValue, forKey: "modelID") }
    }

    public var language: TranscriptionLanguage {
        get { defaults.string(forKey: "language").flatMap(TranscriptionLanguage.init(rawValue:)) ?? .auto }
        set { defaults.set(newValue.rawValue, forKey: "language") }
    }

    /// Chaîne vide = webhook désactivé.
    public var webhookURL: String {
        get { defaults.string(forKey: "webhookURL") ?? "" }
        set { defaults.set(newValue, forKey: "webhookURL") }
    }

    public var ignoredApps: [AudioProcess] {
        get {
            guard let data = defaults.data(forKey: "ignoredApps") else { return [] }
            return (try? JSONDecoder().decode([AudioProcess].self, from: data)) ?? []
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "ignoredApps") }
    }

    /// Tout ce que la détection doit ignorer : liste fixe + apps ignorées par l'utilisateur.
    public var excludedBundleIDs: Set<String> {
        Self.builtInExcludedBundleIDs.union(ignoredApps.map(\.bundleID))
    }
}

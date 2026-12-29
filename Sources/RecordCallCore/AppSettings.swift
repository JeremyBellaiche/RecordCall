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
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Réunions", isDirectory: true)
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

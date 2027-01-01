import Foundation

/// App settings, stored in UserDefaults.
public final class AppSettings: @unchecked Sendable {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The app's bundle identifier, also the name of its settings domain.
    public static let appBundleID = "dev.recordcall.app"

    /// Apps that hold the microphone without being calls: never offered.
    public static let builtInExcludedBundleIDs: Set<String> = [
        appBundleID,
        "com.apple.SpeechRecognitionCore.speechrecognitiond",
        "com.apple.assistantd",
        "com.apple.Siri",
        "com.apple.corespeechd",
        "com.apple.CoreSpeech",
    ]

    public static var defaultMeetingsFolder: URL {
        defaultMeetingsFolder(in: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0])
    }

    /// The folder is named after the displayed language ("Réunions", "Meetings"...). If meetings
    /// already exist under another language's name, we keep using it: changing language
    /// must not make the meetings disappear.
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

    /// Empty string = webhook disabled.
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

    /// Beta: live transcript and suggested replies during a recording. Off by default.
    public var liveSuggestionsEnabled: Bool {
        get { defaults.bool(forKey: "liveSuggestionsEnabled") }
        set { defaults.set(newValue, forKey: "liveSuggestionsEnabled") }
    }

    /// Beta: the local language model behind the suggested replies.
    public var suggestionModel: SuggestionModelChoice {
        get { SuggestionModelChoice(rawValue: defaults.string(forKey: "suggestionModel") ?? "") }
        set { defaults.set(newValue.rawValue, forKey: "suggestionModel") }
    }

    /// Everything detection must ignore: fixed list + apps ignored by the user.
    public var excludedBundleIDs: Set<String> {
        Self.builtInExcludedBundleIDs.union(ignoredApps.map(\.bundleID))
    }
}

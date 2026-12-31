import Foundation

/// Les réunions sur disque : un dossier par réunion, décrit par `meeting.json`.
public struct MeetingStore: @unchecked Sendable {
    public static let meetingFileName = "meeting.json"

    private let settings: AppSettings
    private let fileManager: FileManager
    private let fallbackRoot: URL
    private let timeZone: TimeZone

    public init(
        settings: AppSettings,
        fileManager: FileManager = .default,
        fallbackRoot: URL = AppSettings.defaultMeetingsFolder,
        timeZone: TimeZone = .current
    ) {
        self.settings = settings
        self.fileManager = fileManager
        self.fallbackRoot = fallbackRoot
        self.timeZone = timeZone
    }

    /// Vrai quand le dossier choisi est inutilisable et que les réunions vont dans le dossier de repli.
    public var usedFallbackFolder: Bool {
        !isUsable(settings.meetingsFolder)
    }

    /// Vrai quand le dossier des réunions existe mais que son contenu ne peut pas être lu
    /// (par exemple accès au dossier Documents refusé par macOS).
    public var meetingsFolderUnreadable: Bool {
        let root = settings.meetingsFolder
        guard fileManager.fileExists(atPath: root.path) else { return false }
        return (try? fileManager.contentsOfDirectory(atPath: root.path)) == nil
    }

    public func create(app: AudioProcess?, at date: Date) throws -> (Meeting, folder: URL) {
        let root = try writableRoot()
        let baseName = folderName(app: app, at: date)
        var folder = root.appendingPathComponent(baseName, isDirectory: true)
        var suffix = 2
        while fileManager.fileExists(atPath: folder.path) {
            folder = root.appendingPathComponent("\(baseName) (\(suffix))", isDirectory: true)
            suffix += 1
        }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let meeting = Meeting(app: app, startedAt: date)
        try save(meeting, in: folder)
        return (meeting, folder)
    }

    public func save(_ meeting: Meeting, in folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(meeting).write(to: folder.appendingPathComponent(Self.meetingFileName), options: .atomic)
    }

    public func load(folder: URL) -> Meeting? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(Self.meetingFileName)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Meeting.self, from: data)
    }

    /// Les réunions les plus récentes d'abord.
    public func recent(limit: Int) -> [(Meeting, folder: URL)] {
        Array(all().prefix(limit))
    }

    /// Réunions dont l'enregistrement ou la transcription n'est pas terminé.
    public func pending() -> [(Meeting, folder: URL)] {
        all().filter { $0.0.status == .recording || $0.0.status == .recorded }
    }

    /// Toutes les réunions lisibles, quel que soit leur état, les plus récentes d'abord.
    public func allMeetings() -> [(Meeting, folder: URL)] {
        all()
    }

    // MARK: - Privé

    private func all() -> [(Meeting, folder: URL)] {
        var seen = Set<String>()
        var result: [(Meeting, folder: URL)] = []
        for root in [settings.meetingsFolder, fallbackRoot] where seen.insert(root.standardizedFileURL.path).inserted {
            let folders = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            for folder in folders {
                if let meeting = load(folder: folder) {
                    result.append((meeting, folder: folder))
                }
            }
        }
        return result.sorted { $0.0.startedAt > $1.0.startedAt }
    }

    private func isUsable(_ root: URL) -> Bool {
        do {
            try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            return false
        }
        return fileManager.isWritableFile(atPath: root.path)
    }

    private func writableRoot() throws -> URL {
        if isUsable(settings.meetingsFolder) { return settings.meetingsFolder }
        try fileManager.createDirectory(at: fallbackRoot, withIntermediateDirectories: true)
        return fallbackRoot
    }

    private func folderName(app: AudioProcess?, at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH'h'mm"
        let label = (app?.shortName ?? tr("meeting.title"))
            .map { "/:".contains($0) ? "-" : String($0) }
            .joined()
        return "\(formatter.string(from: date)) \(label)"
    }
}

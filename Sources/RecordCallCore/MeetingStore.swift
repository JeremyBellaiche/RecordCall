import Foundation

/// The meetings on disk: one folder per meeting, described by `meeting.json`.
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

    /// True when the chosen folder is unusable and meetings go to the fallback folder.
    public var usedFallbackFolder: Bool {
        !isUsable(settings.meetingsFolder)
    }

    /// True when the meetings folder is there but cannot be listed, whatever the reason, or
    /// is hidden for lack of permission (for example access to the Documents folder denied by
    /// macOS). A folder that is simply not there yet, in a readable place, is not unreadable.
    public var meetingsFolderUnreadable: Bool {
        unreadable(settings.meetingsFolder)
    }

    /// The same for the fallback folder, when it is not the chosen one: meetings saved
    /// there while the chosen folder was unavailable would be missing from the lists.
    public var fallbackFolderUnreadable: Bool {
        guard fallbackRoot.standardizedFileURL.path != settings.meetingsFolder.standardizedFileURL.path else { return false }
        return unreadable(fallbackRoot)
    }

    /// A denied parent makes a folder look missing, so when it is not found we ask its
    /// parents: the first one that answers decides.
    private func unreadable(_ root: URL) -> Bool {
        var folder = root.standardizedFileURL
        var isRoot = true
        while true {
            do {
                _ = try fileManager.contentsOfDirectory(atPath: folder.path)
                return false
            } catch {
                let failure = error as NSError
                if failure.domain == NSCocoaErrorDomain, failure.code == NSFileReadNoPermissionError { return true }
                if isRoot, fileManager.fileExists(atPath: folder.path) { return true }
                let parent = folder.deletingLastPathComponent()
                if parent.path == folder.path { return false }
                folder = parent
                isRoot = false
            }
        }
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

    /// Most recent meetings first.
    public func recent(limit: Int) -> [(Meeting, folder: URL)] {
        Array(all().prefix(limit))
    }

    /// Meetings whose recording or transcription is not finished.
    public func pending() -> [(Meeting, folder: URL)] {
        all().filter { $0.0.status == .recording || $0.0.status == .recorded }
    }

    /// All readable meetings, whatever their state, most recent first.
    public func allMeetings() -> [(Meeting, folder: URL)] {
        all()
    }

    /// Every meeting without its transcript, most recent first: cheaper than `allMeetings`
    /// when only the list is needed.
    public func headers() -> [MeetingHeader] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return meetingFiles()
            .compactMap { try? decoder.decode(MeetingHeader.self, from: $0) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    /// One meeting by its id. Only the file that mentions the id is decoded.
    public func meeting(id: UUID) -> Meeting? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let spellings = [id.uuidString, id.uuidString.lowercased()].map { Data($0.utf8) }
        for data in meetingFiles() where spellings.contains(where: { data.range(of: $0) != nil }) {
            if let meeting = try? decoder.decode(Meeting.self, from: data), meeting.id == id { return meeting }
        }
        return nil
    }

    // MARK: - Private

    /// The raw `meeting.json` of every meeting folder, in both roots.
    private func meetingFiles() -> [Data] {
        var seen = Set<String>()
        var result: [Data] = []
        for root in [settings.meetingsFolder, fallbackRoot] where seen.insert(root.standardizedFileURL.path).inserted {
            let folders = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            for folder in folders {
                if let data = try? Data(contentsOf: folder.appendingPathComponent(Self.meetingFileName)) {
                    result.append(data)
                }
            }
        }
        return result
    }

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

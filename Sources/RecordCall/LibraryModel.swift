import AppKit
import RecordCallAudio
import RecordCallCore
import SwiftUI

/// What the interface can ask of the app. Filled in by AppCoordinator at startup.
@MainActor
final class AppActions {
    var acceptDetected: () -> Void = {}
    var startManual: () -> Void = {}
    var stop: () -> Void = {}
    var openMainWindow: () -> Void = {}
    var openMeeting: (URL) -> Void = { _ in }
    var openSettings: () -> Void = {}
    var openPermissions: () -> Void = {}
    var retranscribe: (URL) -> Void = { _ in }
    var resendWebhook: (URL) -> Void = { _ in }
    var delete: (URL) -> Void = { _ in }
    var showLivePanel: () -> Void = {}
    /// Meeting folder, voice (`nil`: the single unnumbered one), real name.
    var renameSpeaker: (URL, Int?, String) -> Void = { _, _, _ in }
}

/// What the main window shows; `nil` is the home screen.
enum SidebarSelection: Hashable {
    /// The meeting list, with no meeting open.
    case meetings
    case meeting(String)
    case permissions
    case settings
}

/// The dock entries.
enum MainTab {
    case home, meetings, settings
}

/// The settings sections, in the order of their column.
enum SettingsSection: CaseIterable {
    case general, transcription, webhook, assistants, ignoredApps, permissions, beta

    var title: String {
        switch self {
        case .general: tr("settings.section.general")
        case .transcription: tr("settings.section.transcription")
        case .webhook: tr("settings.webhook.title")
        case .assistants: tr("settings.assistants.title")
        case .ignoredApps: tr("settings.ignored.title")
        case .permissions: tr("common.permissions")
        case .beta: tr("settings.section.beta")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .transcription: "text.quote"
        case .webhook: "link"
        case .assistants: "bubble.left.and.text.bubble.right"
        case .ignoredApps: "eye.slash"
        case .permissions: "checkmark.shield"
        case .beta: "flask"
        }
    }
}

/// State shared by the main window and the menu bar panel.
@MainActor
final class LibraryModel: ObservableObject {
    struct Entry: Identifiable, Equatable {
        let meeting: Meeting
        let folder: URL
        let hasAudio: Bool
        var id: String { folder.path }
        var audioURL: URL { folder.appendingPathComponent(AudioFiles.output) }
    }

    struct DaySection: Identifiable {
        let title: String
        let entries: [Entry]
        var id: String { title }
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var state: MenuState = .idle
    @Published private(set) var transcribing: Set<URL> = []
    @Published private(set) var folderUnreadable = false
    @Published private(set) var webhookConfigured = false
    @Published var notificationsDenied = false
    /// The recording in progress has a live panel (beta).
    @Published var liveActive = false
    @Published var selection: SidebarSelection?
    @Published private var lastSettingsSection = SettingsSection.general
    @Published var query = ""

    private let store: MeetingStore
    private let settings: AppSettings

    init(store: MeetingStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
    }

    /// Rereads the meetings from disk.
    func reload() {
        let loaded = store.allMeetings().map { meeting, folder in
            Entry(
                meeting: meeting,
                folder: folder,
                hasAudio: FileManager.default.fileExists(atPath: folder.appendingPathComponent(AudioFiles.output).path)
            )
        }
        if loaded != entries { entries = loaded }
        let unreadable = store.meetingsFolderUnreadable
        if unreadable != folderUnreadable { folderUnreadable = unreadable }
        let webhook = WebhookURL.validate(settings.webhookURL) != nil
        if webhook != webhookConfigured { webhookConfigured = webhook }
        if case let .meeting(id) = selection, !entries.contains(where: { $0.id == id }) {
            selection = .meetings
        }
    }

    func update(state: MenuState, transcribing: Set<URL>) {
        if state != self.state { self.state = state }
        if transcribing != self.transcribing { self.transcribing = transcribing }
    }

    var filteredEntries: [Entry] {
        entries.filter { MeetingLibrary.matches($0.meeting, query: query) }
    }

    var sections: [DaySection] {
        let now = Date()
        var result: [DaySection] = []
        for entry in filteredEntries {
            let title = MeetingLibrary.dayTitle(for: entry.meeting.startedAt, now: now)
            if let last = result.last, last.title == title {
                result[result.count - 1] = DaySection(title: title, entries: last.entries + [entry])
            } else {
                result.append(DaySection(title: title, entries: [entry]))
            }
        }
        return result
    }

    var tab: MainTab {
        switch selection {
        case nil: .home
        case .meetings, .meeting: .meetings
        case .permissions, .settings: .settings
        }
    }

    /// The settings section shown; permissions have their own selection,
    /// so that the home screen or the menu bar can send the user there.
    var settingsSection: SettingsSection {
        get { selection == .permissions ? .permissions : lastSettingsSection }
        set {
            if newValue == .permissions {
                selection = .permissions
            } else {
                lastSettingsSection = newValue
                selection = .settings
            }
        }
    }

    /// Opens the meeting list on the most recent one.
    func showMeetings() {
        if case .meeting = selection { return }
        selection = filteredEntries.first.map { .meeting($0.id) } ?? .meetings
    }

    /// Moves to the neighboring meeting in the displayed list (up and down arrows).
    func selectAdjacent(_ offset: Int) {
        let shown = filteredEntries
        guard !shown.isEmpty else { return }
        let current = shown.firstIndex { selection == .meeting($0.id) }
        let next = current.map { min(max($0 + offset, 0), shown.count - 1) } ?? 0
        selection = .meeting(shown[next].id)
    }

    var selectedEntry: Entry? {
        guard case let .meeting(id) = selection else { return nil }
        return entries.first { $0.id == id }
    }

    func isTranscribing(_ entry: Entry) -> Bool {
        transcribing.contains(entry.folder) || entry.meeting.status == .recorded
    }
}

extension LibraryModel.Entry {
    /// "13:53", in the locale's format.
    var timeText: String { MeetingLibrary.time(meeting.startedAt) }

    /// "December 31, 2026 at 13:53"
    var dateText: String { MeetingLibrary.dateTime(meeting.startedAt) }

    var durationText: String { MeetingLibrary.duration(meeting.durationSeconds) }
}

/// Small local view state. Replaces `@State`, whose macro requires Xcode on this SDK.
@MainActor
final class Box<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}

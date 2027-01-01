import AppKit
import RecordCallAudio
import RecordCallCore
import SwiftUI

/// Ce que l'interface peut demander à l'app. Rempli par AppCoordinator au démarrage.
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
}

/// Ce que montre la fenêtre principale ; `nil` est l'accueil.
enum SidebarSelection: Hashable {
    /// La liste des réunions, sans réunion ouverte.
    case meetings
    case meeting(String)
    case permissions
    case settings
}

/// Les entrées du dock.
enum MainTab {
    case home, meetings, settings
}

/// Les rubriques des réglages, dans l'ordre de leur colonne.
enum SettingsSection: CaseIterable {
    case general, transcription, webhook, ignoredApps, permissions

    var title: String {
        switch self {
        case .general: tr("settings.section.general")
        case .transcription: tr("settings.section.transcription")
        case .webhook: tr("settings.webhook.title")
        case .ignoredApps: tr("settings.ignored.title")
        case .permissions: tr("common.permissions")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .transcription: "text.quote"
        case .webhook: "link"
        case .ignoredApps: "eye.slash"
        case .permissions: "checkmark.shield"
        }
    }
}

/// État partagé par la fenêtre principale et le panneau de la barre de menus.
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
    @Published var selection: SidebarSelection?
    @Published private var lastSettingsSection = SettingsSection.general
    @Published var query = ""

    private let store: MeetingStore
    private let settings: AppSettings

    init(store: MeetingStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
    }

    /// Relit les réunions sur disque.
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

    /// La rubrique des réglages affichée ; les autorisations ont leur propre sélection,
    /// pour qu'on puisse y envoyer depuis l'accueil ou la barre de menus.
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

    /// Ouvre la liste des réunions sur la plus récente.
    func showMeetings() {
        if case .meeting = selection { return }
        selection = filteredEntries.first.map { .meeting($0.id) } ?? .meetings
    }

    /// Passe à la réunion voisine dans la liste affichée (flèches haut et bas).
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
    /// « 13:53 », au format de la langue.
    var timeText: String { MeetingLibrary.time(meeting.startedAt) }

    /// « 31 décembre 2026 à 13:53 »
    var dateText: String { MeetingLibrary.dateTime(meeting.startedAt) }

    var durationText: String { MeetingLibrary.duration(meeting.durationSeconds) }
}

/// Petit état local de vue. Remplace `@State`, dont la macro demande Xcode sur ce SDK.
@MainActor
final class Box<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}

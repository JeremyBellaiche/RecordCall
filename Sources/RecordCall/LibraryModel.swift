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

enum SidebarSelection: Hashable {
    case meeting(String)
    case permissions
    case settings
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
            selection = nil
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

    var selectedEntry: Entry? {
        guard case let .meeting(id) = selection else { return nil }
        return entries.first { $0.id == id }
    }

    func isTranscribing(_ entry: Entry) -> Bool {
        transcribing.contains(entry.folder) || entry.meeting.status == .recorded
    }
}

extension LibraryModel.Entry {
    /// « 13h53 »
    var timeText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "HH'h'mm"
        return formatter.string(from: meeting.startedAt)
    }

    /// « 31 décembre 2026, 13h53 »
    var dateText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "d MMMM yyyy, HH'h'mm"
        return formatter.string(from: meeting.startedAt)
    }

    var durationText: String {
        let seconds = meeting.durationSeconds
        if seconds < 60 { return "\(seconds) s" }
        let minutes = Int((Double(seconds) / 60).rounded())
        return minutes < 60 ? "\(minutes) min" : String(format: "%d h %02d", minutes / 60, minutes % 60)
    }
}

/// Petit état local de vue. Remplace `@State`, dont la macro demande Xcode sur ce SDK.
@MainActor
final class Box<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}

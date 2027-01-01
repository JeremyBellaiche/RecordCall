import AppKit
import RecordCallCore
import SwiftUI

/// The main window: the backdrop, the current tab's screen, and the dock on top.
struct MainWindowView: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject var settingsModel: SettingsModel
    @ObservedObject var permissions: PermissionsModel
    @StateObject private var player = PlayerModel()
    let actions: AppActions

    var body: some View {
        ZStack {
            ConcreteRoom(dimmed: library.tab != .home, lit: library.state.isRecording)
            screen
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                DockBar(library: library, permissions: permissions)
                    .padding(.bottom, 16)
            }
        }
        .background(shortcuts)
        .ignoresSafeArea()
        .frame(minWidth: 860, minHeight: 620)
        .preferredColorScheme(.dark)
    }

    /// Shortcuts with no on-screen button: ⌘, for settings, ⌘F to search, Esc to go back.
    private var shortcuts: some View {
        Group {
            Button("") { library.selection = .settings }
                .keyboardShortcut(",", modifiers: .command)
            Button("") {
                if library.tab != .meetings { library.showMeetings() }
                DispatchQueue.main.async { Self.focusSearchField() }
            }
            .keyboardShortcut("f", modifiers: .command)
            Button("") {
                if !library.query.isEmpty {
                    library.query = ""
                } else if library.tab != .home {
                    library.selection = nil
                }
            }
            .keyboardShortcut(.cancelAction)
        }
        .buttonStyle(.plain)
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    /// The search field is the first text field on both the home screen and the meetings screen.
    private static func focusSearchField() {
        guard let window = NSApp.keyWindow, let root = window.contentView else { return }
        func first(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for sub in view.subviews { if let found = first(in: sub) { return found } }
            return nil
        }
        if let field = first(in: root) { window.makeFirstResponder(field) }
    }

    /// The app name next to the window buttons, and the current state on the right outside the home screen.
    private var topBar: some View {
        HStack {
            Text(verbatim: "RecordCall")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .padding(.leading, 76)
            Spacer()
            if library.tab != .home, library.state != .idle {
                HStack(spacing: 6) {
                    Circle().fill(library.state.dot).frame(width: 6, height: 6)
                    Text(library.state.title)
                    if library.state.isRecording {
                        StateSubtitle(state: library.state).foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Pill().fill(Theme.glass))
                .overlay(Pill().stroke(Theme.edge, lineWidth: 1).padding(0.5))
                .padding(.trailing, 12)
            }
        }
        .frame(height: 28)
        .padding(.top, 2)
        .allowsHitTesting(false)
    }

    @ViewBuilder private var screen: some View {
        switch library.tab {
        case .home:
            HomeView(library: library, permissions: permissions, actions: actions)
        case .meetings:
            MeetingsView(library: library, player: player, actions: actions)
                .padding(.horizontal, 16)
                .padding(.top, 44)
                .padding(.bottom, Theme.dockClearance)
        case .settings:
            SettingsScreen(library: library, model: settingsModel, permissions: permissions)
                .padding(.horizontal, 16)
                .padding(.top, 44)
                .padding(.bottom, Theme.dockClearance)
        }
    }
}

/// The floating dock at the bottom of the window.
private struct DockBar: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject var permissions: PermissionsModel

    var body: some View {
        HStack(spacing: 4) {
            DockItem(title: tr("nav.home"), symbol: "house", selected: library.tab == .home, key: "1") {
                library.selection = nil
            }
            DockItem(title: tr("nav.meetings"), symbol: "waveform", selected: library.tab == .meetings, key: "2") {
                library.showMeetings()
            }
            // The badge leads straight to what is left to set up.
            DockItem(
                title: tr("common.settings"),
                symbol: "gearshape",
                selected: library.tab == .settings,
                badge: permissions.pending.count,
                key: "3"
            ) {
                if library.tab != .settings {
                    library.selection = permissions.pending.isEmpty ? .settings : .permissions
                }
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(white: 0.12, opacity: 0.86)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.edge))
    }
}

private struct DockItem: View {
    let title: String
    let symbol: String
    let selected: Bool
    var badge = 0
    /// With Command: ⌘1, ⌘2, ⌘3.
    var key: KeyEquivalent?
    let action: () -> Void
    @StateObject private var hovering = Box(false)

    var body: some View {
        button.keyboardShortcut(key.map { KeyboardShortcut($0, modifiers: .command) })
    }

    private var button: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 16))
                    .frame(height: 20)
                    .overlay(alignment: .topTrailing) {
                        if badge > 0 {
                            Text(verbatim: "\(badge)")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.black)
                                .frame(minWidth: 14, minHeight: 14)
                                .background(Circle().fill(Color.orange))
                                .offset(x: 11, y: -5)
                        }
                    }
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.white.opacity(selected ? 0.95 : 0.6))
            .padding(.horizontal, 8)
            .frame(minWidth: 76, minHeight: 48)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(selected ? 0.12 : hovering.value ? 0.06 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering.value = $0 }
    }
}

/// The home screen: the recording lamp standing in the room, the state, the action, the search.
private struct HomeView: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject var permissions: PermissionsModel
    let actions: AppActions

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                // The lamp stands just in front of the floor line drawn by the backdrop.
                Color.clear.frame(height: max(Theme.floorY(geometry.size.height) + 24 - Theme.orbSize * 1.05, 36))
                Button(action: primaryAction) {
                    GroundedOrb(mood: library.state.mood)
                }
                .buttonStyle(.plain)
                .help(primaryTitle)
                Text(library.state.title)
                    .font(.system(size: 32, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 24)
                    .frame(height: 40)
                status
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondary)
                    .frame(height: 20)
                    .padding(.top, 4)
                Button(action: primaryAction) {
                    Label(primaryTitle, systemImage: library.state.isRecording ? "stop.fill" : "record.circle")
                }
                .buttonStyle(GlassButtonStyle(kind: library.state == .idle || library.state == .transcribing ? .solid : .record))
                .keyboardShortcut(.defaultAction)
                .padding(.top, 20)
                // Return in an empty field triggers the default button, as everywhere on the Mac.
                GlassSearchField(
                    text: query,
                    onSubmit: { if library.query.isEmpty { primaryAction() } else { library.showMeetings() } },
                    showsSubmit: true
                )
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 40)
                    .padding(.top, 16)
                recents
                    .frame(height: 20)
                    .padding(.top, 12)
                    .padding(.horizontal, 24)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Writes to the model after the view update: SwiftUI forbids publishing during it.
    private var query: Binding<String> {
        Binding(get: { library.query }, set: { value in DispatchQueue.main.async { library.query = value } })
    }

    private var status: some View {
        HStack(spacing: 8) {
            if library.state != .idle {
                Circle().fill(library.state.dot).frame(width: 6, height: 6)
            }
            if library.state == .idle, library.entries.isEmpty {
                Text(tr("empty.detail"))
            } else {
                StateSubtitle(state: library.state)
            }
        }
        .lineLimit(1)
    }

    private var primaryTitle: String {
        switch library.state {
        case .idle, .transcribing: tr("action.startRecording")
        case .callDetected: tr("action.record")
        case .recording: tr("action.stop")
        }
    }

    private func primaryAction() {
        switch library.state {
        case .idle, .transcribing: actions.startManual()
        case .callDetected: actions.acceptDetected()
        case .recording: actions.stop()
        }
    }

    /// Below the search: the permissions to set up if any, then the latest meetings.
    private var recents: some View {
        let pending = permissions.pending.count
        return HStack(spacing: 24) {
            if pending > 0 {
                Button { library.selection = .permissions } label: {
                    Label(tr("permissions.pendingCount", pending), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            ForEach(library.entries.prefix(pending > 0 ? 2 : 3)) { entry in
                RecentLink(entry: entry) { library.selection = .meeting(entry.id) }
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 12))
    }
}

/// A recent meeting, as a plain line of text below the search.
private struct RecentLink: View {
    let entry: LibraryModel.Entry
    let action: () -> Void
    @StateObject private var hovering = Box(false)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(entry.meeting.title)
                    .foregroundStyle(hovering.value ? Color.white : Theme.secondary)
                Text(MeetingLibrary.shortWhen(for: entry.meeting.startedAt, now: Date()))
                    .foregroundStyle(Theme.muted)
                    .monospacedDigit()
            }
            .lineLimit(1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering.value = $0 }
    }
}

/// Meetings: the list on the left, the open meeting on the right, each in its glass panel.
private struct MeetingsView: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject var player: PlayerModel
    let actions: AppActions

    var body: some View {
        HStack(spacing: 12) {
            list
                .frame(width: 280)
                .glassPanel()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassPanel()
        }
    }

    /// Writes to the model after the view update: SwiftUI forbids publishing during it.
    private var query: Binding<String> {
        Binding(get: { library.query }, set: { value in DispatchQueue.main.async { library.query = value } })
    }

    private var list: some View {
        VStack(spacing: 0) {
            GlassSearchField(text: query, height: 32)
                .font(.system(size: 13))
                .padding(.horizontal, 12)
                .padding(.top, 12)
            // Hand-drawn list: the system one highlights the selection in blue.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(library.sections) { section in
                        Text(section.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.muted)
                            .padding(.horizontal, 12)
                            .padding(.top, 16)
                            .padding(.bottom, 4)
                        ForEach(section.entries) { entry in
                            MeetingListRow(
                                entry: entry,
                                transcribing: library.isTranscribing(entry),
                                selected: library.selection == .meeting(entry.id)
                            ) {
                                library.selection = .meeting(entry.id)
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }
            .focusable()
            .focusEffectDisabled()
            .onMoveCommand { direction in
                switch direction {
                case .down: library.selectAdjacent(1)
                case .up: library.selectAdjacent(-1)
                case .left: player.seek(to: max(player.currentTime - 10, 0))
                case .right: player.seek(to: min(player.currentTime + 10, player.duration))
                @unknown default: break
                }
            }
            .overlay {
                if library.sections.isEmpty, !library.query.isEmpty {
                    Text(tr("search.noResults")).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let entry = library.selectedEntry {
            MeetingDetailView(entry: entry, library: library, player: player, actions: actions)
        } else {
            EmptyLibraryView(library: library, actions: actions)
        }
    }
}

/// A row of the meeting list, with its selection and hover states.
private struct MeetingListRow: View {
    let entry: LibraryModel.Entry
    let transcribing: Bool
    let selected: Bool
    let action: () -> Void
    @StateObject private var hovering = Box(false)

    var body: some View {
        Button(action: action) {
            MeetingRow(entry: entry, transcribing: transcribing)
                .padding(.horizontal, 12)
                .frame(height: 48)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(selected ? 0.1 : hovering.value ? 0.05 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering.value = $0 }
    }
}

private struct MeetingRow: View {
    let entry: LibraryModel.Entry
    let transcribing: Bool

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.meeting.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            switch entry.meeting.status {
            case .recording:
                Image(systemName: "record.circle.fill").foregroundStyle(Theme.record).help(tr("state.recording"))
            case .recorded:
                ProgressView().controlSize(.small).help(tr("state.transcribingShort"))
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help(tr("status.failed"))
            case .transcribed:
                EmptyView()
            }
        }
    }

    private var subtitle: String {
        entry.meeting.status == .recording ? entry.timeText : "\(entry.timeText) · \(entry.durationText)"
    }
}

private struct EmptyLibraryView: View {
    @ObservedObject var library: LibraryModel
    let actions: AppActions

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "waveform")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            if library.entries.isEmpty {
                Text(tr("empty.title")).font(.title3)
                Text(tr("empty.detail"))
                    .foregroundStyle(.secondary)
                Button(tr("action.startRecording")) { actions.startManual() }
                    .buttonStyle(GlassButtonStyle(kind: .solid))
                    .padding(.top, 6)
                    .disabled(library.state.isRecording)
            } else {
                Text(tr("empty.choose")).font(.title3).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

private struct MeetingDetailView: View {
    let entry: LibraryModel.Entry
    @ObservedObject var library: LibraryModel
    @ObservedObject var player: PlayerModel
    let actions: AppActions
    @StateObject private var confirmingDelete = Box(false)
    @StateObject private var copied = Box(false)

    private var meeting: Meeting { entry.meeting }
    private var busy: Bool { meeting.status == .recording || library.isTranscribing(entry) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 16)
            Rectangle().fill(Theme.edge).frame(height: 1)
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: entry.id + (entry.hasAudio ? "+" : "-")) {
            player.load(entry.hasAudio ? entry.audioURL : nil)
        }
        .onDisappear { player.pause() }
        .confirmationDialog(tr("delete.confirm.title"), isPresented: $confirmingDelete.value) {
            Button(tr("delete.confirm.action"), role: .destructive) { actions.delete(entry.folder) }
                .keyboardShortcut(.defaultAction)
            Button(tr("common.cancel"), role: .cancel) {}
        } message: {
            Text(tr("delete.confirm.message"))
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(meeting.title).font(.system(size: 20, weight: .semibold))
                Text(meeting.status == .recording ? entry.dateText : "\(entry.dateText) · \(entry.durationText)")
                    .foregroundStyle(.secondary)
            }
            if player.isAvailable {
                HStack(spacing: 10) {
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.black.opacity(0.85))
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.white.opacity(0.92)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.space, modifiers: [])
                    .help(player.isPlaying ? tr("player.pause") : tr("player.play"))
                    .background(
                        Button("") { player.toggle() }
                            .keyboardShortcut(.return, modifiers: [])
                            .buttonStyle(.plain)
                            .opacity(0)
                            .accessibilityHidden(true)
                    )
                    Slider(
                        value: Binding(get: { player.currentTime }, set: { player.seek(to: $0) }),
                        in: 0...max(player.duration, 0.1)
                    )
                    .tint(.white)
                    Text("\(MeetingLibrary.clock(player.currentTime)) / \(MeetingLibrary.clock(player.duration))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button { player.cycleSpeed() } label: {
                        Text(PlaybackSpeed.label(player.speed))
                            .monospacedDigit()
                            .fontWeight(.semibold)
                            .frame(width: 34)
                    }
                    .buttonStyle(GlassButtonStyle(compact: true))
                    .help(tr("player.speed"))
                }
            }
            HStack(spacing: 8) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(MarkdownRenderer.render(meeting), forType: .string)
                    copied.value = true
                    Task { try? await Task.sleep(for: .seconds(1.5)); copied.value = false }
                } label: {
                    Label(copied.value ? tr("action.copied") : tr("action.copy"), systemImage: copied.value ? "checkmark" : "doc.on.doc")
                }
                .disabled(meeting.segments.isEmpty)
                .keyboardShortcut("c", modifiers: [.command, .shift])
                Button { actions.retranscribe(entry.folder) } label: {
                    Label(tr("action.retranscribe"), systemImage: "arrow.clockwise")
                }
                .disabled(busy || !entry.hasAudio)
                .keyboardShortcut("r", modifiers: .command)
                if library.webhookConfigured {
                    Button { actions.resendWebhook(entry.folder) } label: {
                        Label(tr("action.resendWebhook"), systemImage: "paperplane")
                    }
                    .disabled(meeting.status != .transcribed)
                }
                Button { NSWorkspace.shared.activateFileViewerSelecting([entry.folder]) } label: {
                    Label(tr("action.folder"), systemImage: "folder")
                }
                Spacer()
                Button(role: .destructive) { confirmingDelete.value = true } label: {
                    Label(tr("action.delete"), systemImage: "trash")
                }
                .buttonStyle(GlassButtonStyle(kind: .danger, compact: true))
                .disabled(busy)
                .keyboardShortcut(.delete, modifiers: [])
                .background(
                    Button("") { confirmingDelete.value = true }
                        .keyboardShortcut(.delete, modifiers: .command)
                        .buttonStyle(.plain)
                        .opacity(0)
                        .disabled(busy)
                        .accessibilityHidden(true)
                )
            }
            .buttonStyle(GlassButtonStyle(compact: true))
        }
    }

    @ViewBuilder private var content: some View {
        if meeting.status == .recording {
            StatusMessage(symbol: "record.circle.fill", tint: .red, title: tr("state.recording"),
                          detail: tr("detail.recording.detail"))
        } else if library.isTranscribing(entry) {
            VStack(spacing: 10) {
                ProgressView()
                Text(tr("state.transcribing")).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if meeting.status == .failed {
            StatusMessage(symbol: "exclamationmark.triangle.fill", tint: .orange, title: tr("detail.failed.title"),
                          detail: entry.hasAudio ? tr("detail.failed.withAudio") : tr("detail.failed.noAudio"))
        } else if meeting.segments.isEmpty {
            StatusMessage(symbol: "text.badge.xmark", tint: .secondary, title: tr("detail.noSpeech"), detail: "")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(meeting.segments.enumerated()), id: \.offset) { _, segment in
                        SegmentRow(
                            segment: segment,
                            name: meeting.speakerName(for: segment),
                            onRename: { actions.renameSpeaker(entry.folder, segment.voice, $0) },
                            isCurrent: player.isAvailable && player.currentTime >= segment.start && player.currentTime < segment.end
                        ) {
                            player.seek(to: segment.start)
                            player.play()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct SegmentRow: View {
    let segment: Segment
    let name: String
    let onRename: (String) -> Void
    let isCurrent: Bool
    let onSeek: () -> Void
    @StateObject private var renaming = Box(false)
    @StateObject private var draft = Box("")

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Button(action: onSeek) {
                Text(MeetingLibrary.clock(segment.start))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain)
            .help(tr("player.listenFromHere"))
            .frame(width: 44, alignment: .leading)
            speaker
                .frame(width: 84, alignment: .leading)
            Text(segment.text.trimmingCharacters(in: .whitespaces))
                .font(.system(size: 14))
                .lineSpacing(3)
                .foregroundStyle(.white.opacity(segment.speaker == .me ? 0.95 : 0.78))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(isCurrent ? Color.white.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

extension SegmentRow {
    private var nameLabel: some View {
        Text(name)
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .truncationMode(.tail)
            .foregroundStyle(segment.speaker == .me ? Color.white : Theme.secondary)
    }

    /// My own name is fixed; any other voice can be given its real name with a click.
    @ViewBuilder private var speaker: some View {
        if segment.speaker == .me {
            nameLabel
        } else {
            Button {
                draft.value = name == segment.speakerName ? "" : name
                renaming.value = true
            } label: { nameLabel }
                .buttonStyle(.plain)
                .help(tr("speaker.rename"))
                .popover(isPresented: Binding(get: { renaming.value }, set: { renaming.value = $0 }), arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(tr("speaker.rename.title")).font(.headline)
                        TextField(tr("speaker.rename.placeholder"), text: Binding(get: { draft.value }, set: { draft.value = $0 }))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 220)
                            .onSubmit(commit)
                        HStack {
                            Spacer()
                            Button(tr("common.cancel")) { renaming.value = false }
                            Button(tr("speaker.rename"), action: commit).keyboardShortcut(.defaultAction)
                        }
                    }
                    .padding(14)
                }
        }
    }

    private func commit() {
        renaming.value = false
        onRename(draft.value)
    }
}

private struct StatusMessage: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 30)).foregroundStyle(tint)
            Text(title).font(.title3)
            if !detail.isEmpty { Text(detail).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

/// The main window. The Dock icon exists only while it is open.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private let library: LibraryModel
    private let settingsModel: SettingsModel
    private let permissions: PermissionsModel
    private let actions: AppActions
    private var window: NSWindow?
    private var shownOnboarding = false
    /// Called once the window is closed.
    var onClose: () -> Void = {}

    /// A window minimized to the Dock counts: the user expects to find it again.
    var isVisible: Bool {
        guard let window else { return false }
        return window.isVisible || window.isMiniaturized
    }

    init(library: LibraryModel, settingsModel: SettingsModel, permissions: PermissionsModel, actions: AppActions) {
        self.library = library
        self.settingsModel = settingsModel
        self.permissions = permissions
        self.actions = actions
    }

    func show(selecting selection: SidebarSelection? = nil) {
        library.reload()
        settingsModel.refresh()
        permissions.refresh()
        if let selection {
            library.query = ""
            library.selection = selection
        } else if !permissions.pending.isEmpty, !shownOnboarding {
            // First opening with missing permissions: we start there.
            library.selection = .permissions
        }
        if window == nil {
            let root = MainWindowView(library: library, settingsModel: settingsModel, permissions: permissions, actions: actions)
            let window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.title = "RecordCall"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            // The backdrop goes all the way to the top: the title bar keeps only its buttons.
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(white: 0.12, alpha: 1)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setContentSize(NSSize(width: 1040, height: 680))
            window.center()
            window.setFrameAutosaveName("RecordCallMainWindow")
            self.window = window
        }
        shownOnboarding = true
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // On the next turn: the window is still visible during this callback.
        DispatchQueue.main.async { [weak self] in self?.onClose() }
    }
}

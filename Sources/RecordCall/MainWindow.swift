import AppKit
import RecordCallCore
import SwiftUI

struct MainWindowView: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject var settingsModel: SettingsModel
    @ObservedObject var permissions: PermissionsModel
    @StateObject private var player = PlayerModel()
    let actions: AppActions

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 230, ideal: 270, max: 360)
        } detail: {
            detail
        }
        .frame(minWidth: 820, minHeight: 500)
    }

    /// Écrit dans le modèle après la mise à jour de la vue : SwiftUI interdit de publier pendant.
    private func deferred<Value>(_ keyPath: ReferenceWritableKeyPath<LibraryModel, Value>) -> Binding<Value> {
        Binding(
            get: { library[keyPath: keyPath] },
            set: { value in DispatchQueue.main.async { library[keyPath: keyPath] = value } }
        )
    }

    private var sidebar: some View {
        List(selection: deferred(\.selection)) {
            if !permissions.pending.isEmpty {
                Label {
                    Text(tr("common.permissions"))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .badge(permissions.pending.count)
                .tag(SidebarSelection.permissions)
            }
            ForEach(library.sections) { section in
                Section(section.title) {
                    ForEach(section.entries) { entry in
                        MeetingRow(entry: entry, transcribing: library.isTranscribing(entry))
                            .tag(SidebarSelection.meeting(entry.id))
                    }
                }
            }
        }
        .searchable(text: deferred(\.query), placement: .sidebar, prompt: tr("search.prompt"))
        .overlay {
            if library.sections.isEmpty, !library.query.isEmpty {
                Text(tr("search.noResults")).foregroundStyle(.secondary)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                if permissions.pending.isEmpty {
                    Button { library.selection = .permissions } label: {
                        Label(tr("common.permissions"), systemImage: "checkmark.shield")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                library.selection == .permissions ? Color.primary.opacity(0.1) : .clear,
                                in: RoundedRectangle(cornerRadius: 6)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 8)
                    .padding(.top, 8)
                }
                Button { library.selection = .settings } label: {
                    Label(tr("common.settings"), systemImage: "gearshape")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            library.selection == .settings ? Color.primary.opacity(0.1) : .clear,
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(8)
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if library.selection == .settings {
            SettingsView(model: settingsModel)
                .navigationTitle(tr("common.settings"))
        } else if library.selection == .permissions {
            PermissionsView(permissions: permissions, library: library)
                .navigationTitle(tr("common.permissions"))
        } else if let entry = library.selectedEntry {
            MeetingDetailView(entry: entry, library: library, player: player, actions: actions)
                .navigationTitle(entry.meeting.title)
        } else {
            EmptyLibraryView(library: library, actions: actions)
                .navigationTitle("RecordCall")
        }
    }
}

private struct MeetingRow: View {
    let entry: LibraryModel.Entry
    let transcribing: Bool

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.meeting.title).lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            switch entry.meeting.status {
            case .recording:
                Image(systemName: "record.circle.fill").foregroundStyle(.red).help(tr("state.recording"))
            case .recorded:
                ProgressView().controlSize(.small).help(tr("state.transcribingShort"))
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help(tr("status.failed"))
            case .transcribed:
                EmptyView()
            }
        }
        .padding(.vertical, 2)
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
                    .padding(.top, 6)
                    .disabled({ if case .recording = library.state { return true } else { return false } }())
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
                .padding(.bottom, 14)
            Divider()
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: entry.id + (entry.hasAudio ? "+" : "-")) {
            player.load(entry.hasAudio ? entry.audioURL : nil)
        }
        .onDisappear { player.pause() }
        .confirmationDialog(tr("delete.confirm.title"), isPresented: $confirmingDelete.value) {
            Button(tr("delete.confirm.action"), role: .destructive) { actions.delete(entry.folder) }
            Button(tr("common.cancel"), role: .cancel) {}
        } message: {
            Text(tr("delete.confirm.message"))
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(meeting.title).font(.title2.weight(.semibold))
                Text(meeting.status == .recording ? entry.dateText : "\(entry.dateText) · \(entry.durationText)")
                    .foregroundStyle(.secondary)
            }
            if player.isAvailable {
                HStack(spacing: 10) {
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .frame(width: 18, height: 18)
                    }
                    .keyboardShortcut(.space, modifiers: [])
                    .help(player.isPlaying ? tr("player.pause") : tr("player.play"))
                    Slider(
                        value: Binding(get: { player.currentTime }, set: { player.seek(to: $0) }),
                        in: 0...max(player.duration, 0.1)
                    )
                    Text("\(MeetingLibrary.clock(player.currentTime)) / \(MeetingLibrary.clock(player.duration))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button { player.cycleSpeed() } label: {
                        Text(PlaybackSpeed.label(player.speed))
                            .monospacedDigit()
                            .fontWeight(.semibold)
                            .frame(width: 34)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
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
                Button { actions.retranscribe(entry.folder) } label: {
                    Label(tr("action.retranscribe"), systemImage: "arrow.clockwise")
                }
                .disabled(busy || !entry.hasAudio)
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
                .disabled(busy)
            }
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
                            isCurrent: player.isAvailable && player.currentTime >= segment.start && player.currentTime < segment.end
                        ) {
                            player.seek(to: segment.start)
                            player.play()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }
}

private struct SegmentRow: View {
    let segment: Segment
    let isCurrent: Bool
    let onSeek: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button(action: onSeek) {
                Text(MeetingLibrary.clock(segment.start))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(tr("player.listenFromHere"))
            .frame(width: 58, alignment: .leading)
            Text(segment.speaker.displayName)
                .lineLimit(1)
                .fontWeight(.semibold)
                .foregroundStyle(segment.speaker == .me ? .primary : .secondary)
                .frame(width: 68, alignment: .leading)
            Text(segment.text.trimmingCharacters(in: .whitespaces))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(isCurrent ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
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

/// La fenêtre principale. L'icône du Dock n'existe que tant qu'elle est ouverte.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private let library: LibraryModel
    private let settingsModel: SettingsModel
    private let permissions: PermissionsModel
    private let actions: AppActions
    private var window: NSWindow?
    private var shownOnboarding = false
    /// Appelé une fois la fenêtre fermée.
    var onClose: () -> Void = {}

    /// Une fenêtre réduite dans le Dock compte : l'utilisateur s'attend à la retrouver.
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
            // Première ouverture avec des autorisations manquantes : on commence par là.
            library.selection = .permissions
        } else if library.selection == nil, let first = library.entries.first {
            library.selection = .meeting(first.id)
        }
        if window == nil {
            let root = MainWindowView(library: library, settingsModel: settingsModel, permissions: permissions, actions: actions)
            let window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.title = "RecordCall"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setContentSize(NSSize(width: 980, height: 640))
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
        // Au tour suivant : la fenêtre est encore visible pendant ce rappel.
        DispatchQueue.main.async { [weak self] in self?.onClose() }
    }
}

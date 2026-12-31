import AppKit
import RecordCallCore
import SwiftUI

enum MenuState: Equatable {
    case idle
    case callDetected(AudioProcess)
    case recording(since: Date)
    case transcribing
}

/// L'icône de la barre de menus et son panneau.
@MainActor
final class MenuBarController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let library: LibraryModel
    private let permissions: PermissionsModel

    init(library: LibraryModel, permissions: PermissionsModel, actions: AppActions) {
        self.library = library
        self.permissions = permissions
        super.init()
        let panel = StatusPanelView(library: library, permissions: permissions, actions: actions) { [weak self] in self?.popover.performClose(nil) }
        let hosting = NSHostingController(rootView: panel)
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting
        popover.behavior = .transient
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggle(_:))
        setState(.idle)
    }

    func setState(_ state: MenuState) {
        let (symbol, tint): (String, NSColor?) = switch state {
        case .idle: ("record.circle", nil)
        case .callDetected: ("record.circle.fill", nil)
        case .recording: ("record.circle.fill", .systemRed)
        case .transcribing: ("waveform", nil)
        }
        var image = NSImage(systemSymbolName: symbol, accessibilityDescription: "RecordCall")
        if let tint {
            image = image?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [tint]))
            image?.isTemplate = false
        } else {
            image?.isTemplate = true
        }
        statusItem.button?.image = image
    }

    @objc private func toggle(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            library.reload()
            permissions.refresh()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}

struct StatusPanelView: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject var permissions: PermissionsModel
    let actions: AppActions
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            primaryButton
            warnings
            if !library.entries.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Dernières réunions")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.bottom, 2)
                    ForEach(library.entries.prefix(3)) { entry in
                        RecentRow(entry: entry, transcribing: library.isTranscribing(entry)) {
                            close()
                            actions.openMeeting(entry.folder)
                        }
                    }
                }
            }
            Divider()
            HStack(spacing: 4) {
                Button("Ouvrir RecordCall") { close(); actions.openMainWindow() }
                Spacer()
                Button { close(); actions.openSettings() } label: { Image(systemName: "gearshape") }
                    .help("Réglages")
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                    .help("Quitter RecordCall")
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 26))
                .foregroundStyle(isRecording ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                subtitle
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private var isRecording: Bool {
        if case .recording = library.state { return true }
        return false
    }

    private var symbol: String {
        switch library.state {
        case .idle: "record.circle"
        case .callDetected: "phone.circle.fill"
        case .recording: "record.circle.fill"
        case .transcribing: "waveform"
        }
    }

    private var title: String {
        switch library.state {
        case .idle: "Prêt"
        case .callDetected: "Appel détecté"
        case .recording: "Enregistrement en cours"
        case .transcribing: "Transcription en cours…"
        }
    }

    @ViewBuilder private var subtitle: some View {
        switch library.state {
        case .idle: Text("Aucun appel en cours")
        case let .callDetected(app): Text("\(app.name) utilise le micro")
        case let .recording(since): Text(since, style: .timer).monospacedDigit()
        case .transcribing: Text("Le texte arrive dans un instant")
        }
    }

    @ViewBuilder private var primaryButton: some View {
        switch library.state {
        case .idle, .transcribing:
            bigButton("Démarrer un enregistrement", symbol: "record.circle", prominent: false) { actions.startManual() }
        case .callDetected:
            bigButton("Enregistrer", symbol: "record.circle.fill", prominent: true) { actions.acceptDetected() }
        case .recording:
            bigButton("Arrêter", symbol: "stop.fill", prominent: true) { actions.stop() }
        }
    }

    private func bigButton(_ title: String, symbol: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Group {
            if prominent {
                Button(action: action) { Label(title, systemImage: symbol).frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
            } else {
                Button(action: action) { Label(title, systemImage: symbol).frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
            }
        }
        .controlSize(.large)
    }

    @ViewBuilder private var warnings: some View {
        let count = permissions.pending.count
        if count > 0 {
            Button { close(); actions.openPermissions() } label: {
                Label(count == 1 ? "1 autorisation à régler" : "\(count) autorisations à régler", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.orange)
        }
    }
}

private struct RecentRow: View {
    let entry: LibraryModel.Entry
    let transcribing: Bool
    let action: () -> Void
    @StateObject private var hovering = Box(false)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(entry.meeting.title).lineLimit(1)
                Spacer(minLength: 4)
                switch entry.meeting.status {
                case .recording: Image(systemName: "record.circle.fill").foregroundStyle(.red)
                case .recorded: ProgressView().controlSize(.small)
                case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                case .transcribed: EmptyView()
                }
                Text(when).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(hovering.value ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering.value = $0 }
    }

    private var when: String {
        let day = MeetingLibrary.dayTitle(for: entry.meeting.startedAt, now: Date())
        if day == "Aujourd'hui" { return entry.timeText }
        if day == "Hier" { return "Hier, \(entry.timeText)" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "d MMM"
        return formatter.string(from: entry.meeting.startedAt)
    }
}

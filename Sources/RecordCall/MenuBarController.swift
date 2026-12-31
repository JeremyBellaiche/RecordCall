import AppKit
import RecordCallCore

enum MenuState {
    case idle
    case callDetected(AudioProcess)
    case recording(since: Date)
    case transcribing
}

struct RecentMeetingItem {
    let title: String
    let folder: URL
    let hasTranscript: Bool
    let canRetranscribe: Bool
    let canResendWebhook: Bool
}

/// L'icône de la barre de menus et son menu. Le menu est reconstruit à chaque ouverture.
final class MenuBarController: NSObject, NSMenuDelegate {
    var onAcceptDetected: (() -> Void)?
    var onManualStart: (() -> Void)?
    var onStop: (() -> Void)?
    var onOpenMeetingsFolder: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenMeeting: ((URL) -> Void)?
    var onRetranscribe: ((URL) -> Void)?
    var onResendWebhook: ((URL) -> Void)?
    var recentMeetings: () -> [RecentMeetingItem] = { [] }
    var notificationsDenied = false
    var meetingsFolderUnreadable: () -> Bool = { false }

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var state: MenuState = .idle

    override init() {
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        setState(.idle)
    }

    func setState(_ state: MenuState) {
        self.state = state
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

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        switch state {
        case .idle:
            menu.addItem(item("Démarrer un enregistrement") { [weak self] in self?.onManualStart?() })
        case let .callDetected(app):
            menu.addItem(item("Appel en cours (\(app.name)) — Enregistrer") { [weak self] in self?.onAcceptDetected?() })
        case let .recording(since):
            menu.addItem(label("Enregistrement en cours — \(Self.duration(since: since))"))
            menu.addItem(item("Arrêter") { [weak self] in self?.onStop?() })
        case .transcribing:
            menu.addItem(label("Transcription en cours…"))
            menu.addItem(item("Démarrer un enregistrement") { [weak self] in self?.onManualStart?() })
        }

        if notificationsDenied {
            menu.addItem(label("Notifications désactivées dans Réglages Système"))
        }

        menu.addItem(.separator())
        menu.addItem(item("Ouvrir le dossier des réunions") { [weak self] in self?.onOpenMeetingsFolder?() })

        if meetingsFolderUnreadable() {
            menu.addItem(item("Dossier des réunions illisible — autoriser RecordCall…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                    NSWorkspace.shared.open(url)
                }
            })
        }

        let recents = recentMeetings()
        if !recents.isEmpty {
            let parent = NSMenuItem(title: "Réunions récentes", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            for meeting in recents {
                let entry = NSMenuItem(title: meeting.title, action: nil, keyEquivalent: "")
                let actions = NSMenu()
                actions.autoenablesItems = false
                actions.addItem(item("Ouvrir") { [weak self] in self?.onOpenMeeting?(meeting.folder) })
                if meeting.canRetranscribe {
                    actions.addItem(item("Retranscrire") { [weak self] in self?.onRetranscribe?(meeting.folder) })
                }
                if meeting.canResendWebhook {
                    actions.addItem(item("Renvoyer au webhook") { [weak self] in self?.onResendWebhook?(meeting.folder) })
                }
                entry.submenu = actions
                submenu.addItem(entry)
            }
            parent.submenu = submenu
            menu.addItem(parent)
        }

        menu.addItem(.separator())
        menu.addItem(item("Réglages…", key: ",") { [weak self] in self?.onOpenSettings?() })
        menu.addItem(item("Quitter RecordCall", key: "q") { NSApp.terminate(nil) })
    }

    // MARK: - Construction des éléments

    private func item(_ title: String, key: String = "", _ handler: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: key)
        item.target = self
        item.representedObject = Handler(handler)
        return item
    }

    private func label(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    @objc private func run(_ sender: NSMenuItem) {
        (sender.representedObject as? Handler)?.run()
    }

    private final class Handler {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
    }

    private static func duration(since: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(since)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

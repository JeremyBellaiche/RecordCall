import AppKit
import RecordCallCore

enum MenuState {
    case idle
    case callDetected(AudioProcess)
    case recording(since: Date)
    case transcribing
}

final class MenuBarController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

    override init() {
        super.init()
    }

    func setState(_ state: MenuState) {
        statusItem.button?.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "RecordCall")
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Quitter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }
}

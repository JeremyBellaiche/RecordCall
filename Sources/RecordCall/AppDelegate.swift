import AppKit
import RecordCallCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menu: MenuBarController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu = MenuBarController()
        menu.setState(.idle)
    }
}

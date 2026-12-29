import AppKit
import RecordCallCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: AppCoordinator!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let settings = AppSettings()
        coordinator = AppCoordinator(
            settings: settings,
            store: MeetingStore(settings: settings),
            menu: MenuBarController(),
            notifier: Notifier()
        )
        coordinator.start()
    }
}

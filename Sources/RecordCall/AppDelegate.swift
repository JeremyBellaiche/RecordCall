import AppKit
import RecordCallCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: AppCoordinator!
    private var instanceLock: InstanceLock?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Une seule instance : une seconde prendrait l'enregistrement en cours de la
        // première pour un plantage et finaliserait ses fichiers sous ses pieds.
        let lockURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RecordCall/instance.lock")
        guard let lock = InstanceLock(url: lockURL) else {
            NSLog("RecordCall est déjà lancé : cette seconde instance se ferme.")
            exit(0)
        }
        instanceLock = lock

        let settings = AppSettings()
        coordinator = AppCoordinator(
            settings: settings,
            store: MeetingStore(settings: settings),
            menu: MenuBarController(),
            notifier: Notifier()
        )
        coordinator.start()
        // `--show-settings` ouvre la fenêtre de réglages dès le lancement.
        if CommandLine.arguments.contains("--show-settings") {
            coordinator.showSettings()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard coordinator != nil else { return .terminateNow }
        Task { @MainActor in
            await coordinator.prepareToQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

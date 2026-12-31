import AppKit
import CoreServices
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

        NSApp.mainMenu = Self.makeMainMenu()

        let settings = AppSettings()
        let store = MeetingStore(settings: settings)
        let library = LibraryModel(store: store, settings: settings)
        let actions = AppActions()
        let permissions = PermissionsModel(store: store)
        coordinator = AppCoordinator(
            settings: settings,
            store: store,
            menu: MenuBarController(library: library, permissions: permissions, actions: actions),
            notifier: Notifier(),
            library: library,
            actions: actions,
            permissions: permissions,
            updates: UpdateController.makeIfConfigured()
        )
        coordinator.start()
        // Relancée par une mise à jour silencieuse : elle revient sans ouvrir de fenêtre.
        let relaunchedByUpdate = UpdateController.consumeSilentRelaunch()

        if CommandLine.arguments.contains("--show-settings") {
            coordinator.showSettings()
        } else if !Self.launchedAsLoginItem && !relaunchedByUpdate {
            // Lancée à la main : on montre la fenêtre. À l'ouverture de session, l'app reste discrète.
            coordinator.showMainWindow()
        }
    }

    /// Clic sur l'icône du Dock, ou nouveau lancement alors que l'app tourne déjà.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        coordinator?.showMainWindow()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard coordinator != nil else { return .terminateNow }
        Task { @MainActor in
            await coordinator.prepareToQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private static var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    /// Sans menu principal, ⌘C, ⌘V, ⌘W et ⌘Q ne fonctionnent pas dans la fenêtre.
    private static func makeMainMenu() -> NSMenu {
        let main = NSMenu()

        let app = NSMenu()
        app.addItem(withTitle: tr("mainmenu.hide"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: tr("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: "RecordCall", action: nil, keyEquivalent: "").submenu = app

        let edit = NSMenu(title: tr("mainmenu.edit"))
        edit.addItem(withTitle: tr("mainmenu.undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(.separator())
        edit.addItem(withTitle: tr("mainmenu.cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: tr("mainmenu.copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: tr("mainmenu.paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: tr("mainmenu.selectAll"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        main.addItem(withTitle: tr("mainmenu.edit"), action: nil, keyEquivalent: "").submenu = edit

        let window = NSMenu(title: tr("mainmenu.window"))
        window.addItem(withTitle: tr("mainmenu.close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: tr("mainmenu.minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        main.addItem(withTitle: tr("mainmenu.window"), action: nil, keyEquivalent: "").submenu = window

        return main
    }
}

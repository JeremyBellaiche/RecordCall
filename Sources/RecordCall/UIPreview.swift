import AppKit
import RecordCallCore
import SwiftUI

/// Diagnostic : `RecordCall --render-ui <dossier des réunions> <dossier de sortie>`
/// dessine la fenêtre principale et le panneau de la barre de menus dans des PNG.
@MainActor
enum UIPreview {
    static func run(meetingsFolder: String, output: String) -> Int32 {
        let suite = "recordcall-preview-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.meetingsFolder = URL(fileURLWithPath: meetingsFolder, isDirectory: true)
        let store = MeetingStore(settings: settings)
        let library = LibraryModel(store: store, settings: settings)
        let actions = AppActions()
        let settingsModel = SettingsModel(settings: settings, store: store, engine: WhisperEngine(), updates: UpdateController.makeIfConfigured(), onIgnoredAppsChanged: {})
        library.reload()
        let permissions = PermissionsModel(store: store, defaults: defaults)
        // Tout autorisé d'abord ; les écrans d'autorisations manquantes viennent à la fin.
        permissions.recordSystemAudio(captured: true)
        let out = URL(fileURLWithPath: output, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        func mainWindow(_ name: String) {
            snapshot(
                MainWindowView(library: library, settingsModel: settingsModel, permissions: permissions, actions: actions),
                size: NSSize(width: 1040, height: 680), appearance: .darkAqua, to: out.appendingPathComponent(name)
            )
        }
        func panel(_ name: String, appearance: NSAppearance.Name = .darkAqua) {
            snapshot(StatusPanelView(library: library, permissions: permissions, actions: actions, close: {}), size: nil, appearance: appearance, to: out.appendingPathComponent(name))
        }

        library.selection = nil
        mainWindow("fenetre-accueil.png")
        let withText = library.entries.first { !$0.meeting.segments.isEmpty } ?? library.entries.first
        library.selection = withText.map { .meeting($0.id) }
        mainWindow("fenetre-reunion.png")
        library.selection = library.entries.last.map { .meeting($0.id) }
        mainWindow("fenetre-autre-reunion.png")
        library.selection = .meetings
        mainWindow("fenetre-reunions-vide.png")
        library.selection = .settings
        mainWindow("fenetre-reglages.png")
        library.settingsSection = .transcription
        mainWindow("fenetre-reglages-transcription.png")
        library.settingsSection = .webhook
        mainWindow("fenetre-reglages-webhook.png")
        library.settingsSection = .ignoredApps
        mainWindow("fenetre-reglages-apps.png")
        library.selection = .permissions
        mainWindow("fenetre-autorisations-pretes.png")

        panel("panneau-repos.png")
        library.update(state: .callDetected(AudioProcess(bundleID: "company.thebrowser.dia", name: "Dia")), transcribing: [])
        panel("panneau-appel.png")
        library.selection = nil
        mainWindow("fenetre-accueil-appel.png")
        library.update(state: .recording(since: Date().addingTimeInterval(-754)), transcribing: [])
        panel("panneau-enregistrement.png")
        mainWindow("fenetre-accueil-enregistrement.png")
        library.selection = withText.map { .meeting($0.id) }
        mainWindow("fenetre-reunion-enregistrement.png")
        library.update(state: .transcribing, transcribing: [])
        panel("panneau-transcription.png")
        library.selection = nil
        mainWindow("fenetre-accueil-transcription.png")

        permissions.recordSystemAudio(captured: false)
        library.update(state: .idle, transcribing: [])
        mainWindow("fenetre-accueil-autorisations.png")
        panel("panneau-autorisations.png")
        library.selection = .permissions
        mainWindow("fenetre-autorisations.png")
        print("Images écrites dans \(out.path)")
        return 0
    }

    private static func snapshot<V: View>(_ view: V, size: NSSize?, appearance: NSAppearance.Name, to url: URL) {
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.title = "RecordCall"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = NSAppearance(named: appearance)
        if let size { window.setContentSize(size) } else { window.setContentSize(hosting.view.fittingSize) }
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderFrontRegardless()
        // Laisse SwiftUI poser la mise en page avant la capture.
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        guard let frameView = window.contentView?.superview ?? window.contentView,
              let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { return }
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }
}

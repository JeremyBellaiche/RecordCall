import AppKit
import RecordCallCore
import SwiftUI

/// Diagnostic: `RecordCall --render-ui <meetings folder> <output folder>`
/// draws the main window and the menu bar panel into PNGs.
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
        // Everything granted first; the missing-permission screens come at the end.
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
        mainWindow("window-home.png")
        let withText = library.entries.first { !$0.meeting.segments.isEmpty } ?? library.entries.first
        library.selection = withText.map { .meeting($0.id) }
        mainWindow("window-meeting.png")
        library.selection = library.entries.last.map { .meeting($0.id) }
        mainWindow("window-other-meeting.png")
        library.selection = .meetings
        mainWindow("window-meetings-empty.png")
        library.selection = .settings
        mainWindow("window-settings.png")
        library.settingsSection = .transcription
        mainWindow("window-settings-transcription.png")
        library.settingsSection = .webhook
        mainWindow("window-settings-webhook.png")
        library.settingsSection = .ignoredApps
        mainWindow("window-settings-ignored-apps.png")
        library.settingsSection = .beta
        mainWindow("window-settings-beta.png")
        library.settingsSection = .general
        library.selection = .permissions
        mainWindow("window-permissions-ready.png")

        let live = LiveModel()
        live.status = .ok
        live.lines = [
            LiveLine(speaker: .others, start: 0, end: 4, text: "Franchement, votre prix est au-dessus de ce qu'on a vu ailleurs."),
            LiveLine(speaker: .me, start: 8, end: 12, text: "Oui, mais chez nous la maintenance est incluse."),
            LiveLine(speaker: .others, start: 14, end: 18, text: "Sur trois ans, ça fait quand même beaucoup."),
        ]
        live.replies = ["Vous disiez que la maintenance était votre premier poste de coût.", "Sur trois ans, que comparez-vous exactement ?"]
        snapshot(LivePanelView(model: live, close: {}), size: LivePanel.size, appearance: .darkAqua, to: out.appendingPathComponent("live-panel.png"))
        live.replies = []
        live.status = .waitingForTranscription
        snapshot(LivePanelView(model: live, close: {}), size: LivePanel.size, appearance: .darkAqua, to: out.appendingPathComponent("live-panel-waiting.png"))

        panel("panel-idle.png")
        library.update(state: .callDetected(AudioProcess(bundleID: "company.thebrowser.dia", name: "Dia")), transcribing: [])
        panel("panel-call.png")
        library.selection = nil
        mainWindow("window-home-call.png")
        library.update(state: .recording(since: Date().addingTimeInterval(-754)), transcribing: [])
        panel("panel-recording.png")
        mainWindow("window-home-recording.png")
        library.selection = withText.map { .meeting($0.id) }
        mainWindow("window-meeting-recording.png")
        library.update(state: .transcribing, transcribing: [])
        panel("panel-transcribing.png")
        library.selection = nil
        mainWindow("window-home-transcribing.png")

        permissions.recordSystemAudio(captured: false)
        library.update(state: .idle, transcribing: [])
        mainWindow("window-home-permissions.png")
        panel("panel-permissions.png")
        library.selection = .permissions
        mainWindow("window-permissions.png")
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
        // Lets SwiftUI settle the layout before the capture.
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        guard let frameView = window.contentView?.superview ?? window.contentView,
              let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { return }
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }
}

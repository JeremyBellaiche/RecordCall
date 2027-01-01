#if DEBUG || RECORDCALL_DIAGNOSTICS
import AppKit
import RecordCallCore
import SwiftUI

/// Diagnostic: `RecordCall --render-ui <meetings folder> <output folder>`
/// draws the main window and the menu bar panel into PNGs, in dark and in light appearance.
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
        // The assistants, against a throwaway home: Claude connected, ChatGPT not yet.
        let fakeHome = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: fakeHome) }
        let helper = "/Applications/RecordCall.app/Contents/MacOS/recordcall-mcp"
        let connector = AssistantConnector(home: fakeHome, helperPath: helper, isInstalled: { $0.alwaysListed || $0 == .antigravity })
        try? connector.connect(.claude)
        try? FileManager.default.createDirectory(at: fakeHome.appendingPathComponent(".cursor"), withIntermediateDirectories: true)
        let assistants = AssistantsModel(connector: connector, helperPath: helper)
        let settingsModel = SettingsModel(settings: settings, store: store, engine: WhisperEngine(), updates: UpdateController.makeIfConfigured(), assistants: assistants, onIgnoredAppsChanged: {})
        library.reload()
        let permissions = PermissionsModel(store: store, defaults: defaults)
        // Everything granted first; the missing-permission screens come at the end.
        permissions.recordSystemAudio(captured: true)
        let out = URL(fileURLWithPath: output, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        // Each screen in both appearances: the app follows the Mac's.
        let firstSection = library.settingsSection
        for (appearance, suffix) in [(NSAppearance.Name.darkAqua, ""), (.aqua, "-light")] {
            permissions.recordSystemAudio(captured: true)
            library.update(state: .idle, transcribing: [])
            library.settingsSection = firstSection
            func mainWindow(_ name: String) {
                snapshot(
                    MainWindowView(library: library, settingsModel: settingsModel, permissions: permissions, actions: actions),
                    size: NSSize(width: 1040, height: 680), appearance: appearance, to: out.appendingPathComponent(name + suffix + ".png")
                )
            }
            func panel(_ name: String) {
                snapshot(StatusPanelView(library: library, permissions: permissions, actions: actions, close: {}), size: nil, appearance: appearance, to: out.appendingPathComponent(name + suffix + ".png"))
            }

            library.selection = nil
            mainWindow("window-home")
            let withText = library.entries.first { !$0.meeting.segments.isEmpty } ?? library.entries.first
            library.selection = withText.map { .meeting($0.id) }
            mainWindow("window-meeting")
            library.selection = library.entries.last.map { .meeting($0.id) }
            mainWindow("window-other-meeting")
            library.selection = .meetings
            mainWindow("window-meetings-empty")
            library.selection = .settings
            mainWindow("window-settings")
            library.settingsSection = .transcription
            mainWindow("window-settings-transcription")
            library.settingsSection = .webhook
            mainWindow("window-settings-webhook")
            library.settingsSection = .assistants
            mainWindow("window-settings-assistants")
            library.settingsSection = .ignoredApps
            mainWindow("window-settings-ignored-apps")
            library.settingsSection = .beta
            mainWindow("window-settings-beta")
            library.selection = .permissions
            mainWindow("window-permissions-ready")

            let live = LiveModel()
            live.status = .ok
            live.lines = [
                LiveLine(speaker: .others, start: 0, end: 4, text: "Honestly, your quote is above what we have seen elsewhere."),
                LiveLine(speaker: .me, start: 8, end: 12, text: "Yes, but maintenance is included in ours."),
                LiveLine(speaker: .others, start: 14, end: 18, text: "Over three years, that is still a lot."),
            ]
            live.replies = ["You said maintenance was your biggest cost.", "Over three years, what exactly are you comparing?"]
            snapshot(LivePanelView(model: live, close: {}), size: LivePanel.size, appearance: appearance, to: out.appendingPathComponent("live-panel" + suffix + ".png"))
            live.replies = []
            live.status = .waitingForTranscription
            snapshot(LivePanelView(model: live, close: {}), size: LivePanel.size, appearance: appearance, to: out.appendingPathComponent("live-panel-waiting" + suffix + ".png"))

            panel("panel-idle")
            library.update(state: .callDetected(AudioProcess(bundleID: "company.thebrowser.dia", name: "Dia")), transcribing: [])
            panel("panel-call")
            library.selection = nil
            mainWindow("window-home-call")
            library.update(state: .recording(since: Date().addingTimeInterval(-754)), transcribing: [])
            panel("panel-recording")
            mainWindow("window-home-recording")
            library.selection = withText.map { .meeting($0.id) }
            mainWindow("window-meeting-recording")
            library.update(state: .transcribing, transcribing: [])
            panel("panel-transcribing")
            library.selection = nil
            mainWindow("window-home-transcribing")

            permissions.recordSystemAudio(captured: false)
            library.update(state: .idle, transcribing: [])
            mainWindow("window-home-permissions")
            panel("panel-permissions")
            library.selection = .permissions
            mainWindow("window-permissions")
        }
        // The appearance changes under an open window: it must end up like window-home-light.png.
        library.selection = nil
        snapshot(
            MainWindowView(library: library, settingsModel: settingsModel, permissions: permissions, actions: actions),
            size: NSSize(width: 1040, height: 680), appearance: .darkAqua, switchingTo: .aqua, to: out.appendingPathComponent("window-home-permissions-switched.png")
        )
        print("Images écrites dans \(out.path)")
        return 0
    }

    private static func snapshot<V: View>(_ view: V, size: NSSize?, appearance: NSAppearance.Name, switchingTo next: NSAppearance.Name? = nil, to url: URL) {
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
        if let next {
            window.appearance = NSAppearance(named: next)
            RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        }
        guard let frameView = window.contentView?.superview ?? window.contentView,
              let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { return }
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }
}
#endif

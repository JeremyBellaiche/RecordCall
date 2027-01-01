import AppKit
import RecordCallCore
import ServiceManagement
import UserNotifications

/// Complete uninstall, from the settings: the app, what it downloaded and what macOS
/// remembers about it. Everything goes to the Trash, nothing is erased for good.
@MainActor
enum Uninstaller {
    /// Asks for confirmation. Nil if the user cancels; otherwise whether the meetings go too.
    static func confirm() -> Bool? {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = tr("uninstall.confirm.title")
        alert.informativeText = tr("uninstall.confirm.message")
        let remove = alert.addButton(withTitle: tr("uninstall.confirm.action"))
        remove.hasDestructiveAction = true
        // Return must not uninstall: Cancel is the default button.
        remove.keyEquivalent = ""
        let cancel = alert.addButton(withTitle: tr("common.cancel"))
        cancel.keyEquivalent = "\r"
        let meetings = NSButton(checkboxWithTitle: tr("uninstall.confirm.meetings"), target: nil, action: nil)
        meetings.state = .off
        alert.accessoryView = meetings
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return meetings.state == .on
    }

    /// Removes everything, then quits. To be called once the recording in progress is finalized.
    static func run(settings: AppSettings, includingMeetings: Bool) -> Never {
        try? SMAppService.mainApp.unregister()

        let bundleID = Bundle.main.bundleIdentifier
        if bundleID != nil {
            UNUserNotificationCenter.current().removeAllDeliveredNotifications()
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        }

        // The assistants would otherwise keep launching a server that is no longer there.
        let assistants = AssistantsModel.systemConnector()
        _ = assistants.disconnectAll()
        for backup in assistants.backups() {
            try? FileManager.default.trashItem(at: backup, resultingItemURL: nil)
        }

        let app = Bundle.main.bundleURL
        let plan = UninstallPlan(
            bundleID: bundleID ?? "dev.recordcall.app",
            appBundle: app,
            library: FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0],
            meetingsFolders: includingMeetings ? [settings.meetingsFolder, AppSettings.defaultMeetingsFolder] : []
        )
        var appLeftBehind = false
        for item in plan.items {
            do {
                try FileManager.default.trashItem(at: item, resultingItemURL: nil)
            } catch {
                NSLog("RecordCall : désinstallation, mise à la corbeille impossible : %@ (%@)", item.path, String(describing: error))
                if item == app { appLeftBehind = true }
            }
        }

        if let bundleID {
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
            if let script = UninstallPlan.cleanupScript(bundleID: bundleID, pid: ProcessInfo.processInfo.processIdentifier) {
                let shell = Process()
                shell.executableURL = URL(fileURLWithPath: "/bin/sh")
                shell.arguments = ["-c", script]
                shell.standardInput = FileHandle.nullDevice
                shell.standardOutput = FileHandle.nullDevice
                shell.standardError = FileHandle.nullDevice
                try? shell.run()
            }
        }

        // The app could not be moved (read-only volume, folder owned by someone else):
        // we show it in the Finder, the user finishes by hand.
        if appLeftBehind { NSWorkspace.shared.activateFileViewerSelecting([app]) }
        exit(0)
    }
}

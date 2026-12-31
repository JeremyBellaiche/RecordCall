import AppKit
import RecordCallCore
import UserNotifications

enum PromptAction {
    case record, ignore, alwaysIgnore
}

/// Notifications système : proposition d'enregistrer, transcription prête, erreurs.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onPromptAction: ((PromptAction) -> Void)?
    var onOpenMeeting: ((URL) -> Void)?

    private enum ID {
        static let promptCategory = "CALL_PROMPT"
        static let readyCategory = "TRANSCRIPT_READY"
        static let record = "RECORD"
        static let ignore = "IGNORE"
        static let alwaysIgnore = "ALWAYS_IGNORE"
        static let open = "OPEN"
        static let promptRequest = "call-prompt"
        static let folderKey = "folder"
    }

    /// UNUserNotificationCenter exige un bundle : indisponible quand le binaire est lancé nu.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    override init() {
        super.init()
        guard let center else { return }
        center.delegate = self
        let prompt = UNNotificationCategory(
            identifier: ID.promptCategory,
            actions: [
                UNNotificationAction(identifier: ID.record, title: tr("action.record"), options: []),
                UNNotificationAction(identifier: ID.ignore, title: tr("action.ignore"), options: []),
                UNNotificationAction(identifier: ID.alwaysIgnore, title: tr("action.alwaysIgnoreApp"), options: []),
            ],
            intentIdentifiers: [],
            options: []
        )
        let ready = UNNotificationCategory(
            identifier: ID.readyCategory,
            actions: [UNNotificationAction(identifier: ID.open, title: tr("action.open"), options: [.foreground])],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([prompt, ready])
    }

    func requestAuthorization() async -> Bool {
        guard let center else { return false }
        return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func showPrompt(for process: AudioProcess) {
        let content = UNMutableNotificationContent()
        content.title = tr("prompt.title")
        content.body = tr("prompt.body", process.name)
        content.categoryIdentifier = ID.promptCategory
        content.sound = .default
        post(content, identifier: ID.promptRequest)
    }

    func withdrawPrompt() {
        center?.removeDeliveredNotifications(withIdentifiers: [ID.promptRequest])
        center?.removePendingNotificationRequests(withIdentifiers: [ID.promptRequest])
    }

    func showTranscriptReady(title: String, folder: URL) {
        let content = UNMutableNotificationContent()
        content.title = tr("notification.ready")
        content.body = title
        content.categoryIdentifier = ID.readyCategory
        content.userInfo = [ID.folderKey: folder.path]
        post(content, identifier: UUID().uuidString)
    }

    func showError(_ message: String) {
        let content = UNMutableNotificationContent()
        content.title = "RecordCall"
        content.body = message
        post(content, identifier: UUID().uuidString)
    }

    private func post(_ content: UNNotificationContent, identifier: String) {
        guard let center else {
            NSLog("RecordCall (notification indisponible) : %@ — %@", content.title, content.body)
            return
        }
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil)) { error in
            if let error { NSLog("RecordCall : notification refusée : %@", error.localizedDescription) }
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let category = response.notification.request.content.categoryIdentifier
        let action = response.actionIdentifier
        let folderPath = response.notification.request.content.userInfo[ID.folderKey] as? String
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if category == ID.promptCategory {
                switch action {
                case ID.record: self.onPromptAction?(.record)
                case ID.ignore: self.onPromptAction?(.ignore)
                case ID.alwaysIgnore: self.onPromptAction?(.alwaysIgnore)
                default: break // toucher la notification sans choisir = aucune décision
                }
            } else if category == ID.readyCategory, action != UNNotificationDismissActionIdentifier, let folderPath {
                self.onOpenMeeting?(URL(fileURLWithPath: folderPath, isDirectory: true))
            }
        }
        completionHandler()
    }
}

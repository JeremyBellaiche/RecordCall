import AppKit
import RecordCallCore

/// Relie la détection, les notifications, le menu et (plus tard) l'enregistrement.
@MainActor
final class AppCoordinator {
    private let settings: AppSettings
    private let store: MeetingStore
    private let menu: MenuBarController
    private let notifier: Notifier
    private var detector = CallDetector()
    private var monitor: MicActivityMonitor?
    private var recordingSince: Date?

    init(settings: AppSettings, store: MeetingStore, menu: MenuBarController, notifier: Notifier) {
        self.settings = settings
        self.store = store
        self.menu = menu
        self.notifier = notifier
    }

    func start() {
        detector.excludedBundleIDs = settings.excludedBundleIDs

        menu.onAcceptDetected = { [weak self] in self?.send(.accepted(at: Date())) }
        menu.onManualStart = { [weak self] in self?.userRequestedManualStart() }
        menu.onStop = { [weak self] in self?.userRequestedStop() }
        menu.onOpenMeetingsFolder = { [weak self] in self?.openMeetingsFolder() }

        notifier.onPromptAction = { [weak self] action in
            MainActor.assumeIsolated { self?.handlePrompt(action) }
        }
        notifier.onOpenMeeting = { folder in
            let transcript = folder.appendingPathComponent("transcription.md")
            NSWorkspace.shared.open(FileManager.default.fileExists(atPath: transcript.path) ? transcript : folder)
        }

        Task { [weak self] in
            guard let self else { return }
            let granted = await self.notifier.requestAuthorization()
            self.menu.notificationsDenied = !granted
        }

        let monitor = MicActivityMonitor { [weak self] active, date in
            MainActor.assumeIsolated { self?.send(.snapshot(active: active, at: date)) }
        }
        monitor.start()
        self.monitor = monitor
        refreshMenu()
    }

    func userRequestedManualStart() {
        send(.manualStart(at: Date()))
    }

    func userRequestedStop() {
        send(.manualStop)
    }

    // MARK: - Détection

    private func send(_ event: DetectorEvent) {
        apply(detector.handle(event))
        refreshMenu()
    }

    private func handlePrompt(_ action: PromptAction) {
        switch action {
        case .record:
            send(.accepted(at: Date()))
        case .ignore:
            send(.ignored)
        case .alwaysIgnore:
            if case let .prompting(process) = detector.state {
                var ignored = settings.ignoredApps
                if !ignored.contains(process) { ignored.append(process) }
                settings.ignoredApps = ignored
                detector.excludedBundleIDs = settings.excludedBundleIDs
            }
            send(.ignored)
        }
    }

    func apply(_ effects: [DetectorEffect]) {
        for effect in effects {
            switch effect {
            case let .showPrompt(process):
                notifier.showPrompt(for: process)
            case .withdrawPrompt:
                notifier.withdrawPrompt()
            case let .startRecording(_, at):
                notifier.withdrawPrompt()
                recordingSince = at
            case .stopRecording:
                recordingSince = nil
            }
        }
    }

    private func refreshMenu() {
        switch detector.state {
        case .recording:
            menu.setState(.recording(since: recordingSince ?? Date()))
        case let .prompting(process), let .dismissed(process):
            menu.setState(.callDetected(process))
        case .idle, .candidate:
            menu.setState(.idle)
        }
    }

    private func openMeetingsFolder() {
        let folder = store.usedFallbackFolder ? AppSettings.defaultMeetingsFolder : settings.meetingsFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}

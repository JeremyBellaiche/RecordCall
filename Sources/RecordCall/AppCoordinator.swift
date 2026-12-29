import AppKit
import RecordCallAudio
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

    private struct Session {
        var meeting: Meeting
        let folder: URL
        let recorder: Recorder
    }

    private var session: Session?
    /// Démarrages et arrêts s'exécutent strictement l'un après l'autre.
    private var pipeline: Task<Void, Never> = Task {}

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
        enqueue { await self.recoverInterruptedRecordings() }
    }

    /// Termine proprement l'enregistrement en cours avant de quitter.
    func prepareToQuit() async {
        if session != nil || recordingSince != nil {
            send(.manualStop)
        }
        await pipeline.value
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
            case let .startRecording(process, at):
                notifier.withdrawPrompt()
                recordingSince = at
                enqueue { await self.startSession(app: process, at: at) }
            case .stopRecording:
                recordingSince = nil
                enqueue { await self.stopSession() }
            }
        }
    }

    // MARK: - Enregistrement

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = pipeline
        pipeline = Task { @MainActor in
            await previous.value
            await operation()
        }
    }

    private func startSession(app: AudioProcess?, at date: Date) async {
        do {
            let (meeting, folder) = try store.create(app: app, at: date)
            let recorder = Recorder(folder: folder)
            do {
                try await recorder.start()
            } catch {
                var failed = meeting
                failed.status = .failed
                try? store.save(failed, in: folder)
                throw error
            }
            session = Session(meeting: meeting, folder: folder, recorder: recorder)
            if store.usedFallbackFolder {
                notifier.showError("Dossier des réunions inaccessible : cette réunion est enregistrée dans Documents/Réunions.")
            }
        } catch {
            NSLog("RecordCall : démarrage impossible : %@", String(describing: error))
            notifier.showError("L'enregistrement n'a pas pu démarrer. Vérifiez les autorisations Microphone et Enregistrement de l'audio système dans Réglages Système.")
            send(.manualStop)
        }
    }

    private func stopSession() async {
        guard var current = session else { return }
        session = nil
        do {
            let result = try await current.recorder.stop()
            current.meeting.durationSeconds = result.durationSeconds
            current.meeting.status = .recorded
            try store.save(current.meeting, in: current.folder)
            if result.micSilent {
                notifier.showError("Le micro n'a rien capté. Vérifiez Réglages Système > Confidentialité > Microphone.")
            }
            if result.systemSilent {
                notifier.showError("Le son de l'ordinateur n'a pas été capté. Vérifiez Réglages Système > Confidentialité > Enregistrement de l'écran et de l'audio système.")
            }
            didRecord(folder: current.folder)
        } catch {
            NSLog("RecordCall : finalisation impossible : %@", String(describing: error))
            current.meeting.status = .failed
            try? store.save(current.meeting, in: current.folder)
            notifier.showError("L'enregistrement n'a pas pu être finalisé. Les fichiers restent dans le dossier de la réunion.")
        }
    }

    /// Après un plantage ou un arrêt brutal : finalise l'audio resté en pistes brutes.
    private func recoverInterruptedRecordings() async {
        for (meeting, folder) in store.pending() where meeting.status == .recording {
            var meeting = meeting
            if AudioFinalizer.hasRawTracks(in: folder) {
                let result = try? await Task.detached(priority: .utility) {
                    try AudioFinalizer.finalize(folder: folder)
                }.value
                if let result {
                    meeting.durationSeconds = result.durationSeconds
                    meeting.status = .recorded
                } else {
                    meeting.status = .failed
                }
            } else if FileManager.default.fileExists(atPath: folder.appendingPathComponent(AudioFiles.output).path) {
                meeting.status = .recorded
            } else {
                meeting.status = .failed
            }
            try? store.save(meeting, in: folder)
        }
        for (meeting, folder) in store.pending() where meeting.status == .recorded {
            didRecord(folder: folder)
        }
    }

    /// Une réunion est prête à être transcrite.
    private func didRecord(folder: URL) {
        // La file de transcription est branchée à la tâche 8.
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

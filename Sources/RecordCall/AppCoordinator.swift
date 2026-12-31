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
    private let library: LibraryModel
    private let actions: AppActions
    private let permissions: PermissionsModel
    private let updates: UpdateController?
    private var detector = CallDetector()
    private var monitor: MicActivityMonitor?
    private var recordingSince: Date?
    private let promptPanel = PromptPanel()

    private struct Session {
        var meeting: Meeting
        let folder: URL
        let recorder: Recorder
        /// Déjà signalé au démarrage : inutile de le redire à la fin.
        var warnedMic = false
        var warnedSystem = false
    }

    private var session: Session?
    private let engine = WhisperEngine()
    private var transcriptions: TranscriptionQueue!
    /// Réunions en attente ou en cours de transcription.
    private var transcribing = Set<URL>()
    /// Démarrages et arrêts s'exécutent strictement l'un après l'autre.
    private var pipeline: Task<Void, Never> = Task {}
    /// Opérations du pipeline pas encore terminées (démarrage, finalisation, reprise).
    private var pipelineDepth = 0

    init(settings: AppSettings, store: MeetingStore, menu: MenuBarController, notifier: Notifier, library: LibraryModel, actions: AppActions, permissions: PermissionsModel, updates: UpdateController? = nil) {
        self.settings = settings
        self.store = store
        self.menu = menu
        self.notifier = notifier
        self.library = library
        self.actions = actions
        self.permissions = permissions
        self.updates = updates
    }

    func start() {
        // Coordinateur disparu : on se déclare occupé, rien ne s'installe.
        updates?.activity = { [weak self] in self?.updateActivity ?? UpdateActivity(recording: true) }
        detector.excludedBundleIDs = settings.excludedBundleIDs
        transcriptions = TranscriptionQueue(engine: engine, store: store, settings: settings) { [weak self] folder, outcome in
            Task { @MainActor in self?.transcriptionFinished(folder: folder, outcome: outcome) }
        }

        actions.acceptDetected = { [weak self] in self?.send(.accepted(at: Date())) }
        actions.startManual = { [weak self] in self?.userRequestedManualStart() }
        actions.stop = { [weak self] in self?.userRequestedStop() }
        actions.openMainWindow = { [weak self] in self?.showMainWindow() }
        actions.openMeeting = { [weak self] folder in self?.showMainWindow(selecting: .meeting(folder.path)) }
        actions.openSettings = { [weak self] in self?.showSettings() }
        actions.openPermissions = { [weak self] in self?.showMainWindow(selecting: .permissions) }
        actions.retranscribe = { [weak self] folder in self?.retranscribe(folder: folder) }
        actions.resendWebhook = { [weak self] folder in self?.resendWebhook(folder: folder) }
        actions.delete = { [weak self] folder in self?.delete(folder: folder) }

        notifier.onPromptAction = { [weak self] action in
            MainActor.assumeIsolated { self?.handlePrompt(action) }
        }
        notifier.onOpenMeeting = { [weak self] folder in
            MainActor.assumeIsolated { self?.showMainWindow(selecting: .meeting(folder.path)) }
        }
        promptPanel.onAction = { [weak self] action in self?.handlePrompt(action) }

        Task { [weak self] in
            guard let self else { return }
            let granted = await self.notifier.requestAuthorization()
            self.library.notificationsDenied = !granted
            self.permissions.refresh()
        }

        let monitor = MicActivityMonitor { [weak self] active, date in
            MainActor.assumeIsolated { self?.send(.snapshot(active: active, at: date)) }
        }
        monitor.start()
        self.monitor = monitor
        library.reload()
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
        promptPanel.hide()
        notifier.withdrawPrompt()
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
                promptPanel.show(for: process)
            case .withdrawPrompt:
                notifier.withdrawPrompt()
                promptPanel.hide()
            case let .startRecording(process, at):
                notifier.withdrawPrompt()
                promptPanel.hide()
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
        pipelineDepth += 1
        pipeline = Task { @MainActor in
            await previous.value
            await operation()
            self.pipelineDepth -= 1
            self.library.reload()
            self.refreshMenu()
        }
    }

    private func startSession(app: AudioProcess?, at date: Date) async {
        do {
            let (meeting, folder) = try store.create(app: app, at: date)
            let recorder = Recorder(folder: folder)
            recorder.onProblem = { [weak self] message in
                Task { @MainActor in self?.notifier.showError(message) }
            }
            let report: CaptureStartReport
            do {
                report = try await recorder.start()
            } catch {
                var failed = meeting
                failed.status = .failed
                try? store.save(failed, in: folder)
                throw error
            }
            session = Session(
                meeting: meeting,
                folder: folder,
                recorder: recorder,
                warnedMic: !report.micAccessGranted || !report.micStarted,
                warnedSystem: !report.systemStarted
            )
            // Dit tout de suite, pendant qu'il est encore temps de corriger.
            for warning in CaptureWarnings.atStart(report) {
                notifier.showError(warning)
            }
            if store.usedFallbackFolder {
                notifier.showError(tr("error.folderFallback", AppSettings.defaultMeetingsFolder.lastPathComponent))
            }
        } catch {
            NSLog("RecordCall : démarrage impossible : %@", String(describing: error))
            notifier.showError(tr("error.startFailed"))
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
            // Un appel silencieux ne prouve rien ; un son capté prouve que l'accès est accordé.
            if !result.systemSilent { permissions.recordSystemAudio(captured: true) }
            if result.micSilent, !current.warnedMic {
                notifier.showError(tr("error.micSilent"))
            }
            if result.systemSilent, !current.warnedSystem {
                notifier.showError(tr("error.systemSilent"))
            }
            didRecord(folder: current.folder)
        } catch {
            NSLog("RecordCall : finalisation impossible : %@", String(describing: error))
            current.meeting.status = .failed
            try? store.save(current.meeting, in: current.folder)
            notifier.showError(tr("error.finalizeFailed"))
        }
    }

    /// Au lancement : sauve tout audio resté en pistes brutes (plantage, arrêt brutal,
    /// finalisation échouée) et reprend les transcriptions en attente.
    private func recoverInterruptedRecordings() async {
        for (_, folder) in store.allMeetings() {
            await recover(folder: folder)
        }
    }

    /// Amène une réunion aussi loin que possible : audio final, puis transcription.
    private func recover(folder: URL) async {
        guard var meeting = store.load(folder: folder) else { return }
        let hasAudio = { FileManager.default.fileExists(atPath: folder.appendingPathComponent(AudioFiles.output).path) }
        var action = RecoveryPlan.action(
            status: meeting.status,
            hasRawTracks: AudioFinalizer.hasRawTracks(in: folder),
            hasAudio: hasAudio()
        )
        if action == .finalizeAudio {
            let result = try? await Task.detached(priority: .utility) {
                try AudioFinalizer.finalize(folder: folder)
            }.value
            if let result {
                meeting.durationSeconds = result.durationSeconds
                meeting.status = .recorded
                action = .transcribe
            } else {
                // Les pistes brutes restent en place : nouvelle tentative au prochain lancement.
                meeting.status = .failed
                action = .none
            }
            try? store.save(meeting, in: folder)
        }
        switch action {
        case .transcribe:
            if meeting.status != .recorded {
                meeting.status = .recorded
                try? store.save(meeting, in: folder)
            }
            didRecord(folder: folder)
        case .markFailed:
            meeting.status = .failed
            try? store.save(meeting, in: folder)
        case .finalizeAudio, .none:
            break
        }
    }

    /// Une réunion est prête à être transcrite.
    private func didRecord(folder: URL) {
        // Un ensemble, pas un compteur : demander deux fois la même réunion ne compte qu'une fois.
        transcribing.insert(folder)
        refreshMenu()
        library.reload()
        Task { await transcriptions.enqueue(folder: folder) }
    }

    private func transcriptionFinished(folder: URL, outcome: TranscriptionOutcome) {
        transcribing.remove(folder)
        refreshMenu()
        library.reload()
        switch outcome {
        case let .done(meeting, webhookFailed):
            notifier.showTranscriptReady(title: meeting.title, folder: folder)
            if webhookFailed {
                notifier.showError(tr("error.webhookFailedRetry"))
            }
        case let .failed(_, error):
            NSLog("RecordCall : transcription impossible : %@", String(describing: error))
            notifier.showError(tr("error.transcriptionFailed"))
        }
    }

    // MARK: - Réunions

    /// Refait la transcription d'une réunion à partir de son audio ; l'identifiant ne change pas.
    func retranscribe(folder: URL) {
        guard var meeting = store.load(folder: folder), meeting.status != .recording else { return }
        meeting.status = .recorded
        try? store.save(meeting, in: folder)
        // Passe par la reprise : s'il reste des pistes brutes, l'audio est d'abord finalisé.
        enqueue { await self.recover(folder: folder) }
    }

    func resendWebhook(folder: URL) {
        Task {
            do {
                try await transcriptions.sendWebhook(folder: folder)
                notifier.showError(tr("info.webhookResent"))
            } catch {
                NSLog("RecordCall : renvoi au webhook en échec : %@", String(describing: error))
                notifier.showError(tr("error.webhookFailed"))
            }
        }
    }

    // MARK: - Réglages

    private var mainWindow: MainWindowController?
    private var settingsModel: SettingsModel?

    func showMainWindow(selecting selection: SidebarSelection? = nil) {
        if mainWindow == nil {
            let settingsModel = SettingsModel(
                settings: settings,
                store: store,
                engine: engine,
                updates: updates,
                onIgnoredAppsChanged: { [weak self] in
                    guard let self else { return }
                    self.detector.excludedBundleIDs = self.settings.excludedBundleIDs
                }
            )
            self.settingsModel = settingsModel
            mainWindow = MainWindowController(library: library, settingsModel: settingsModel, permissions: permissions, actions: actions)
            mainWindow?.onClose = { [weak self] in self?.updates?.activityChanged() }
        }
        mainWindow?.show(selecting: selection)
    }

    func showSettings() {
        showMainWindow(selecting: .settings)
    }

    /// Met une réunion à la corbeille, sauf si elle est en cours d'enregistrement ou de transcription.
    func delete(folder: URL) {
        guard session?.folder != folder, !transcribing.contains(folder) else { return }
        do {
            try FileManager.default.trashItem(at: folder, resultingItemURL: nil)
        } catch {
            NSLog("RecordCall : suppression impossible : %@", String(describing: error))
            notifier.showError(tr("error.trashFailed"))
        }
        library.reload()
    }

    /// Ouvre la transcription d'une réunion, ou son dossier si elle n'existe pas encore.
    static func open(_ folder: URL) {
        let transcript = folder.appendingPathComponent(TranscriptionQueue.transcriptFileName)
        NSWorkspace.shared.open(FileManager.default.fileExists(atPath: transcript.path) ? transcript : folder)
    }

    private func refreshMenu() {
        let state: MenuState = switch detector.state {
        case .recording: .recording(since: recordingSince ?? Date())
        case let .prompting(process), let .dismissed(process): .callDetected(process)
        case .idle, .candidate: transcribing.isEmpty ? .idle : .transcribing
        }
        if state != library.state { menu.setState(state) }
        library.update(state: state, transcribing: transcribing)
        updates?.activityChanged()
    }

    // MARK: - Mises à jour

    /// Ce qui retient une mise à jour : voir UpdatePolicy.
    var updateActivity: UpdateActivity {
        var activity = UpdateActivity(
            recording: session != nil || recordingSince != nil || pipelineDepth > 0,
            transcribing: !transcribing.isEmpty,
            windowVisible: mainWindow?.isVisible ?? false,
            downloadingModel: settingsModel?.isDownloadingModel ?? false
        )
        switch detector.state {
        case .recording: activity.recording = true
        case .candidate, .prompting, .dismissed: activity.callPending = true
        case .idle: break
        }
        return activity
    }

    private func openMeetingsFolder() {
        let folder = store.usedFallbackFolder ? AppSettings.defaultMeetingsFolder : settings.meetingsFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}

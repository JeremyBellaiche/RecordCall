import AppKit
import RecordCallCore
import Sparkle

/// Automatic updates (Sparkle). A downloaded version is installed only when
/// the app is idle: never during a recording or a transcription.
@MainActor
final class UpdateController: NSObject, ObservableObject, SPUUpdaterDelegate {
    private static let silentRelaunchKey = "updateSilentRelaunchAt"

    /// What the app is doing right now; provided by the coordinator. By default: busy, nothing gets installed.
    var activity: () -> UpdateActivity = { UpdateActivity(recording: true) }

    /// Check, download and install without asking anything.
    @Published var automatic = true {
        didSet {
            updater.automaticallyChecksForUpdates = automatic
            updater.automaticallyDownloadsUpdates = automatic
            // Re-enabled: an already downloaded version can go ahead.
            activityChanged()
        }
    }

    /// False while a check is already in progress.
    @Published private(set) var canCheck = false

    /// A recording or a transcription is in progress: no update on demand.
    @Published private(set) var busy = false

    /// A version is downloaded and waiting to be installed.
    @Published private(set) var updateReady = false

    /// What the settings button offers.
    var manualAction: ManualUpdateAction {
        UpdatePolicy.manualAction(updateReady: updateReady, canCheck: canCheck, busy: busy)
    }

    let version: String
    private let defaults: UserDefaults
    private var controller: SPUStandardUpdaterController!
    private var updater: SPUUpdater { controller.updater }
    private var canCheckObservation: NSKeyValueObservation?
    /// Silent installation ready, held until idle.
    private var pendingInstall: (() -> Void)? {
        didSet { updateReady = pendingInstall != nil }
    }
    /// Restart requested by the user, held until the recording or transcription ends.
    private var pendingRelaunch: (() -> Void)?

    /// Nothing if the bundle has no feed URL or public key: local and non-notarized builds.
    static func makeIfConfigured(bundle: Bundle = .main, defaults: UserDefaults = .standard) -> UpdateController? {
        func filled(_ key: String) -> Bool {
            !((bundle.object(forInfoDictionaryKey: key) as? String) ?? "").isEmpty
        }
        guard filled("SUFeedURL"), filled("SUPublicEDKey") else { return nil }
        return UpdateController(bundle: bundle, defaults: defaults)
    }

    /// True only once, if this launch follows a silent installation: the app then stays discreet.
    static func consumeSilentRelaunch(defaults: UserDefaults = .standard, now: Date = Date()) -> Bool {
        let markedAt = defaults.object(forKey: silentRelaunchKey) as? Date
        defaults.removeObject(forKey: silentRelaunchKey)
        return UpdatePolicy.isSilentRelaunch(markedAt: markedAt, now: now)
    }

    private init(bundle: Bundle, defaults: UserDefaults) {
        self.defaults = defaults
        version = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? ""
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        automatic = updater.automaticallyChecksForUpdates && updater.automaticallyDownloadsUpdates
        canCheck = updater.canCheckForUpdates
        canCheckObservation = updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] _, change in
            let value = change.newValue ?? false
            Task { @MainActor in self?.canCheck = value }
        }
    }

    /// Check requested by the user, with Sparkle's usual windows.
    func checkNow() {
        updater.checkForUpdates()
    }

    /// Installs the downloaded version right away, at the user's request: their open
    /// window does not hold it back, and the app will reopen its window on restart.
    func installNow() {
        guard let install = pendingInstall, !UpdatePolicy.mustPostponeRelaunch(activity()) else { return }
        pendingInstall = nil
        install()
    }

    /// To be called whenever the app's activity changes: starts what was waiting.
    func activityChanged() {
        let current = activity()
        let nowBusy = UpdatePolicy.mustPostponeRelaunch(current)
        if nowBusy != busy { busy = nowBusy }
        if let relaunch = pendingRelaunch, !UpdatePolicy.mustPostponeRelaunch(current) {
            pendingRelaunch = nil
            relaunch()
            return
        }
        if let install = pendingInstall, UpdatePolicy.canInstallSilently(current, automatic: automatic) {
            pendingInstall = nil
            defaults.set(Date(), forKey: Self.silentRelaunchKey)
            install()
        }
    }

    // MARK: - SPUUpdaterDelegate

    /// An update is downloaded and will install on quit: we get ahead of it as soon as the app is idle.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        pendingInstall = immediateInstallHandler
        // Outside Sparkle's callback: the installation can start right away.
        DispatchQueue.main.async { [weak self] in self?.activityChanged() }
        return true
    }

    /// The user clicked "Install and Relaunch": we wait for a recording or a transcription to end.
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard UpdatePolicy.mustPostponeRelaunch(activity()) else { return false }
        pendingRelaunch = installHandler
        return true
    }
}

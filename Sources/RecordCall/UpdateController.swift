import AppKit
import RecordCallCore
import Sparkle

/// Mises à jour automatiques (Sparkle). Une version téléchargée ne s'installe que lorsque
/// l'app est au repos : jamais pendant un enregistrement ou une transcription.
@MainActor
final class UpdateController: NSObject, ObservableObject, SPUUpdaterDelegate {
    private static let silentRelaunchKey = "updateSilentRelaunchAt"

    /// Ce que fait l'app en ce moment ; fourni par le coordinateur. Par défaut : occupée, on n'installe rien.
    var activity: () -> UpdateActivity = { UpdateActivity(recording: true) }

    /// Vérifier, télécharger et installer sans rien demander.
    @Published var automatic = true {
        didSet {
            updater.automaticallyChecksForUpdates = automatic
            updater.automaticallyDownloadsUpdates = automatic
            // Recochée : une version déjà téléchargée peut repartir.
            activityChanged()
        }
    }

    /// Faux pendant qu'une vérification est déjà en cours.
    @Published private(set) var canCheck = false

    /// Un enregistrement ou une transcription est en cours : pas de mise à jour à la demande.
    @Published private(set) var busy = false

    /// Une version est téléchargée et attend d'être installée.
    @Published private(set) var updateReady = false

    /// Ce que propose le bouton des réglages.
    var manualAction: ManualUpdateAction {
        UpdatePolicy.manualAction(updateReady: updateReady, canCheck: canCheck, busy: busy)
    }

    let version: String
    private let defaults: UserDefaults
    private var controller: SPUStandardUpdaterController!
    private var updater: SPUUpdater { controller.updater }
    private var canCheckObservation: NSKeyValueObservation?
    /// Installation silencieuse prête, retenue jusqu'au repos.
    private var pendingInstall: (() -> Void)? {
        didSet { updateReady = pendingInstall != nil }
    }
    /// Redémarrage demandé par l'utilisateur, retenu jusqu'à la fin de l'enregistrement ou de la transcription.
    private var pendingRelaunch: (() -> Void)?

    /// Rien si le bundle n'a pas d'adresse de flux ou de clé publique : builds locaux et non notarisés.
    static func makeIfConfigured(bundle: Bundle = .main, defaults: UserDefaults = .standard) -> UpdateController? {
        func filled(_ key: String) -> Bool {
            !((bundle.object(forInfoDictionaryKey: key) as? String) ?? "").isEmpty
        }
        guard filled("SUFeedURL"), filled("SUPublicEDKey") else { return nil }
        return UpdateController(bundle: bundle, defaults: defaults)
    }

    /// Vrai une seule fois, si ce lancement suit une installation silencieuse : l'app reste alors discrète.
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

    /// Vérification demandée par l'utilisateur, avec les fenêtres habituelles de Sparkle.
    func checkNow() {
        updater.checkForUpdates()
    }

    /// Installe tout de suite la version téléchargée, à la demande de l'utilisateur : sa fenêtre
    /// ouverte ne la retient pas, et l'app rouvrira sa fenêtre au redémarrage.
    func installNow() {
        guard let install = pendingInstall, !UpdatePolicy.mustPostponeRelaunch(activity()) else { return }
        pendingInstall = nil
        install()
    }

    /// À appeler dès que l'activité de l'app change : lance ce qui attendait.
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

    /// Une mise à jour est téléchargée et s'installera à la fermeture : on la devance dès le repos.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        pendingInstall = immediateInstallHandler
        // Hors du rappel de Sparkle : l'installation peut partir aussitôt.
        DispatchQueue.main.async { [weak self] in self?.activityChanged() }
        return true
    }

    /// L'utilisateur a cliqué « Installer et relancer » : on attend la fin d'un enregistrement ou d'une transcription.
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard UpdatePolicy.mustPostponeRelaunch(activity()) else { return false }
        pendingRelaunch = installHandler
        return true
    }
}

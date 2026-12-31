import Foundation

/// Ce que fait l'app au moment où une mise à jour est prête.
public struct UpdateActivity: Equatable, Sendable {
    /// Enregistrement en cours, ou en cours de finalisation.
    public var recording: Bool
    /// Appel détecté ou pressenti : proposition affichée ou écartée.
    public var callPending: Bool
    /// Au moins une réunion attend sa transcription ou est en train d'être transcrite.
    public var transcribing: Bool
    /// La fenêtre principale est à l'écran.
    public var windowVisible: Bool
    /// Un modèle de transcription est en cours de téléchargement depuis les réglages.
    public var downloadingModel: Bool

    public init(recording: Bool = false, callPending: Bool = false, transcribing: Bool = false, windowVisible: Bool = false, downloadingModel: Bool = false) {
        self.recording = recording
        self.callPending = callPending
        self.transcribing = transcribing
        self.windowVisible = windowVisible
        self.downloadingModel = downloadingModel
    }
}

/// Ce que propose le bouton des réglages.
public enum ManualUpdateAction: Equatable, Sendable {
    /// Chercher une nouvelle version.
    case check
    /// Installer la version déjà téléchargée et relancer.
    case install
    /// Rien pour l'instant : app occupée, ou vérification déjà en cours.
    case unavailable
}

/// Quand une mise à jour peut s'installer sans gêner.
public enum UpdatePolicy {
    /// Durée pendant laquelle un lancement est attribué à la mise à jour silencieuse qui l'a précédé.
    public static let silentRelaunchWindow: TimeInterval = 120

    /// Mise à jour que personne n'a demandée : l'app doit être au repos complet,
    /// sans quoi elle disparaîtrait sous les yeux de l'utilisateur. Si le mode automatique
    /// a été coupé entre-temps, elle attend la prochaine fermeture de l'app.
    public static func canInstallSilently(_ activity: UpdateActivity, automatic: Bool) -> Bool {
        automatic && !activity.recording && !activity.callPending && !activity.transcribing
            && !activity.windowVisible && !activity.downloadingModel
    }

    /// Une version déjà téléchargée fige la vérification : le bouton propose alors de l'installer.
    public static func manualAction(updateReady: Bool, canCheck: Bool, busy: Bool) -> ManualUpdateAction {
        if busy { return .unavailable }
        if updateReady { return .install }
        return canCheck ? .check : .unavailable
    }

    /// Mise à jour demandée par l'utilisateur : seuls un enregistrement ou une transcription la retiennent.
    public static func mustPostponeRelaunch(_ activity: UpdateActivity) -> Bool {
        activity.recording || activity.transcribing
    }

    /// Vrai si ce lancement suit de près une installation silencieuse. Un marqueur ancien
    /// (installation échouée) ou daté du futur (horloge reculée) ne compte pas.
    public static func isSilentRelaunch(markedAt: Date?, now: Date) -> Bool {
        guard let markedAt else { return false }
        let elapsed = now.timeIntervalSince(markedAt)
        return elapsed >= 0 && elapsed <= silentRelaunchWindow
    }
}

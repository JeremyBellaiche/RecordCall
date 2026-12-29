import Foundation

/// Ce qu'il faut faire d'une réunion retrouvée sur disque (au lancement ou avant de la retranscrire).
public enum RecoveryAction: Equatable, Sendable {
    /// Des pistes brutes sont encore là : produire `audio.m4a`.
    case finalizeAudio
    case transcribe
    case markFailed
    case none
}

public enum RecoveryPlan {
    public static func action(status: MeetingStatus, hasRawTracks: Bool, hasAudio: Bool) -> RecoveryAction {
        // Tant que des pistes brutes existent, l'audio n'est pas sauvé : c'est la priorité,
        // même pour une réunion déjà marquée en échec.
        if hasRawTracks { return .finalizeAudio }
        switch status {
        case .recording, .recorded:
            return hasAudio ? .transcribe : .markFailed
        case .transcribed, .failed:
            return .none
        }
    }
}

/// Verrou de fichier : garantit qu'une seule instance de l'app gère les réunions.
/// Une seconde instance prendrait un enregistrement en cours pour un plantage et le « réparerait ».
public final class InstanceLock {
    private let descriptor: Int32

    /// `nil` si une autre instance tient déjà le verrou.
    public init?(url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(url.path, O_CREAT | O_RDWR, 0o644)
        guard descriptor >= 0 else { return nil }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            return nil
        }
        self.descriptor = descriptor
    }

    deinit {
        flock(descriptor, LOCK_UN)
        close(descriptor)
    }
}

/// Ce qui a effectivement démarré quand un enregistrement commence.
public struct CaptureStartReport: Equatable, Sendable {
    public var micAccessGranted: Bool
    public var micStarted: Bool
    public var systemStarted: Bool

    public init(micAccessGranted: Bool, micStarted: Bool, systemStarted: Bool) {
        self.micAccessGranted = micAccessGranted
        self.micStarted = micStarted
        self.systemStarted = systemStarted
    }
}

public enum CaptureWarnings {
    /// Avertissements à afficher tout de suite, pendant qu'il est encore temps de corriger.
    public static func atStart(_ report: CaptureStartReport) -> [String] {
        var warnings: [String] = []
        if !report.micAccessGranted {
            warnings.append("RecordCall n'a pas accès au micro : votre voix ne sera pas enregistrée. Autorisez-le dans Réglages Système > Confidentialité > Microphone.")
        } else if !report.micStarted {
            warnings.append("Le micro n'a pas pu démarrer : votre voix ne sera pas enregistrée.")
        }
        if !report.systemStarted {
            warnings.append("Le son de l'ordinateur n'a pas pu être capté : les autres participants ne seront pas enregistrés. Vérifiez Réglages Système > Confidentialité > Enregistrement de l'écran et de l'audio système.")
        }
        return warnings
    }
}

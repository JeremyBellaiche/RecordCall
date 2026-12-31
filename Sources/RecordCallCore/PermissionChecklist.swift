import Foundation

/// Les autorisations macOS dont RecordCall a besoin, dans l'ordre où elles sont présentées.
public enum PermissionKind: String, CaseIterable, Sendable {
    case microphone
    case systemAudio
    case meetingsFolder
    case notifications
}

public enum PermissionState: Equatable, Sendable {
    case granted
    /// macOS n'a pas encore posé la question.
    case notAsked
    case denied
    /// macOS ne permet pas de connaître la réponse (son de l'ordinateur) : à vérifier par un essai.
    case unknown
}

public enum PermissionChecklist {
    /// Vrai si l'utilisateur a quelque chose à faire pour cette autorisation.
    public static func needsAttention(_ kind: PermissionKind, _ state: PermissionState) -> Bool {
        switch (kind, state) {
        case (_, .granted): false
        // Refuser les notifications est un choix : la fenêtre flottante les remplace.
        case (.notifications, .denied), (.notifications, .unknown): false
        default: true
        }
    }

    /// Autorisations encore à régler, dans l'ordre d'affichage.
    public static func pending(_ states: [PermissionKind: PermissionState]) -> [PermissionKind] {
        PermissionKind.allCases.filter { needsAttention($0, states[$0] ?? .unknown) }
    }
}

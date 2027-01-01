import Foundation

/// The macOS permissions RecordCall needs, in the order they are presented.
public enum PermissionKind: String, CaseIterable, Sendable {
    case microphone
    case systemAudio
    case meetingsFolder
    case notifications
}

public enum PermissionState: Equatable, Sendable {
    case granted
    /// macOS has not asked the question yet.
    case notAsked
    case denied
    /// macOS gives no way to know the answer (computer sound): to be checked with a trial.
    case unknown
}

public enum PermissionChecklist {
    /// True if the user has something to do for this permission.
    public static func needsAttention(_ kind: PermissionKind, _ state: PermissionState) -> Bool {
        switch (kind, state) {
        case (_, .granted): false
        // Declining notifications is a choice: the floating window replaces them.
        case (.notifications, .denied), (.notifications, .unknown): false
        default: true
        }
    }

    /// Permissions still to be sorted out, in display order.
    public static func pending(_ states: [PermissionKind: PermissionState]) -> [PermissionKind] {
        PermissionKind.allCases.filter { needsAttention($0, states[$0] ?? .unknown) }
    }
}

import Foundation

/// What the app is doing at the moment an update is ready.
public struct UpdateActivity: Equatable, Sendable {
    /// Recording in progress, or being finalised.
    public var recording: Bool
    /// Call detected or suspected: offer displayed or dismissed.
    public var callPending: Bool
    /// At least one meeting is waiting for its transcription or is being transcribed.
    public var transcribing: Bool
    /// The main window is on screen.
    public var windowVisible: Bool
    /// A transcription model is being downloaded from the settings.
    public var downloadingModel: Bool

    public init(recording: Bool = false, callPending: Bool = false, transcribing: Bool = false, windowVisible: Bool = false, downloadingModel: Bool = false) {
        self.recording = recording
        self.callPending = callPending
        self.transcribing = transcribing
        self.windowVisible = windowVisible
        self.downloadingModel = downloadingModel
    }
}

/// What the settings button offers.
public enum ManualUpdateAction: Equatable, Sendable {
    /// Check for a new version.
    case check
    /// Install the already downloaded version and relaunch.
    case install
    /// Nothing for now: app busy, or check already in progress.
    case unavailable
}

/// When an update can install without getting in the way.
public enum UpdatePolicy {
    /// Time during which a launch is attributed to the silent update that preceded it.
    public static let silentRelaunchWindow: TimeInterval = 120

    /// Update that nobody asked for: the app must be completely idle,
    /// otherwise it would vanish before the user's eyes. If automatic mode
    /// was turned off in the meantime, it waits for the next time the app quits.
    public static func canInstallSilently(_ activity: UpdateActivity, automatic: Bool) -> Bool {
        automatic && !activity.recording && !activity.callPending && !activity.transcribing
            && !activity.windowVisible && !activity.downloadingModel
    }

    /// An already downloaded version freezes the check: the button then offers to install it.
    public static func manualAction(updateReady: Bool, canCheck: Bool, busy: Bool) -> ManualUpdateAction {
        if busy { return .unavailable }
        if updateReady { return .install }
        return canCheck ? .check : .unavailable
    }

    /// Update requested by the user: only a recording or a transcription holds it back.
    public static func mustPostponeRelaunch(_ activity: UpdateActivity) -> Bool {
        activity.recording || activity.transcribing
    }

    /// True if this launch closely follows a silent install. An old marker
    /// (failed install) or one dated in the future (clock set back) does not count.
    public static func isSilentRelaunch(markedAt: Date?, now: Date) -> Bool {
        guard let markedAt else { return false }
        let elapsed = now.timeIntervalSince(markedAt)
        return elapsed >= 0 && elapsed <= silentRelaunchWindow
    }
}

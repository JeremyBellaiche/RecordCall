import Foundation

/// What to do with a meeting found on disk (at launch or before transcribing it again).
public enum RecoveryAction: Equatable, Sendable {
    /// Raw tracks are still there: produce `audio.m4a`.
    case finalizeAudio
    case transcribe
    case markFailed
    case none
}

public enum RecoveryPlan {
    public static func action(status: MeetingStatus, hasRawTracks: Bool, hasAudio: Bool) -> RecoveryAction {
        // As long as raw tracks exist, the audio is not saved: that is the priority,
        // even for a meeting already marked as failed.
        if hasRawTracks { return .finalizeAudio }
        switch status {
        case .recording, .recorded:
            return hasAudio ? .transcribe : .markFailed
        case .transcribed, .failed:
            return .none
        }
    }
}

/// File lock: guarantees that a single instance of the app manages the meetings.
/// A second instance would mistake a recording in progress for a crash and "repair" it.
public final class InstanceLock {
    private let descriptor: Int32

    /// `nil` if another instance already holds the lock.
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

/// What actually started when a recording begins.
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
    /// Warnings to show right away, while there is still time to fix things.
    public static func atStart(_ report: CaptureStartReport) -> [String] {
        var warnings: [String] = []
        if !report.micAccessGranted {
            warnings.append(tr("warning.micAccess"))
        } else if !report.micStarted {
            warnings.append(tr("warning.micStart"))
        }
        if !report.systemStarted {
            warnings.append(tr("warning.systemStart"))
        }
        return warnings
    }
}

import Foundation

public enum DetectorState: Equatable, Sendable {
    case idle
    /// An app holds the microphone, but not yet for long enough to notify.
    case candidate(AudioProcess, since: Date)
    /// The offer to record is displayed.
    case prompting(AudioProcess)
    /// Call ignored: we stay quiet as long as the app holds the microphone.
    case dismissed(AudioProcess)
    /// Recording in progress; `nil` = started by hand.
    case recording(AudioProcess?, releasedAt: Date?)
}

public enum DetectorEvent: Sendable {
    /// Apps holding the microphone right now. Sent every second.
    case snapshot(active: Set<AudioProcess>, at: Date)
    case accepted(at: Date)
    case ignored
    case manualStart(at: Date)
    case manualStop
}

public enum DetectorEffect: Equatable, Sendable {
    case showPrompt(AudioProcess)
    case withdrawPrompt
    case startRecording(AudioProcess?, at: Date)
    case stopRecording
}

/// Decides when to offer, start and stop a recording.
/// Pure logic: no dependency on Core Audio or the system clock.
public struct CallDetector: Sendable {
    public let startDelay: TimeInterval
    public let stopDelay: TimeInterval
    public var excludedBundleIDs: Set<String> = []
    public private(set) var state: DetectorState = .idle
    private var lastActive: Set<AudioProcess> = []
    /// Apps whose call was ignored and that still hold the microphone: we do not
    /// offer them again, but they do not prevent detecting another app's call.
    private var dismissed: Set<AudioProcess> = []

    public init(startDelay: TimeInterval = 5, stopDelay: TimeInterval = 10) {
        self.startDelay = startDelay
        self.stopDelay = stopDelay
    }

    public mutating func handle(_ event: DetectorEvent) -> [DetectorEffect] {
        switch event {
        case let .snapshot(active, at):
            return handleSnapshot(active.filter { !excludedBundleIDs.contains($0.bundleID) }, at: at)

        case let .accepted(at):
            switch state {
            case let .prompting(process), let .dismissed(process):
                dismissed.remove(process)
                state = .recording(process, releasedAt: nil)
                return [.startRecording(process, at: at)]
            default:
                return []
            }

        case .ignored:
            if case let .prompting(process) = state {
                dismissed.insert(process)
                state = .dismissed(process)
            }
            return []

        case let .manualStart(at):
            switch state {
            case .recording:
                return []
            case let .prompting(process):
                state = .recording(process, releasedAt: nil)
                return [.withdrawPrompt, .startRecording(process, at: at)]
            case let .dismissed(process):
                dismissed.remove(process)
                state = .recording(process, releasedAt: nil)
                return [.startRecording(process, at: at)]
            case .idle, .candidate:
                state = .recording(nil, releasedAt: nil)
                return [.startRecording(nil, at: at)]
            }

        case .manualStop:
            guard case let .recording(process, _) = state else { return [] }
            // If the call is still going, do not offer it again.
            if let process {
                if lastActive.contains(process) { dismissed.insert(process) }
            } else {
                dismissed.formUnion(lastActive)
            }
            state = restingState(lastActive)
            return [.stopRecording]
        }
    }

    private mutating func handleSnapshot(_ active: Set<AudioProcess>, at: Date) -> [DetectorEffect] {
        lastActive = active
        dismissed.formIntersection(active)   // an app that releases the microphone is forgotten
        switch state {
        case .idle, .dismissed:
            if let process = Self.pick(from: active.subtracting(dismissed)) {
                state = .candidate(process, since: at)
            } else {
                state = restingState(active)
            }
            return []

        case let .candidate(process, since):
            guard active.contains(process) else {
                state = restingState(active)
                return handleSnapshot(active, at: at)
            }
            guard at.timeIntervalSince(since) >= startDelay else { return [] }
            state = .prompting(process)
            return [.showPrompt(process)]

        case let .prompting(process):
            guard !active.contains(process) else { return [] }
            state = restingState(active)
            return [.withdrawPrompt]

        case let .recording(process, releasedAt):
            guard let process else { return [] }
            if active.contains(process) {
                state = .recording(process, releasedAt: nil)
                return []
            }
            let released = releasedAt ?? at
            if at.timeIntervalSince(released) >= stopDelay {
                state = restingState(active)
                return [.stopRecording]
            }
            state = .recording(process, releasedAt: released)
            return []
        }
    }

    /// Idle state: an ignored call still in progress stays offered in the menu.
    private func restingState(_ active: Set<AudioProcess>) -> DetectorState {
        Self.pick(from: dismissed.intersection(active)).map { .dismissed($0) } ?? .idle
    }

    /// Deterministic choice when several apps hold the microphone.
    private static func pick(from active: Set<AudioProcess>) -> AudioProcess? {
        active.min { $0.bundleID < $1.bundleID }
    }
}

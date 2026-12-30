import Foundation

public enum DetectorState: Equatable, Sendable {
    case idle
    /// Une app tient le micro, mais pas encore depuis assez longtemps pour notifier.
    case candidate(AudioProcess, since: Date)
    /// La proposition d'enregistrer est affichée.
    case prompting(AudioProcess)
    /// Appel ignoré : on se tait tant que l'app tient le micro.
    case dismissed(AudioProcess)
    /// Enregistrement en cours ; `nil` = démarré à la main.
    case recording(AudioProcess?, releasedAt: Date?)
}

public enum DetectorEvent: Sendable {
    /// Apps qui tiennent le micro à cet instant. Envoyé chaque seconde.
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

/// Décide quand proposer, démarrer et arrêter un enregistrement.
/// Logique pure : aucune dépendance à Core Audio ni à l'horloge système.
public struct CallDetector: Sendable {
    public let startDelay: TimeInterval
    public let stopDelay: TimeInterval
    public var excludedBundleIDs: Set<String> = []
    public private(set) var state: DetectorState = .idle
    private var lastActive: Set<AudioProcess> = []
    /// Apps dont l'appel a été ignoré et qui tiennent toujours le micro : on ne les
    /// repropose pas, mais elles n'empêchent pas de détecter l'appel d'une autre app.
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
            // Si l'appel dure encore, ne pas le reproposer.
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
        dismissed.formIntersection(active)   // une app qui relâche le micro est oubliée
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

    /// État de repos : un appel ignoré encore en cours reste proposé dans le menu.
    private func restingState(_ active: Set<AudioProcess>) -> DetectorState {
        Self.pick(from: dismissed.intersection(active)).map { .dismissed($0) } ?? .idle
    }

    /// Choix déterministe quand plusieurs apps tiennent le micro.
    private static func pick(from active: Set<AudioProcess>) -> AudioProcess? {
        active.min { $0.bundleID < $1.bundleID }
    }
}

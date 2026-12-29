import Foundation
import Testing
@testable import RecordCallCore

private let chrome = AudioProcess(bundleID: "com.google.Chrome", name: "Google Chrome")
private let teams = AudioProcess(bundleID: "com.microsoft.teams2", name: "Microsoft Teams")
private func t(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_000_000 + seconds) }

/// Envoie un snapshot par seconde de `from` à `to` inclus et renvoie tous les effets.
@discardableResult
private func hold(_ d: inout CallDetector, _ active: Set<AudioProcess>, from: TimeInterval, to: TimeInterval) -> [DetectorEffect] {
    var effects: [DetectorEffect] = []
    var s = from
    while s <= to {
        effects += d.handle(.snapshot(active: active, at: t(s)))
        s += 1
    }
    return effects
}

private func recordingDetector() -> CallDetector {
    var d = CallDetector()
    hold(&d, [chrome], from: 0, to: 5)
    _ = d.handle(.accepted(at: t(6)))
    return d
}

@Test func micHeldFourSecondsDoesNothing() {
    var d = CallDetector()
    #expect(hold(&d, [chrome], from: 0, to: 4).isEmpty)
    #expect(d.state == .candidate(chrome, since: t(0)))
}

@Test func micHeldFiveSecondsPrompts() {
    var d = CallDetector()
    #expect(hold(&d, [chrome], from: 0, to: 5) == [.showPrompt(chrome)])
    #expect(d.state == .prompting(chrome))
}

@Test func micReleasedBeforeDelayReturnsToIdle() {
    var d = CallDetector()
    hold(&d, [chrome], from: 0, to: 3)
    #expect(d.handle(.snapshot(active: [], at: t(4))).isEmpty)
    #expect(d.state == .idle)
}

@Test func acceptingPromptStartsRecording() {
    var d = CallDetector()
    hold(&d, [chrome], from: 0, to: 5)
    #expect(d.handle(.accepted(at: t(6))) == [.startRecording(chrome, at: t(6))])
    #expect(d.state == .recording(chrome, releasedAt: nil))
}

@Test func ignoredCallNeverPromptsAgainUntilReleased() {
    var d = CallDetector()
    hold(&d, [chrome], from: 0, to: 5)
    #expect(d.handle(.ignored).isEmpty)
    #expect(d.state == .dismissed(chrome))
    #expect(hold(&d, [chrome], from: 6, to: 120).isEmpty)
    #expect(d.handle(.snapshot(active: [], at: t(121))).isEmpty)
    #expect(d.state == .idle)
    #expect(hold(&d, [chrome], from: 200, to: 205) == [.showPrompt(chrome)])
}

@Test func dismissedCallCanStillBeAcceptedFromMenu() {
    var d = CallDetector()
    hold(&d, [chrome], from: 0, to: 5)
    _ = d.handle(.ignored)
    #expect(d.handle(.accepted(at: t(9))) == [.startRecording(chrome, at: t(9))])
}

@Test func promptWithdrawnWhenCallEndsUnanswered() {
    var d = CallDetector()
    hold(&d, [chrome], from: 0, to: 5)
    #expect(d.handle(.snapshot(active: [], at: t(6))) == [.withdrawPrompt])
    #expect(d.state == .idle)
}

@Test func recordingSurvivesReleaseShorterThanStopDelay() {
    var d = recordingDetector()
    #expect(hold(&d, [], from: 10, to: 69).isEmpty)
    #expect(d.state == .recording(chrome, releasedAt: t(10)))
    #expect(d.handle(.snapshot(active: [chrome], at: t(70))).isEmpty)
    #expect(d.state == .recording(chrome, releasedAt: nil))
}

@Test func recordingStopsAfterSixtySecondsReleased() {
    var d = recordingDetector()
    #expect(hold(&d, [], from: 10, to: 70) == [.stopRecording])
    #expect(d.state == .idle)
}

@Test func manualStopDuringCallDoesNotPromptAgain() {
    var d = recordingDetector()
    hold(&d, [chrome], from: 7, to: 10)
    #expect(d.handle(.manualStop) == [.stopRecording])
    #expect(d.state == .dismissed(chrome))
    #expect(hold(&d, [chrome], from: 11, to: 60).isEmpty)
}

@Test func manualStopAfterCallEndedReturnsToIdle() {
    var d = recordingDetector()
    hold(&d, [], from: 7, to: 10)
    #expect(d.handle(.manualStop) == [.stopRecording])
    #expect(d.state == .idle)
}

@Test func manualRecordingOnlyStopsManually() {
    var d = CallDetector()
    #expect(d.handle(.manualStart(at: t(0))) == [.startRecording(nil, at: t(0))])
    #expect(hold(&d, [], from: 1, to: 600).isEmpty)
    #expect(d.state == .recording(nil, releasedAt: nil))
    #expect(d.handle(.manualStop) == [.stopRecording])
    #expect(d.state == .idle)
}

@Test func secondAppTakingMicDuringRecordingIsIgnored() {
    var d = recordingDetector()
    #expect(hold(&d, [chrome, teams], from: 7, to: 60).isEmpty)
    #expect(d.state == .recording(chrome, releasedAt: nil))
}

@Test func twoAppsAtOncePromptOnlyOnce() {
    var d = CallDetector()
    #expect(hold(&d, [teams, chrome], from: 0, to: 30) == [.showPrompt(chrome)])
}

@Test func targetDoesNotSwitchWhileCandidate() {
    var d = CallDetector()
    hold(&d, [teams], from: 0, to: 3)
    #expect(hold(&d, [teams, chrome], from: 4, to: 5) == [.showPrompt(teams)])
}

@Test func dismissedAppDoesNotBlockDetectionOfAnotherApp() {
    // Chrome garde le micro après un « Ignorer » ; un appel Teams doit quand même être proposé.
    var d = CallDetector()
    hold(&d, [chrome], from: 0, to: 5)
    _ = d.handle(.ignored)
    #expect(hold(&d, [chrome, teams], from: 10, to: 15) == [.showPrompt(teams)])
    #expect(d.state == .prompting(teams))
}

@Test func dismissedAppIsNotPromptedAgainAfterAnotherCallEnds() {
    var d = CallDetector()
    hold(&d, [chrome], from: 0, to: 5)
    _ = d.handle(.ignored)
    hold(&d, [chrome, teams], from: 10, to: 15)
    #expect(d.handle(.snapshot(active: [chrome], at: t(16))) == [.withdrawPrompt])
    #expect(d.state == .dismissed(chrome))
    #expect(hold(&d, [chrome], from: 17, to: 60).isEmpty)
}

@Test func bothAppsDismissedStayQuiet() {
    var d = CallDetector()
    hold(&d, [chrome], from: 0, to: 5)
    _ = d.handle(.ignored)
    hold(&d, [chrome, teams], from: 10, to: 15)
    _ = d.handle(.ignored)
    #expect(hold(&d, [chrome, teams], from: 16, to: 120).isEmpty)
}

@Test func excludedAppNeverPrompts() {
    var d = CallDetector()
    d.excludedBundleIDs = [chrome.bundleID]
    #expect(hold(&d, [chrome], from: 0, to: 30).isEmpty)
    #expect(d.state == .idle)
}

@Test func acceptingWhenIdleDoesNothing() {
    var d = CallDetector()
    #expect(d.handle(.accepted(at: t(0))).isEmpty)
    #expect(d.state == .idle)
}

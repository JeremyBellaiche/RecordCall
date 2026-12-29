import Foundation
import Testing
@testable import RecordCallCore

// MARK: - Que faire d'une réunion trouvée au lancement

@Test func rawTracksAreAlwaysFinalizedWhateverTheStatus() {
    for status in [MeetingStatus.recording, .recorded, .failed] {
        #expect(RecoveryPlan.action(status: status, hasRawTracks: true, hasAudio: false) == .finalizeAudio)
    }
}

@Test func interruptedRecordingWithAudioIsTranscribed() {
    #expect(RecoveryPlan.action(status: .recording, hasRawTracks: false, hasAudio: true) == .transcribe)
    #expect(RecoveryPlan.action(status: .recorded, hasRawTracks: false, hasAudio: true) == .transcribe)
}

@Test func meetingWithNoAudioAtAllIsMarkedFailed() {
    #expect(RecoveryPlan.action(status: .recording, hasRawTracks: false, hasAudio: false) == .markFailed)
    #expect(RecoveryPlan.action(status: .recorded, hasRawTracks: false, hasAudio: false) == .markFailed)
}

@Test func finishedMeetingsAreLeftAlone() {
    #expect(RecoveryPlan.action(status: .transcribed, hasRawTracks: false, hasAudio: true) == .none)
    #expect(RecoveryPlan.action(status: .failed, hasRawTracks: false, hasAudio: true) == .none)
    #expect(RecoveryPlan.action(status: .failed, hasRawTracks: false, hasAudio: false) == .none)
}

// MARK: - Une seule instance

@Test func secondInstanceCannotTakeTheLock() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("recordcall-lock-\(UUID().uuidString)/instance.lock")
    var first = InstanceLock(url: url)
    #expect(first != nil)
    #expect(InstanceLock(url: url) == nil)
    first = nil
    #expect(InstanceLock(url: url) != nil)
}

// MARK: - Avertissements au démarrage de la capture

@Test func refusedMicrophoneIsReportedImmediately() {
    let warnings = CaptureWarnings.atStart(CaptureStartReport(micAccessGranted: false, micStarted: false, systemStarted: true))
    #expect(warnings.count == 1)
    #expect(warnings[0].contains("Microphone"))
}

@Test func failedSystemAudioIsReportedImmediately() {
    let warnings = CaptureWarnings.atStart(CaptureStartReport(micAccessGranted: true, micStarted: true, systemStarted: false))
    #expect(warnings.count == 1)
    #expect(warnings[0].contains("son de l'ordinateur"))
}

@Test func healthyStartHasNoWarning() {
    #expect(CaptureWarnings.atStart(CaptureStartReport(micAccessGranted: true, micStarted: true, systemStarted: true)).isEmpty)
}

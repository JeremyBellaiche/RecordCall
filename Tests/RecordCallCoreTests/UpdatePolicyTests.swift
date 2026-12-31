import Foundation
import Testing
@testable import RecordCallCore

@Test func installsSilentlyOnlyWhenFullyIdle() {
    #expect(UpdatePolicy.canInstallSilently(UpdateActivity()))
    #expect(!UpdatePolicy.canInstallSilently(UpdateActivity(recording: true)))
    #expect(!UpdatePolicy.canInstallSilently(UpdateActivity(callPending: true)))
    #expect(!UpdatePolicy.canInstallSilently(UpdateActivity(transcribing: true)))
    #expect(!UpdatePolicy.canInstallSilently(UpdateActivity(windowVisible: true)))
}

@Test func requestedUpdateWaitsOnlyForRecordingAndTranscription() {
    #expect(UpdatePolicy.mustPostponeRelaunch(UpdateActivity(recording: true)))
    #expect(UpdatePolicy.mustPostponeRelaunch(UpdateActivity(transcribing: true)))
    // L'utilisateur a demandé la mise à jour : sa fenêtre ouverte ne la retient pas.
    #expect(!UpdatePolicy.mustPostponeRelaunch(UpdateActivity(callPending: true, windowVisible: true)))
}

@Test func freshSilentRelaunchMarkIsHonoured() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    #expect(UpdatePolicy.isSilentRelaunch(markedAt: now.addingTimeInterval(-30), now: now))
}

@Test func staleSilentRelaunchMarkIsIgnored() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    #expect(!UpdatePolicy.isSilentRelaunch(markedAt: nil, now: now))
    #expect(!UpdatePolicy.isSilentRelaunch(markedAt: now.addingTimeInterval(-121), now: now))
    #expect(!UpdatePolicy.isSilentRelaunch(markedAt: now.addingTimeInterval(10), now: now)) // horloge reculée
}

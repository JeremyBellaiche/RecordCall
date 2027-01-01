import Foundation
import Testing
@testable import RecordCallCore

@Test func installsSilentlyOnlyWhenFullyIdle() {
    #expect(UpdatePolicy.canInstallSilently(UpdateActivity(), automatic: true))
    #expect(!UpdatePolicy.canInstallSilently(UpdateActivity(recording: true), automatic: true))
    #expect(!UpdatePolicy.canInstallSilently(UpdateActivity(callPending: true), automatic: true))
    #expect(!UpdatePolicy.canInstallSilently(UpdateActivity(transcribing: true), automatic: true))
    #expect(!UpdatePolicy.canInstallSilently(UpdateActivity(windowVisible: true), automatic: true))
}

@Test func requestedUpdateWaitsOnlyForRecordingAndTranscription() {
    #expect(UpdatePolicy.mustPostponeRelaunch(UpdateActivity(recording: true)))
    #expect(UpdatePolicy.mustPostponeRelaunch(UpdateActivity(transcribing: true)))
    // The user asked for the update: their open window does not hold it back.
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
    #expect(!UpdatePolicy.isSilentRelaunch(markedAt: now.addingTimeInterval(10), now: now)) // clock set back
}

@Test func silentInstallNeedsAutomaticUpdatesOn() {
    // Box unchecked after the download: no more surprise relaunch.
    #expect(!UpdatePolicy.canInstallSilently(UpdateActivity(), automatic: false))
}

@Test func modelDownloadHoldsSilentInstall() {
    #expect(!UpdatePolicy.canInstallSilently(UpdateActivity(downloadingModel: true), automatic: true))
    // Requested by the user, the update does not wait for a download.
    #expect(!UpdatePolicy.mustPostponeRelaunch(UpdateActivity(downloadingModel: true)))
}

@Test func readyUpdateTurnsTheButtonIntoInstall() {
    // A downloaded update freezes Sparkle's check: the button must offer to install it.
    #expect(UpdatePolicy.manualAction(updateReady: true, canCheck: false, busy: false) == .install)
    #expect(UpdatePolicy.manualAction(updateReady: false, canCheck: true, busy: false) == .check)
    #expect(UpdatePolicy.manualAction(updateReady: false, canCheck: false, busy: false) == .unavailable)
    #expect(UpdatePolicy.manualAction(updateReady: true, canCheck: false, busy: true) == .unavailable)
    #expect(UpdatePolicy.manualAction(updateReady: false, canCheck: true, busy: true) == .unavailable)
}

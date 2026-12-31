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

@Test func silentInstallNeedsAutomaticUpdatesOn() {
    // Case décochée après le téléchargement : plus de redémarrage surprise.
    #expect(!UpdatePolicy.canInstallSilently(UpdateActivity(), automatic: false))
}

@Test func modelDownloadHoldsSilentInstall() {
    #expect(!UpdatePolicy.canInstallSilently(UpdateActivity(downloadingModel: true), automatic: true))
    // Demandée par l'utilisateur, la mise à jour n'attend pas un téléchargement.
    #expect(!UpdatePolicy.mustPostponeRelaunch(UpdateActivity(downloadingModel: true)))
}

@Test func readyUpdateTurnsTheButtonIntoInstall() {
    // Une mise à jour téléchargée fige la vérification de Sparkle : le bouton doit proposer de l'installer.
    #expect(UpdatePolicy.manualAction(updateReady: true, canCheck: false, busy: false) == .install)
    #expect(UpdatePolicy.manualAction(updateReady: false, canCheck: true, busy: false) == .check)
    #expect(UpdatePolicy.manualAction(updateReady: false, canCheck: false, busy: false) == .unavailable)
    #expect(UpdatePolicy.manualAction(updateReady: true, canCheck: false, busy: true) == .unavailable)
    #expect(UpdatePolicy.manualAction(updateReady: false, canCheck: true, busy: true) == .unavailable)
}

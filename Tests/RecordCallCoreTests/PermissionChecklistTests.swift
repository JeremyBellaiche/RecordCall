import Testing
@testable import RecordCallCore

@Test func nothingPendingWhenEverythingIsGranted() {
    let states = Dictionary(uniqueKeysWithValues: PermissionKind.allCases.map { ($0, PermissionState.granted) })
    #expect(PermissionChecklist.pending(states).isEmpty)
}

@Test func pendingKeepsDisplayOrder() {
    let states: [PermissionKind: PermissionState] = [
        .notifications: .notAsked, .microphone: .denied, .systemAudio: .unknown, .meetingsFolder: .granted,
    ]
    #expect(PermissionChecklist.pending(states) == [.microphone, .systemAudio, .notifications])
}

@Test func refusedNotificationsAreAChoiceNotAnOmission() {
    // The floating window replaces the notification: a refusal blocks nothing.
    #expect(PermissionChecklist.needsAttention(.notifications, .denied) == false)
    #expect(PermissionChecklist.needsAttention(.notifications, .notAsked))
}

@Test func recordingPermissionsNeedAttentionUntilGranted() {
    for kind in [PermissionKind.microphone, .systemAudio, .meetingsFolder] {
        #expect(PermissionChecklist.needsAttention(kind, .denied))
        #expect(PermissionChecklist.needsAttention(kind, .notAsked))
        #expect(PermissionChecklist.needsAttention(kind, .unknown))
        #expect(PermissionChecklist.needsAttention(kind, .granted) == false)
    }
}

@Test func missingStateCountsAsUnknown() {
    #expect(PermissionChecklist.pending([:]) == [.microphone, .systemAudio, .meetingsFolder])
}

import Foundation
import Testing
@testable import RecordCallCore

private let paris = TimeZone(identifier: "Europe/Paris")!
private let teams = AudioProcess(bundleID: "com.microsoft.teams2", name: "Microsoft Teams")

/// December 29, 2026, 2:30 PM in Paris.
private func meetingDate(minute: Int = 30) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = paris
    return calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 14, minute: minute))!
}

private struct Sandbox {
    let root: URL
    let fallback: URL
    let settings: AppSettings
    let store: MeetingStore

    init(meetingsFolder: URL? = nil) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("recordcall-\(UUID().uuidString)")
        root = base.appendingPathComponent("Réunions")
        fallback = base.appendingPathComponent("Repli")
        let name = "recordcall-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        settings = AppSettings(defaults: defaults)
        settings.meetingsFolder = meetingsFolder ?? root
        store = MeetingStore(settings: settings, fallbackRoot: fallback, timeZone: paris)
    }
}

@Test func createMakesDatedFolderWithMeetingFile() throws {
    let box = Sandbox()
    let (meeting, folder) = try box.store.create(app: teams, at: meetingDate())
    #expect(folder.path == box.root.appendingPathComponent("2026-12-29 14h30 Teams").path)
    #expect(meeting.status == .recording)
    #expect(meeting.title == "Réunion Teams")
    #expect(meeting.appName == "Microsoft Teams")
    let reloaded = try #require(box.store.load(folder: folder))
    #expect(reloaded == meeting)
}

@Test func sameMinuteGetsNumberedFolder() throws {
    let box = Sandbox()
    _ = try box.store.create(app: teams, at: meetingDate())
    let (_, second) = try box.store.create(app: teams, at: meetingDate())
    let (_, third) = try box.store.create(app: teams, at: meetingDate())
    #expect(second.lastPathComponent == "2026-12-29 14h30 Teams (2)")
    #expect(third.lastPathComponent == "2026-12-29 14h30 Teams (3)")
}

@Test func manualRecordingIsNamedReunion() throws {
    let box = Sandbox()
    let (meeting, folder) = try box.store.create(app: nil, at: meetingDate())
    #expect(folder.lastPathComponent == "2026-12-29 14h30 Réunion")
    #expect(meeting.title == "Réunion")
    #expect(meeting.appName == nil)
}

@Test func appNameWithSlashStaysInsideMeetingsFolder() throws {
    let box = Sandbox()
    let odd = AudioProcess(bundleID: "com.example.odd", name: "A/B: Test")
    let (_, folder) = try box.store.create(app: odd, at: meetingDate())
    #expect(folder.deletingLastPathComponent().path == box.root.path)
    #expect(folder.lastPathComponent == "2026-12-29 14h30 A-B- Test")
}

@Test func savePersistsChanges() throws {
    let box = Sandbox()
    var (meeting, folder) = try box.store.create(app: teams, at: meetingDate())
    meeting.status = .transcribed
    meeting.durationSeconds = 2520
    meeting.segments = [Segment(start: 4, end: 8.2, speaker: .me, text: "Bonjour à tous…")]
    try box.store.save(meeting, in: folder)
    #expect(box.store.load(folder: folder) == meeting)
}

@Test func recentReturnsNewestFirstAndSkipsBrokenFolders() throws {
    let box = Sandbox()
    _ = try box.store.create(app: teams, at: meetingDate(minute: 10))
    _ = try box.store.create(app: teams, at: meetingDate(minute: 20))
    _ = try box.store.create(app: teams, at: meetingDate(minute: 30))
    try FileManager.default.createDirectory(at: box.root.appendingPathComponent("Dossier sans réunion"), withIntermediateDirectories: true)
    let broken = box.root.appendingPathComponent("2026-12-29 15h00 Cassée")
    try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
    try Data("pas du json".utf8).write(to: broken.appendingPathComponent("meeting.json"))

    let recent = box.store.recent(limit: 2)
    #expect(recent.map(\.folder.lastPathComponent) == ["2026-12-29 14h30 Teams", "2026-12-29 14h20 Teams"])
}

@Test func recentIsEmptyWhenFolderDoesNotExistYet() {
    #expect(Sandbox().store.recent(limit: 5).isEmpty)
}

@Test func pendingListsUnfinishedMeetingsOnly() throws {
    let box = Sandbox()
    let (_, recording) = try box.store.create(app: teams, at: meetingDate(minute: 10))
    var (recorded, recordedFolder) = try box.store.create(app: teams, at: meetingDate(minute: 20))
    recorded.status = .recorded
    try box.store.save(recorded, in: recordedFolder)
    var (done, doneFolder) = try box.store.create(app: teams, at: meetingDate(minute: 30))
    done.status = .transcribed
    try box.store.save(done, in: doneFolder)
    var (failed, failedFolder) = try box.store.create(app: teams, at: meetingDate(minute: 40))
    failed.status = .failed
    try box.store.save(failed, in: failedFolder)

    let pending = Set(box.store.pending().map(\.folder.lastPathComponent))
    #expect(pending == [recording.lastPathComponent, recordedFolder.lastPathComponent])
}

@Test func allMeetingsIncludesFailedOnes() throws {
    let box = Sandbox()
    var (failed, folder) = try box.store.create(app: teams, at: meetingDate(minute: 10))
    failed.status = .failed
    try box.store.save(failed, in: folder)
    _ = try box.store.create(app: teams, at: meetingDate(minute: 20))
    #expect(box.store.allMeetings().count == 2)
    #expect(box.store.pending().count == 1)
}

@Test func unusableMeetingsFolderFallsBack() throws {
    let box = Sandbox(meetingsFolder: URL(fileURLWithPath: "/dev/null/x"))
    #expect(box.store.usedFallbackFolder)
    let (_, folder) = try box.store.create(app: teams, at: meetingDate())
    #expect(folder.deletingLastPathComponent().path == box.fallback.path)
    #expect(box.store.pending().count == 1)
}

@Test func existingFolderThatCannotBeListedIsReportedUnreadable() throws {
    let box = Sandbox()
    _ = try box.store.create(app: teams, at: meetingDate())
    #expect(box.store.meetingsFolderUnreadable == false)
    let root = box.root
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
    #expect(box.store.meetingsFolderUnreadable)
}

/// What macOS does when it denies the Documents folder to a process: the meetings folder
/// cannot even be seen, so it looks missing.
@Test func folderInsideUnreadableParentIsReportedUnreadable() throws {
    let box = Sandbox()
    _ = try box.store.create(app: teams, at: meetingDate())
    let parent = box.root.deletingLastPathComponent()
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: parent.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path) }
    #expect(box.store.meetingsFolderUnreadable)
}

@Test func missingMeetingsFolderIsNotReportedUnreadable() {
    #expect(Sandbox().store.meetingsFolderUnreadable == false)
}

@Test func usableMeetingsFolderDoesNotFallBack() {
    #expect(Sandbox().store.usedFallbackFolder == false)
}

/// Something at the folder's place that cannot be listed, whatever the reason.
@Test func pathThatCannotBeListedIsReportedUnreadable() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("recordcall-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    let notAFolder = base.appendingPathComponent("Réunions")
    try Data("x".utf8).write(to: notAFolder)
    #expect(Sandbox(meetingsFolder: notAFolder).store.meetingsFolderUnreadable)
}

@Test func fallbackFolderHiddenByADeniedParentIsReported() throws {
    let box = Sandbox()
    #expect(box.store.fallbackFolderUnreadable == false)
    let parent = box.fallback.deletingLastPathComponent().appendingPathComponent("Documents")
    let fallback = parent.appendingPathComponent("Repli")
    try FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
    let store = MeetingStore(settings: box.settings, fallbackRoot: fallback, timeZone: paris)
    #expect(store.fallbackFolderUnreadable == false)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: parent.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path) }
    #expect(store.fallbackFolderUnreadable)
    #expect(store.meetingsFolderUnreadable == false)
    // When the fallback is the chosen folder, the chosen folder's own check says it.
    #expect(Sandbox(meetingsFolder: fallback).store.fallbackFolderUnreadable == false)
}

@Test func headersListEveryMeetingNewestFirst() throws {
    let box = Sandbox()
    var (first, folder) = try box.store.create(app: teams, at: meetingDate(minute: 10))
    first.status = .transcribed
    first.durationSeconds = 90
    first.language = "fr"
    first.segments = [Segment(start: 0, end: 1, speaker: .me, text: "Bonjour")]
    try box.store.save(first, in: folder)
    let (second, _) = try box.store.create(app: nil, at: meetingDate(minute: 20))
    let headers = box.store.headers()
    #expect(headers.map(\.id) == [second.id, first.id])
    #expect(headers[1].title == first.title)
    #expect(headers[1].appName == "Microsoft Teams")
    #expect(headers[1].durationSeconds == 90)
    #expect(headers[1].language == "fr")
    #expect(headers[1].status == .transcribed)
    #expect(headers[0].title == second.title)
    #expect(headers[1].startedAt == first.startedAt)
}

@Test func meetingIsFoundByItsId() throws {
    let box = Sandbox()
    var (wanted, folder) = try box.store.create(app: teams, at: meetingDate(minute: 10))
    wanted.segments = [Segment(start: 0, end: 1, speaker: .me, text: "Bonjour")]
    try box.store.save(wanted, in: folder)
    _ = try box.store.create(app: teams, at: meetingDate(minute: 20))
    #expect(box.store.meeting(id: wanted.id) == wanted)
    #expect(box.store.meeting(id: UUID()) == nil)
}

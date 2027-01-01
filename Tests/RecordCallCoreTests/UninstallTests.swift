import Foundation
import Testing
@testable import RecordCallCore

private let bundleID = "dev.recordcall.app"

/// A fake home: a Library, an app and a meetings folder.
private struct FakeMac {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("recordcall-uninstall-\(UUID().uuidString)")
    var library: URL { root.appendingPathComponent("Library") }
    var app: URL { root.appendingPathComponent("Applications/RecordCall.app") }
    var meetings: URL { root.appendingPathComponent("Documents/Réunions") }

    @discardableResult
    func folder(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func meeting(_ name: String) throws -> URL {
        let folder = try folder(meetings.appendingPathComponent(name))
        try Data("{}".utf8).write(to: folder.appendingPathComponent(MeetingStore.meetingFileName))
        return folder
    }

    /// The planned items, as paths relative to the fake home (the system lists the
    /// temporary folder's content under /private: we only keep what follows the home).
    func plan(app: URL? = nil, meetingsFolders: [URL] = []) -> [String] {
        let home = root.lastPathComponent + "/"
        return UninstallPlan(bundleID: bundleID, appBundle: app ?? self.app, library: library, meetingsFolders: meetingsFolders)
            .items.map { String($0.path[($0.path.range(of: home)?.upperBound ?? $0.path.startIndex)...]) }
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

@Test func uninstallTakesTheAppItsModelsAndItsCaches() throws {
    let mac = FakeMac()
    defer { mac.remove() }
    try mac.folder(mac.app)
    try mac.folder(mac.library.appendingPathComponent("Application Support/RecordCall/Models"))
    try mac.folder(mac.library.appendingPathComponent("Caches/\(bundleID)"))
    try mac.folder(mac.library.appendingPathComponent("Caches/com.example.other"))
    try mac.meeting("2026-12-29 14h30 Teams")

    #expect(mac.plan() == [
        "Library/Application Support/RecordCall",
        "Library/Caches/\(bundleID)",
        "Applications/RecordCall.app",
    ])
}

@Test func uninstallLeavesABareBinaryAlone() throws {
    let mac = FakeMac()
    defer { mac.remove() }
    let debug = try mac.folder(mac.root.appendingPathComponent(".build/debug"))
    #expect(mac.plan(app: debug).isEmpty)
}

@Test func uninstallTakesTheMeetingsFolderWhenItHoldsOnlyMeetings() throws {
    let mac = FakeMac()
    defer { mac.remove() }
    try mac.meeting("2026-12-29 14h30 Teams")
    try mac.meeting("2026-12-30 09h00 Zoom")
    try Data().write(to: mac.meetings.appendingPathComponent(".DS_Store"))

    // Listed twice (chosen folder = default folder): trashed once.
    #expect(mac.plan(meetingsFolders: [mac.meetings, mac.meetings]) == ["Documents/Réunions"])
}

@Test func uninstallTakesOnlyTheMeetingsOfASharedFolder() throws {
    let mac = FakeMac()
    defer { mac.remove() }
    try mac.meeting("2026-12-29 14h30 Teams")
    try mac.meeting("2026-12-30 09h00 Zoom")
    try mac.folder(mac.meetings.appendingPathComponent("Factures"))

    #expect(mac.plan(meetingsFolders: [mac.meetings]) == [
        "Documents/Réunions/2026-12-29 14h30 Teams",
        "Documents/Réunions/2026-12-30 09h00 Zoom",
    ])
}

@Test func uninstallIgnoresAFolderWithoutMeetings() throws {
    let mac = FakeMac()
    defer { mac.remove() }
    try mac.folder(mac.meetings.appendingPathComponent("Factures"))
    #expect(mac.plan(meetingsFolders: [mac.meetings, mac.root.appendingPathComponent("Absent")]).isEmpty)
}

@Test func cleanupScriptWaitsForTheAppThenForgetsIt() throws {
    let script = try #require(UninstallPlan.cleanupScript(bundleID: bundleID, pid: 4242))
    let lines = script.split(separator: "\n").map(String.init)
    #expect(lines.first == "while kill -0 4242 2>/dev/null; do sleep 0.2; done")
    #expect(lines.contains("/usr/bin/defaults delete \(bundleID) >/dev/null 2>&1"))
    #expect(lines.contains("/bin/rm -f \"$HOME/Library/Preferences/\(bundleID).plist\""))
    #expect(lines.contains("/usr/bin/tccutil reset All \(bundleID) >/dev/null 2>&1"))
}

@Test func cleanupScriptRefusesAnIdentifierTheShellWouldInterpret() {
    #expect(UninstallPlan.cleanupScript(bundleID: "dev.app; rm -rf ~", pid: 1) == nil)
    #expect(UninstallPlan.cleanupScript(bundleID: "", pid: 1) == nil)
}

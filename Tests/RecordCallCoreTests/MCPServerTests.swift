import Foundation
import Testing
@testable import RecordCallCore

private let paris = TimeZone(identifier: "Europe/Paris")!
private let teams = AudioProcess(bundleID: "com.microsoft.teams2", name: "Microsoft Teams")

/// December 2026 in Paris.
private func date(day: Int, hour: Int = 14, minute: Int = 30) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = paris
    return calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

private struct Bench {
    let root: URL
    let fallbackParent: URL
    let store: MeetingStore
    let server: MCPServer

    init() {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("recordcall-mcp-\(UUID().uuidString)")
        root = base.appendingPathComponent("Réunions")
        let name = "recordcall-mcp-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let settings = AppSettings(defaults: defaults)
        settings.meetingsFolder = root
        fallbackParent = base.appendingPathComponent("Documents")
        store = MeetingStore(settings: settings, fallbackRoot: fallbackParent.appendingPathComponent("Repli"), timeZone: paris)
        server = MCPServer(store: store, version: "1.2.3", timeZone: paris)
    }

    @discardableResult
    func add(day: Int, app: AudioProcess? = teams, status: MeetingStatus = .transcribed, _ texts: [String] = ["Bonjour."]) throws -> Meeting {
        var (meeting, folder) = try store.create(app: app, at: date(day: day))
        meeting.status = status
        meeting.durationSeconds = 600
        meeting.language = "fr"
        meeting.segments = texts.enumerated().map { index, text in
            Segment(start: Double(index * 5), end: Double(index * 5 + 4), speaker: index % 2 == 0 ? .me : .others, text: text)
        }
        try store.save(meeting, in: folder)
        return meeting
    }

    /// Sends one request and decodes the answer.
    func send(_ method: String, id: Any = 1, params: [String: Any]? = nil) throws -> [String: Any] {
        var message: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
        if let params { message["params"] = params }
        let line = String(decoding: try JSONSerialization.data(withJSONObject: message), as: UTF8.self)
        return try decode(try #require(server.handle(line: line)))
    }

    func decode(_ line: String) throws -> [String: Any] {
        #expect(!line.contains("\n"))
        return try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
    }

    /// Calls a tool: its text, and whether it is an error.
    func call(_ tool: String, _ arguments: [String: Any] = [:]) throws -> (text: String, isError: Bool) {
        let answer = try send("tools/call", params: ["name": tool, "arguments": arguments])
        let result = try #require(answer["result"] as? [String: Any])
        let content = try #require(result["content"] as? [[String: Any]])
        #expect(content.count == 1)
        #expect(content[0]["type"] as? String == "text")
        return (try #require(content[0]["text"] as? String), result["isError"] as? Bool ?? false)
    }

    func meetings(_ tool: String, _ arguments: [String: Any] = [:]) throws -> [[String: Any]] {
        let (text, isError) = try call(tool, arguments)
        #expect(!isError)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        return try #require(object["meetings"] as? [[String: Any]])
    }
}

private func errorCode(_ answer: [String: Any]) -> Int? {
    (answer["error"] as? [String: Any])?["code"] as? Int
}

@Test func initializeAnnouncesToolsAndServerName() throws {
    let bench = Bench()
    let answer = try bench.send("initialize", id: "abc", params: [
        "protocolVersion": "2025-06-18", "capabilities": [String: Any](), "clientInfo": ["name": "test", "version": "0"],
    ])
    #expect(answer["id"] as? String == "abc")
    #expect(answer["jsonrpc"] as? String == "2.0")
    let result = try #require(answer["result"] as? [String: Any])
    #expect(result["protocolVersion"] as? String == "2025-06-18")
    #expect((result["capabilities"] as? [String: Any])?["tools"] != nil)
    let info = try #require(result["serverInfo"] as? [String: Any])
    #expect(info["name"] as? String == "recordcall")
    #expect(info["version"] as? String == "1.2.3")
}

@Test func initializeAnswersAKnownVersionToAnUnknownOne() throws {
    let answer = try Bench().send("initialize", id: 7, params: ["protocolVersion": "1999-01-01"])
    #expect(answer["id"] as? Int == 7)
    #expect((answer["result"] as? [String: Any])?["protocolVersion"] as? String == MCPServer.supportedVersions[0])
}

@Test func notificationGetsNoAnswer() {
    let server = Bench().server
    #expect(server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
    #expect(server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":3}}"#) == nil)
}

@Test func pingAnswersEmptyResult() throws {
    let answer = try Bench().send("ping", id: "123")
    #expect(answer["id"] as? String == "123")
    #expect((answer["result"] as? [String: Any])?.isEmpty == true)
}

@Test func toolsListNamesTheThreeReadOnlyTools() throws {
    let answer = try Bench().send("tools/list")
    let tools = try #require((answer["result"] as? [String: Any])?["tools"] as? [[String: Any]])
    #expect(tools.map { $0["name"] as? String } == ["list_meetings", "search_meetings", "get_meeting"])
    for tool in tools {
        #expect((tool["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == true)
        #expect((tool["inputSchema"] as? [String: Any])?["type"] as? String == "object")
        #expect((tool["description"] as? String)?.isEmpty == false)
    }
}

@Test func unknownMethodIsMethodNotFound() throws {
    #expect(errorCode(try Bench().send("resources/list")) == -32601)
}

@Test func unknownToolIsAProtocolError() throws {
    #expect(errorCode(try Bench().send("tools/call", params: ["name": "delete_meeting", "arguments": [String: Any]()])) == -32602)
}

@Test func garbageLineGivesParseError() throws {
    let bench = Bench()
    for garbage in ["pas du json", "[1, 2]", "\"texte\"", "{\"jsonrpc\":\"2.0\",\"id\":1}"] {
        let answer = try bench.decode(try #require(bench.server.handle(line: garbage)))
        #expect([-32700, -32600].contains(errorCode(answer) ?? 0), "\(garbage)")
    }
    let parse = try bench.decode(try #require(bench.server.handle(line: "pas du json")))
    #expect(errorCode(parse) == -32700)
    #expect(parse["id"] is NSNull)
    #expect((try bench.send("ping")["result"] as? [String: Any]) != nil)
}

@Test func listIsNewestFirstWithIsoDates() throws {
    let bench = Bench()
    let old = try bench.add(day: 28)
    let recent = try bench.add(day: 29)
    let list = try bench.meetings("list_meetings")
    #expect(list.map { $0["id"] as? String } == [recent.id.uuidString.lowercased(), old.id.uuidString.lowercased()])
    #expect(list[0]["started_at"] as? String == "2026-12-29T14:30:00+01:00")
    #expect(list[0]["title"] as? String == "Réunion Teams")
    #expect(list[0]["app"] as? String == "Microsoft Teams")
    #expect(list[0]["duration_seconds"] as? Int == 600)
    #expect(list[0]["language"] as? String == "fr")
    #expect(list[0]["status"] as? String == "transcribed")
}

@Test func listHonoursLimitAndDateRange() throws {
    let bench = Bench()
    for day in 26...29 { try bench.add(day: day) }
    #expect(try bench.meetings("list_meetings", ["limit": 1]).count == 1)
    #expect(try bench.meetings("list_meetings", ["limit": 0]).count == 1)
    #expect(try bench.meetings("list_meetings", ["limit": 500]).count == 4)
    let range = try bench.meetings("list_meetings", ["from": "2026-12-27", "to": "2026-12-28"])
    #expect(range.map { $0["started_at"] as? String } == ["2026-12-28T14:30:00+01:00", "2026-12-27T14:30:00+01:00"])
    let precise = try bench.meetings("list_meetings", ["from": "2026-12-28T14:30:00+01:00"])
    #expect(precise.count == 2)
    #expect(try bench.meetings("list_meetings", ["to": "2026-12-26T13:00:00Z"]).isEmpty)
}

@Test func listDefaultsToTwentyMeetings() throws {
    let bench = Bench()
    for minute in 0..<22 {
        _ = try bench.store.create(app: teams, at: date(day: 20, hour: 9, minute: minute))
    }
    #expect(try bench.meetings("list_meetings").count == 20)
}

@Test func searchReturnsExcerptsWithTimestamps() throws {
    let bench = Bench()
    let found = try bench.add(day: 29, ["Bonjour à tous.", "Le budget est validé, Martin."])
    try bench.add(day: 28, ["Rien à voir."])
    let hits = try bench.meetings("search_meetings", ["query": "BUDGET martin"])
    #expect(hits.map { $0["id"] as? String } == [found.id.uuidString.lowercased()])
    #expect(hits[0]["started_at"] as? String == "2026-12-29T14:30:00+01:00")
    let excerpts = try #require(hits[0]["excerpts"] as? [[String: Any]])
    #expect(excerpts.count == 1)
    #expect(excerpts[0]["at"] as? String == "00:00:05")
    #expect(excerpts[0]["speaker"] as? String == "Autres")
    #expect(excerpts[0]["text"] as? String == "Le budget est validé, Martin.")
}

@Test func getMeetingReturnsMarkdownTranscript() throws {
    let bench = Bench()
    let meeting = try bench.add(day: 29, ["Bonjour à tous.", "On commence ?"])
    let (text, isError) = try bench.call("get_meeting", ["id": meeting.id.uuidString])
    #expect(!isError)
    #expect(text.contains(MarkdownRenderer.render(meeting, timeZone: paris)))
    #expect(text.contains(meeting.id.uuidString.lowercased()))
    #expect(text.contains("On commence ?"))
}

@Test func getMeetingNotTranscribedSaysSo() throws {
    let bench = Bench()
    let meeting = try bench.add(day: 29, status: .recorded, [])
    let (text, isError) = try bench.call("get_meeting", ["id": meeting.id.uuidString])
    #expect(!isError)
    #expect(text.contains("not transcribed"))
}

@Test func badArgumentsGiveToolError() throws {
    let bench = Bench()
    try bench.add(day: 29)
    let bad: [(String, [String: Any])] = [
        ("get_meeting", [:]),
        ("get_meeting", ["id": "abc"]),
        ("get_meeting", ["id": 12]),
        ("get_meeting", ["id": UUID().uuidString]),
        ("search_meetings", [:]),
        ("search_meetings", ["query": "  "]),
        ("search_meetings", ["query": "budget", "limit": "dix"]),
        ("list_meetings", ["limit": "dix"]),
        ("list_meetings", ["limit": 2.5]),
        ("list_meetings", ["from": "hier"]),
        ("list_meetings", ["to": 2026]),
    ]
    for (tool, arguments) in bad {
        let (text, isError) = try bench.call(tool, arguments)
        #expect(isError, "\(tool) \(arguments)")
        #expect(!text.isEmpty)
    }
    // Missing or malformed "arguments" is not a crash either.
    let answer = try bench.send("tools/call", params: ["name": "list_meetings"])
    #expect(answer["result"] != nil)
    #expect(try bench.send("tools/call", params: ["name": "list_meetings", "arguments": "non"])["error"] != nil)
}

@Test func unreadableFolderIsReportedNotEmpty() throws {
    let bench = Bench()
    let meeting = try bench.add(day: 29)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: bench.root.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bench.root.path) }
    for (tool, arguments) in [("list_meetings", [:]), ("search_meetings", ["query": "bonjour"]), ("get_meeting", ["id": meeting.id.uuidString])] as [(String, [String: Any])] {
        let (text, isError) = try bench.call(tool, arguments)
        #expect(isError, "\(tool)")
        #expect(text == "The meetings folder cannot be read. Allow this assistant to access it in System Settings > Privacy & Security > Files and Folders, then try again.")
    }
}

@Test func meetingRecordedAfterStartIsVisible() throws {
    let bench = Bench()
    #expect(try bench.meetings("list_meetings").isEmpty)
    try bench.add(day: 29)
    #expect(try bench.meetings("list_meetings").count == 1)
}

@Test func dateTimeWithoutOffsetIsReadInTheLocalZone() throws {
    let bench = Bench()
    for day in 27...29 { try bench.add(day: day) }
    #expect(try bench.meetings("list_meetings", ["from": "2026-12-28T14:30:00"]).count == 2)
    #expect(try bench.meetings("list_meetings", ["from": "2026-12-28T14:31"]).count == 1)
    #expect(try bench.meetings("list_meetings", ["to": "2026-12-28T14:30:00"]).count == 2)
}

@Test func negativeLimitIsClampedToOne() throws {
    let bench = Bench()
    for day in 27...29 { try bench.add(day: day) }
    #expect(try bench.meetings("list_meetings", ["limit": -5]).count == 1)
    #expect(try bench.meetings("search_meetings", ["query": "bonjour", "limit": -5]).count == 1)
}

/// The chosen folder is readable but the default one in Documents is hidden by macOS:
/// the answer says that meetings saved there are missing, instead of staying silent.
@Test func hiddenDefaultFolderIsMentioned() throws {
    let bench = Bench()
    try bench.add(day: 29)
    func warning(_ tool: String, _ arguments: [String: Any] = [:]) throws -> String? {
        let (text, isError) = try bench.call(tool, arguments)
        #expect(!isError)
        return (try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])?["warning"] as? String
    }
    #expect(try warning("list_meetings") == nil)
    try FileManager.default.createDirectory(at: bench.fallbackParent, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: bench.fallbackParent.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bench.fallbackParent.path) }
    #expect(try warning("list_meetings")?.contains("Files and Folders") == true)
    #expect(try warning("search_meetings", ["query": "bonjour"])?.contains("Files and Folders") == true)
    #expect(try bench.meetings("list_meetings").count == 1)
    let (text, isError) = try bench.call("get_meeting", ["id": UUID().uuidString])
    #expect(isError)
    #expect(text.contains("Files and Folders"))
}

// MARK: - Protocol revision 2026-07-28 (no handshake: every request carries its version)

private var modernMeta: [String: Any] {
    [
        "io.modelcontextprotocol/protocolVersion": "2026-07-28",
        "io.modelcontextprotocol/clientInfo": ["name": "test", "version": "0"],
        "io.modelcontextprotocol/clientCapabilities": [String: Any](),
    ]
}

@Test func discoverDescribesTheServer() throws {
    let answer = try Bench().send("server/discover", id: "discover-1", params: ["_meta": modernMeta])
    let result = try #require(answer["result"] as? [String: Any])
    #expect(result["resultType"] as? String == "complete")
    #expect((result["supportedVersions"] as? [String])?.first == "2026-07-28")
    #expect((result["supportedVersions"] as? [String])?.contains("2025-06-18") == true)
    #expect((result["capabilities"] as? [String: Any])?["tools"] != nil)
    #expect((result["ttlMs"] as? Int ?? -1) >= 0)
    #expect(["public", "private"].contains(result["cacheScope"] as? String ?? ""))
    let info = try #require((result["_meta"] as? [String: Any])?["io.modelcontextprotocol/serverInfo"] as? [String: Any])
    #expect(info["name"] as? String == "recordcall")
    #expect(info["version"] as? String == "1.2.3")
}

@Test func modernResultsCarryResultTypeAndCachingHints() throws {
    let bench = Bench()
    try bench.add(day: 29)
    let list = try #require(try bench.send("tools/list", params: ["_meta": modernMeta])["result"] as? [String: Any])
    #expect(list["resultType"] as? String == "complete")
    #expect((list["tools"] as? [[String: Any]])?.count == 3)
    #expect((list["ttlMs"] as? Int ?? -1) >= 0)
    #expect(list["cacheScope"] != nil)
    let call = try #require(try bench.send("tools/call", params: ["name": "list_meetings", "arguments": [String: Any](), "_meta": modernMeta])["result"] as? [String: Any])
    #expect(call["resultType"] as? String == "complete")
    #expect(call["isError"] as? Bool == false)
    // What was said in a meeting is the user's own and changes: never cached as public.
    #expect(call["ttlMs"] as? Int == 0)
    #expect(call["cacheScope"] as? String == "private")
    #expect(((call["_meta"] as? [String: Any])?["io.modelcontextprotocol/serverInfo"] as? [String: Any])?["name"] as? String == "recordcall")
}

@Test func unsupportedModernVersionListsTheSupportedOnes() throws {
    var meta = modernMeta
    meta["io.modelcontextprotocol/protocolVersion"] = "1900-01-01"
    for method in ["server/discover", "tools/list"] {
        let error = try #require(try Bench().send(method, params: ["_meta": meta])["error"] as? [String: Any])
        #expect(error["code"] as? Int == -32022)
        let data = try #require(error["data"] as? [String: Any])
        #expect(data["requested"] as? String == "1900-01-01")
        #expect((data["supported"] as? [String])?.contains("2026-07-28") == true)
    }
}

@Test func modernRequestWithoutCapabilitiesIsMalformed() throws {
    var meta = modernMeta
    meta["io.modelcontextprotocol/clientCapabilities"] = nil
    #expect(errorCode(try Bench().send("tools/list", params: ["_meta": meta])) == -32602)
    #expect(errorCode(try Bench().send("server/discover")) == -32602)
}

@Test func handshakeEraAnswersKeepTheirShape() throws {
    let bench = Bench()
    let list = try #require(try bench.send("tools/list")["result"] as? [String: Any])
    #expect(list["resultType"] == nil)
    #expect(list["ttlMs"] == nil)
    // A client that negotiated an older revision may still send _meta without a version.
    let call = try #require(try bench.send("tools/call", params: ["name": "list_meetings", "_meta": ["progressToken": 1]])["result"] as? [String: Any])
    #expect(call["resultType"] == nil)
    #expect(call["isError"] as? Bool == false)
}

/// ping was removed from the 2026-07-28 revision.
@Test func pingIsNotPartOfTheModernRevision() throws {
    #expect(errorCode(try Bench().send("ping", params: ["_meta": modernMeta])) == -32601)
}

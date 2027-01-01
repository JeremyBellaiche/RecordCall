import Foundation

/// The MCP server assistants talk to: one JSON-RPC message in, one out. Read-only: it lists
/// the meetings, searches them and returns a transcript; it never writes and never serves audio.
/// The meetings folder is read again on every call, so a meeting transcribed during a
/// conversation shows up at once.
public struct MCPServer: Sendable {
    /// Protocol revisions with the `initialize` handshake, newest first.
    public static let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    /// The revision without a handshake: every request carries its version in `_meta`.
    public static let modernVersion = "2026-07-28"

    private static let versionKey = "io.modelcontextprotocol/protocolVersion"
    private static let capabilitiesKey = "io.modelcontextprotocol/clientCapabilities"
    private static let serverInfoKey = "io.modelcontextprotocol/serverInfo"
    private static let instructions = "Read-only access to the meetings recorded and transcribed by RecordCall on this Mac. Use list_meetings or search_meetings to find a meeting, then get_meeting to read its transcript."
    static let hiddenDefaultFolderMessage = "Meetings saved in the default folder in Documents are not included: this assistant cannot read it. Allow it in System Settings > Privacy & Security > Files and Folders."

    static let unreadableFolderMessage = "The meetings folder cannot be read. Allow this assistant to access it in System Settings > Privacy & Security > Files and Folders, then try again."

    private let store: MeetingStore
    private let version: String
    private let timeZone: TimeZone

    public init(store: MeetingStore, version: String, timeZone: TimeZone = .current) {
        self.store = store
        self.version = version
        self.timeZone = timeZone
    }

    /// One JSON-RPC message in; the response to write, or nil for a notification.
    public func handle(line: String) -> String? {
        guard let parsed = try? JSONSerialization.jsonObject(with: Data(line.utf8)) else {
            return encode(failure(id: NSNull(), code: -32700, message: "Parse error"))
        }
        guard let message = parsed as? [String: Any], let method = message["method"] as? String else {
            let id = (parsed as? [String: Any])?["id"] ?? NSNull()
            return encode(failure(id: id, code: -32600, message: "Invalid request"))
        }
        // No id: a notification, which is never answered.
        guard let id = message["id"], !(id is NSNull) else { return nil }
        let params = message["params"] as? [String: Any] ?? [:]
        let meta = params["_meta"] as? [String: Any] ?? [:]
        if meta[Self.versionKey] != nil || method == "server/discover" {
            return encode(modern(method, id: id, params: params, meta: meta))
        }
        switch method {
        case "initialize":
            return encode(success(id: id, initialize(params)))
        case "ping":
            return encode(success(id: id, [:]))
        case "tools/list":
            return encode(success(id: id, ["tools": Self.tools]))
        case "tools/call":
            switch toolCall(params) {
            case .success(let result): return encode(success(id: id, result))
            case .failure(let refusal): return encode(failure(id: id, code: -32602, message: refusal.message))
            }
        default:
            return encode(failure(id: id, code: -32601, message: "Method not found: \(method)"))
        }
    }

    /// A request of the revision without a handshake: it says which version it speaks, and
    /// every result carries its type, the server's identity and caching hints.
    private func modern(_ method: String, id: Any, params: [String: Any], meta: [String: Any]) -> [String: Any] {
        guard let version = meta[Self.versionKey] as? String else {
            return failure(id: id, code: -32602, message: "Missing \(Self.versionKey) in _meta")
        }
        guard version == Self.modernVersion else {
            let data: [String: Any] = ["supported": [Self.modernVersion] + Self.supportedVersions, "requested": version]
            return failure(id: id, code: -32022, message: "Unsupported protocol version", data: data)
        }
        guard meta[Self.capabilitiesKey] is [String: Any] else {
            return failure(id: id, code: -32602, message: "Missing \(Self.capabilitiesKey) in _meta")
        }
        var result: [String: Any]
        switch method {
        case "server/discover":
            result = [
                "supportedVersions": [Self.modernVersion] + Self.supportedVersions,
                "capabilities": ["tools": [String: Any]()],
                "instructions": Self.instructions,
                "ttlMs": 3_600_000,
                "cacheScope": "public",
            ]
        case "tools/list":
            result = ["tools": Self.tools, "ttlMs": 3_600_000, "cacheScope": "public"]
        case "tools/call":
            switch toolCall(params) {
            case .success(let answer): result = answer
            case .failure(let refusal): return failure(id: id, code: -32602, message: refusal.message)
            }
            // Meetings are the user's own and change: never to be cached or shared.
            result["ttlMs"] = 0
            result["cacheScope"] = "private"
        default:
            return failure(id: id, code: -32601, message: "Method not found: \(method)")
        }
        result["resultType"] = "complete"
        result["_meta"] = [Self.serverInfoKey: serverInfo]
        return success(id: id, result)
    }

    /// A tool call's result, or the reason the request itself is malformed.
    private func toolCall(_ params: [String: Any]) -> Result<[String: Any], ToolError> {
        guard let name = params["name"] as? String, Self.tools.contains(where: { $0["name"] as? String == name }) else {
            return .failure(ToolError(message: "Unknown tool: \(params["name"] as? String ?? "")"))
        }
        guard let arguments = (params["arguments"] ?? [String: Any]()) as? [String: Any] else {
            return .failure(ToolError(message: "Invalid arguments: an object is expected"))
        }
        return .success(call(name, arguments))
    }

    private var serverInfo: [String: Any] {
        ["name": "recordcall", "title": "RecordCall", "version": version]
    }

    // MARK: - Protocol

    private func initialize(_ params: [String: Any]) -> [String: Any] {
        let requested = params["protocolVersion"] as? String ?? ""
        return [
            "protocolVersion": Self.supportedVersions.contains(requested) ? requested : Self.supportedVersions[0],
            "capabilities": ["tools": [String: Any]()],
            "serverInfo": serverInfo,
            "instructions": Self.instructions,
        ]
    }

    private func success(id: Any, _ result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private func failure(id: Any, code: Int, message: String, data: [String: Any]? = nil) -> [String: Any] {
        var error: [String: Any] = ["code": code, "message": message]
        if let data { error["data"] = data }
        return ["jsonrpc": "2.0", "id": id, "error": error]
    }

    /// A single line: JSONSerialization never emits a raw newline without `.prettyPrinted`.
    private func encode(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Tools

    private struct ToolError: Error {
        let message: String
    }

    private static var tools: [[String: Any]] { [
        tool(
            "list_meetings",
            title: "List meetings",
            description: "Lists the meetings recorded by RecordCall, newest first, with their id, title, app, start time, duration, language and status. Use the id with get_meeting to read a transcript.",
            properties: [
                "limit": ["type": "integer", "minimum": 1, "maximum": 100, "description": "How many meetings to return (default 20)."],
                "from": ["type": "string", "description": "Only meetings that started on or after this ISO 8601 date or date-time, e.g. 2026-12-29."],
                "to": ["type": "string", "description": "Only meetings that started on or before this ISO 8601 date or date-time. A date alone includes that whole day."],
            ],
            required: []
        ),
        tool(
            "search_meetings",
            title: "Search meetings",
            description: "Finds the meetings whose title, app or transcript contains every word of the query (any order, case and accents ignored), newest first, with the matching transcript lines. Use a few keywords rather than a sentence.",
            properties: [
                "query": ["type": "string", "description": "Keywords separated by spaces; all of them must appear in the meeting."],
                "limit": ["type": "integer", "minimum": 1, "maximum": 50, "description": "How many meetings to return (default 10)."],
            ],
            required: ["query"]
        ),
        tool(
            "get_meeting",
            title: "Read a meeting",
            description: "Returns one meeting: its details, then its full timestamped transcript in Markdown.",
            properties: [
                "id": ["type": "string", "description": "The meeting id, as returned by list_meetings or search_meetings."],
            ],
            required: ["id"]
        ),
    ] }

    private static func tool(_ name: String, title: String, description: String, properties: [String: Any], required: [String]) -> [String: Any] {
        [
            "name": name,
            "title": title,
            "description": description,
            "inputSchema": ["type": "object", "properties": properties, "required": required],
            "annotations": ["readOnlyHint": true, "openWorldHint": false],
        ]
    }

    private func call(_ name: String, _ arguments: [String: Any]) -> [String: Any] {
        do {
            if store.meetingsFolderUnreadable { throw ToolError(message: Self.unreadableFolderMessage) }
            let text: String
            switch name {
            case "list_meetings": text = try listMeetings(arguments)
            case "search_meetings": text = try searchMeetings(arguments)
            default: text = try getMeeting(arguments)
            }
            return ["content": [["type": "text", "text": text]], "isError": false]
        } catch {
            let message = (error as? ToolError)?.message ?? error.localizedDescription
            return ["content": [["type": "text", "text": message]], "isError": true]
        }
    }

    private func listMeetings(_ arguments: [String: Any]) throws -> String {
        let limit = try self.limit(arguments, default: 20, max: 100)
        let from = try bound(arguments, "from", endOfDay: false)
        let to = try bound(arguments, "to", endOfDay: true)
        let meetings = store.headers().filter { meeting in
            if let from, meeting.startedAt < from.date { return false }
            if let to, to.exclusive ? meeting.startedAt >= to.date : meeting.startedAt > to.date { return false }
            return true
        }
        return json(listing(meetings.prefix(limit).map(summary)))
    }

    private func searchMeetings(_ arguments: [String: Any]) throws -> String {
        guard let query = arguments["query"] as? String, !MeetingSearch.terms(query).isEmpty else {
            throw ToolError(message: "\"query\" is required: one or more keywords.")
        }
        let limit = try self.limit(arguments, default: 10, max: 50)
        let hits = MeetingSearch.search(store.allMeetings().map(\.0), query: query, limit: limit)
        return json(listing(hits.map { hit in
            var entry = summary(MeetingHeader(hit.meeting))
            entry["excerpts"] = hit.excerpts.map {
                ["at": MarkdownRenderer.timestamp($0.start), "speaker": $0.speakerName, "text": $0.text]
            }
            return entry
        }))
    }

    private func getMeeting(_ arguments: [String: Any]) throws -> String {
        guard let text = arguments["id"] as? String, let id = UUID(uuidString: text) else {
            throw ToolError(message: "\"id\" is required: a meeting id as returned by list_meetings or search_meetings.")
        }
        guard let meeting = store.meeting(id: id) else {
            let hidden = store.fallbackFolderUnreadable ? " " + Self.hiddenDefaultFolderMessage : ""
            throw ToolError(message: "No meeting has the id \(text). Use list_meetings to get the ids." + hidden)
        }
        let details = summary(MeetingHeader(meeting))
        let header = ["id", "app", "started_at", "duration_seconds", "language", "status"]
            .compactMap { key in details[key].map { "\(key): \($0)" } }
            .joined(separator: "\n")
        guard meeting.status == .transcribed else {
            return header + "\n\nThis meeting is not transcribed (status: \(meeting.status.rawValue)), so there is no transcript to read yet."
        }
        return header + "\n\n" + MarkdownRenderer.render(meeting, timeZone: timeZone)
    }

    // MARK: - Values

    /// The meetings, with a warning when some may be missing for lack of access.
    private func listing(_ meetings: [[String: Any]]) -> [String: Any] {
        var result: [String: Any] = ["meetings": meetings]
        if store.fallbackFolderUnreadable { result["warning"] = Self.hiddenDefaultFolderMessage }
        return result
    }

    private func summary(_ meeting: MeetingHeader) -> [String: Any] {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = timeZone
        var entry: [String: Any] = [
            "id": meeting.id.uuidString.lowercased(),
            "title": meeting.title,
            "started_at": formatter.string(from: meeting.startedAt),
            "duration_seconds": meeting.durationSeconds,
            "status": meeting.status.rawValue,
        ]
        if let app = meeting.appName { entry["app"] = app }
        if let language = meeting.language { entry["language"] = language }
        return entry
    }

    private func json(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// An integer argument, clamped to 1...max; anything else than a whole number is refused.
    private func limit(_ arguments: [String: Any], default fallback: Int, max: Int) throws -> Int {
        guard let value = arguments["limit"], !(value is NSNull) else { return fallback }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let whole = Int(exactly: number.doubleValue) else {
            throw ToolError(message: "\"limit\" must be a whole number between 1 and \(max).")
        }
        return min(Swift.max(whole, 1), max)
    }

    /// A date bound. A date alone ("2026-12-29") means the start of that day for `from`, and
    /// the whole day for `to` (then exclusive of the next midnight). A date-time without an
    /// offset is read in the local time zone.
    private func bound(_ arguments: [String: Any], _ key: String, endOfDay: Bool) throws -> (date: Date, exclusive: Bool)? {
        guard let value = arguments[key], !(value is NSNull) else { return nil }
        let refusal = ToolError(message: "\"\(key)\" must be an ISO 8601 date or date-time, such as 2026-12-29 or 2026-12-29T14:30:00+01:00.")
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespaces) else { throw refusal }
        let precise = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds]] {
            precise.formatOptions = options
            if let date = precise.date(from: text) { return (date, false) }
        }
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.timeZone = timeZone
        local.isLenient = false
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm"] where text.count == format.count - 2 {
            local.dateFormat = format
            if let date = local.date(from: text) { return (date, false) }
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = text.split(separator: "-").map { Int($0) }
        guard text.count == 10, parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2],
              let start = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.dateComponents([.year, .month, .day], from: start) == DateComponents(year: year, month: month, day: day) else {
            throw refusal
        }
        guard endOfDay else { return (start, false) }
        guard let next = calendar.date(byAdding: .day, value: 1, to: start) else { throw refusal }
        return (next, true)
    }
}

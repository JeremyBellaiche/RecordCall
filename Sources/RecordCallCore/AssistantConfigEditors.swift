import Foundation

/// Editing an assistant's configuration file: text in, text out, nothing else touched.
/// Our entry is always named `recordcall`.

public enum ConfigEditError: Error, Equatable {
    /// The file is not what the assistant writes: we do not touch it.
    case invalidFormat
}

private let serverName = "recordcall"
/// A JSON file that lists MCP servers under one key of its root object, the way Claude does.
/// Only our entry's characters are inserted, replaced or removed: the rest of the file keeps
/// its order, its indentation and the way its numbers are written.
public struct MCPJSONEditor: Sendable {
    /// The root key that holds the servers: "mcpServers", or "servers" for VS Code.
    public let serversKey: String
    /// Whether an entry names its transport ("type": "stdio"), as Claude Code and VS Code do.
    public let declaresType: Bool

    public init(serversKey: String = "mcpServers", declaresType: Bool = false) {
        self.serversKey = serversKey
        self.declaresType = declaresType
    }

    public func adding(command: String, to text: String?) throws -> String {
        var (root, servers) = try parse(text)
        var entry: [String: Any] = ["command": command, "args": [String]()]
        if declaresType { entry["type"] = "stdio" }
        servers[serverName] = entry
        root[serversKey] = servers
        if let text, let edited = document(text)?.adding(command: command), same(edited, root) { return edited }
        return try Self.serialize(root)
    }

    public func removing(from text: String) throws -> String {
        var (root, servers) = try parse(text)
        guard servers[serverName] != nil else { return text }
        servers[serverName] = nil
        root[serversKey] = servers.isEmpty ? nil : servers
        if let edited = document(text)?.removing(), same(edited, root) { return edited }
        return try Self.serialize(root)
    }

    /// The command currently registered for RecordCall, if any.
    public func command(in text: String?) -> String? {
        guard let servers = try? parse(text).servers else { return nil }
        return (servers[serverName] as? [String: Any])?["command"] as? String
    }

    private func document(_ text: String) -> JSONText? {
        JSONText(text, serversKey: serversKey, declaresType: declaresType)
    }

    private func parse(_ text: String?) throws -> (root: [String: Any], servers: [String: Any]) {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return ([:], [:]) }
        guard let root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw ConfigEditError.invalidFormat
        }
        guard let value = root[serversKey] else { return (root, [:]) }
        guard let servers = value as? [String: Any] else { throw ConfigEditError.invalidFormat }
        return (root, servers)
    }

    /// The edited text must say exactly what was meant; otherwise the whole file is rewritten.
    private func same(_ text: String, _ expected: [String: Any]) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return false }
        return NSDictionary(dictionary: object).isEqual(to: expected)
    }

    fileprivate static func serialize(_ root: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self) + "\n"
    }
}

/// Claude (desktop): `claude_desktop_config.json`, key `mcpServers.recordcall`.
public enum ClaudeConfigEditor {
    private static let editor = MCPJSONEditor()

    public static func adding(command: String, to text: String?) throws -> String {
        try editor.adding(command: command, to: text)
    }

    public static func removing(from text: String) throws -> String {
        try editor.removing(from: text)
    }

    public static func command(in text: String?) -> String? {
        editor.command(in: text)
    }
}

/// A JSON document known to be valid, edited as text.
private struct JSONText {
    private struct Member {
        let key: String
        let keyStart: Int
        let valueStart: Int
        /// Just after the value's last byte.
        let valueEnd: Int
    }

    private struct Object {
        /// Index of the opening brace.
        let open: Int
        var members: [Member]
    }

    private let bytes: [UInt8]
    private let root: Object
    private let newline: String
    private let serversKey: String
    private let declaresType: Bool

    init?(_ text: String, serversKey: String, declaresType: Bool) {
        self.serversKey = serversKey
        self.declaresType = declaresType
        bytes = Array(text.utf8)
        newline = text.contains("\r\n") ? "\r\n" : "\n"
        guard let start = bytes.firstIndex(where: { !Self.isSpace($0) }), let root = Self.object(bytes, at: start) else { return nil }
        self.root = root
    }

    func adding(command: String) -> String? {
        guard let quoted = Self.quoted(command) else { return nil }
        let unit = indentation(of: root.members.first).flatMap { $0.isEmpty ? nil : $0 } ?? "  "
        guard let holder = root.members.first(where: { $0.key == serversKey }) else {
            // No "mcpServers" yet: it is added to the root, with our entry inside.
            return inserting(into: root) { indent in
                guard let indent else { return "{\"\(serverName)\": \(entry(quoted, indent: nil, unit: unit))}" }
                let inner = indent + unit
                return "{" + newline + inner + "\"\(serverName)\": " + entry(quoted, indent: inner, unit: unit) + newline + indent + "}"
            }
        }
        guard let servers = Self.object(bytes, at: holder.valueStart) else { return nil }
        if let ours = servers.members.first(where: { $0.key == serverName }) {
            return replacing(ours.valueStart..<ours.valueEnd, with: entry(quoted, indent: indentation(of: ours), unit: unit))
        }
        return inserting(into: servers) { entry(quoted, indent: $0, unit: unit) }
    }

    func removing() -> String? {
        guard let holderIndex = root.members.firstIndex(where: { $0.key == serversKey }),
              let servers = Self.object(bytes, at: root.members[holderIndex].valueStart),
              let index = servers.members.firstIndex(where: { $0.key == serverName }) else { return nil }
        // Our entry was the only server: the now empty "mcpServers" goes with it.
        return servers.members.count == 1 ? removing(holderIndex, from: root) : removing(index, from: servers)
    }

    // MARK: - Edits

    /// Our entry's value; on several lines when the member sits on a line of its own.
    private func entry(_ quotedCommand: String, indent: String?, unit: String) -> String {
        var members = ["\"args\": []", "\"command\": \(quotedCommand)"]
        if declaresType { members.append("\"type\": \"stdio\"") }
        guard let indent else { return "{" + members.joined(separator: ", ") + "}" }
        let inner = indent + unit
        return "{" + newline + inner + members.joined(separator: "," + newline + inner) + newline + indent + "}"
    }

    /// Adds a last member, written the way the object's other members are.
    private func inserting(into object: Object, key: String? = nil, value: (String?) -> String) -> String {
        let name = key ?? (object.open == root.open ? serversKey : serverName)
        guard let last = object.members.last else {
            return replacing((object.open + 1)..<(object.open + 1), with: "\"\(name)\": " + value(nil))
        }
        if let indent = indentation(of: object.members.first) {
            return replacing(last.valueEnd..<last.valueEnd, with: "," + newline + indent + "\"\(name)\": " + value(indent))
        }
        return replacing(last.valueEnd..<last.valueEnd, with: ", \"\(name)\": " + value(nil))
    }

    /// Removes a member with the comma that separated it from its neighbour.
    private func removing(_ index: Int, from object: Object) -> String {
        let member = object.members[index]
        if index > 0 { return replacing(object.members[index - 1].valueEnd..<member.valueEnd, with: "") }
        if object.members.count > 1 { return replacing(member.keyStart..<object.members[1].keyStart, with: "") }
        return replacing(member.keyStart..<member.valueEnd, with: "")
    }

    private func replacing(_ range: Range<Int>, with text: String) -> String {
        String(decoding: bytes[..<range.lowerBound] + Array(text.utf8) + bytes[range.upperBound...], as: UTF8.self)
    }

    /// The white space before a member that starts its own line; nil when it shares its line.
    private func indentation(of member: Member?) -> String? {
        guard let member else { return nil }
        var start = member.keyStart
        while start > 0, bytes[start - 1] == 0x20 || bytes[start - 1] == 0x09 { start -= 1 }
        guard start > 0, bytes[start - 1] == 0x0A else { return nil }
        return String(decoding: bytes[start..<member.keyStart], as: UTF8.self)
    }

    // MARK: - Reading

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    private static func quoted(_ string: String) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: [string], options: [.withoutEscapingSlashes]) else { return nil }
        return String(String(decoding: data, as: UTF8.self).dropFirst().dropLast())
    }

    /// The members of the object that opens at `open`.
    private static func object(_ bytes: [UInt8], at open: Int) -> Object? {
        guard open < bytes.count, bytes[open] == UInt8(ascii: "{") else { return nil }
        var object = Object(open: open, members: [])
        var index = open + 1
        while true {
            index = skipSpace(bytes, index)
            guard index < bytes.count else { return nil }
            if bytes[index] == UInt8(ascii: "}") { return object }
            if bytes[index] == UInt8(ascii: ",") {
                index += 1
                continue
            }
            guard bytes[index] == UInt8(ascii: "\""), let keyEnd = stringEnd(bytes, index) else { return nil }
            let literal = Data([UInt8(ascii: "[")] + bytes[index..<keyEnd] + [UInt8(ascii: "]")])
            guard let key = (try? JSONSerialization.jsonObject(with: literal) as? [String])?.first else { return nil }
            var valueStart = skipSpace(bytes, keyEnd)
            guard valueStart < bytes.count, bytes[valueStart] == UInt8(ascii: ":") else { return nil }
            valueStart = skipSpace(bytes, valueStart + 1)
            guard let valueEnd = valueEnd(bytes, valueStart) else { return nil }
            object.members.append(Member(key: key, keyStart: index, valueStart: valueStart, valueEnd: valueEnd))
            index = valueEnd
        }
    }

    private static func skipSpace(_ bytes: [UInt8], _ start: Int) -> Int {
        var index = start
        while index < bytes.count, isSpace(bytes[index]) { index += 1 }
        return index
    }

    /// Just after the closing quote of the string that opens at `start`.
    private static func stringEnd(_ bytes: [UInt8], _ start: Int) -> Int? {
        var index = start + 1
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "\\") {
                index += 2
            } else if bytes[index] == UInt8(ascii: "\"") {
                return index + 1
            } else {
                index += 1
            }
        }
        return nil
    }

    /// Just after the value that starts at `start`.
    private static func valueEnd(_ bytes: [UInt8], _ start: Int) -> Int? {
        guard start < bytes.count else { return nil }
        if bytes[start] == UInt8(ascii: "\"") { return stringEnd(bytes, start) }
        if bytes[start] == UInt8(ascii: "{") || bytes[start] == UInt8(ascii: "[") {
            var depth = 0
            var index = start
            while index < bytes.count {
                switch bytes[index] {
                case UInt8(ascii: "\""):
                    guard let end = stringEnd(bytes, index) else { return nil }
                    index = end
                    continue
                case UInt8(ascii: "{"), UInt8(ascii: "["):
                    depth += 1
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    depth -= 1
                    if depth == 0 { return index + 1 }
                default:
                    break
                }
                index += 1
            }
            return nil
        }
        // A number, true, false or null.
        var index = start
        while index < bytes.count, !isSpace(bytes[index]), ![UInt8(ascii: ","), UInt8(ascii: "}"), UInt8(ascii: "]")].contains(bytes[index]) {
            index += 1
        }
        return index > start ? index : nil
    }
}

/// ChatGPT (desktop) and Codex: `~/.codex/config.toml`, table `[mcp_servers.recordcall]`.
/// Line editing, without a TOML library: everything outside our table is returned byte for byte.
public enum CodexConfigEditor {
    private static let table = "mcp_servers.\(serverName)"

    /// Replaces our table if there is one, then appends it after a blank line. Throws
    /// `invalidFormat` when the server is also defined in a form we do not edit (an inline
    /// table, a dotted key): a second definition would make the whole file invalid.
    public static func adding(command: String, to text: String?) throws -> String {
        let base = removing(from: text ?? "")
        if definesServerOtherwise(base) { throw ConfigEditError.invalidFormat }
        // The file's own line endings and ending are kept, so that removing gives it back unchanged.
        let newline = base.contains("\r\n") ? "\r\n" : "\n"
        let block = ["[\(table)]", "command = \"\(escaped(command))\"", "args = []"].joined(separator: newline)
        if base.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return block + newline }
        // Bytes, not characters: Swift reads "\r\n" as one character, which "\n" does not end.
        return base.utf8.last == UInt8(ascii: "\n") ? base + newline + block + newline : base + newline + newline + block
    }

    /// Removes our table, its sub-tables (wherever they are) and the blank line before each.
    public static func removing(from text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        while true {
            let headers = tableHeaders(lines)
            guard let start = headers.firstIndex(where: { $0.map(isOurs) ?? false }) else { break }
            var block = ourBlock(lines, headers, from: start, withSubtables: true)
            if block.lowerBound > 0, isBlank(lines[block.lowerBound - 1]) {
                block = (block.lowerBound - 1)..<block.upperBound
            } else if block.lowerBound == 0 {
                // First in the file: the blank lines after it were its separator.
                var end = block.upperBound
                while end < lines.count, isBlank(lines[end]) { end += 1 }
                block = 0..<end
            }
            lines.removeSubrange(block)
        }
        return lines.joined(separator: "\n")
    }

    /// The command currently registered for RecordCall, if any.
    public static func command(in text: String?) -> String? {
        guard let text else { return nil }
        let lines = text.components(separatedBy: "\n")
        let headers = tableHeaders(lines)
        guard let start = headers.firstIndex(of: table) else { return nil }
        for line in lines[ourBlock(lines, headers, from: start, withSubtables: false)].dropFirst() {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if parts.count == 2, parts[0] == "command" { return string(parts[1]) }
        }
        return nil
    }

    // MARK: - Private

    /// From the header at `start` to the next table that is not ours, trailing blank lines excluded.
    private static func ourBlock(_ lines: [String], _ headers: [String?], from start: Int, withSubtables: Bool) -> Range<Int> {
        var end = lines.count
        for index in (start + 1)..<lines.count {
            guard let name = headers[index] else { continue }
            if withSubtables, isOurs(name) { continue }
            end = index
            break
        }
        while end > start + 1, isBlank(lines[end - 1]) { end -= 1 }
        return start..<end
    }

    /// Our table or one of its sub-tables.
    private static func isOurs(_ name: String) -> Bool {
        name == table || name.hasPrefix(table + ".")
    }

    /// For each line, the name of the table it opens (`[a.b]`, `[[a.b]]`, `[a."b"]`, without
    /// spaces or quotes), or nil. A line that starts with a bracket inside an array or a
    /// multi-line string that spans several lines is not a header.
    private static func tableHeaders(_ lines: [String]) -> [String?] {
        var depth = 0
        var multiline: String?
        return lines.map { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if depth == 0, multiline == nil, trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") {
                return key(String(trimmed[trimmed.index(after: trimmed.startIndex)..<close].drop { $0 == "[" }))
            }
            follow(trimmed, depth: &depth, multiline: &multiline)
            return nil
        }
    }

    /// Follows a line's brackets and quotes, to know whether the next line starts inside an
    /// array or a multi-line string.
    private static func follow(_ line: String, depth: inout Int, multiline: inout String?) {
        var rest = Substring(line)
        while !rest.isEmpty {
            if let delimiter = multiline {
                guard let end = rest.range(of: delimiter) else { return }
                multiline = nil
                rest = rest[end.upperBound...]
                continue
            }
            if rest.hasPrefix("\"\"\"") || rest.hasPrefix("'''") {
                multiline = String(rest.prefix(3))
                rest = rest.dropFirst(3)
                continue
            }
            let character = rest.removeFirst()
            switch character {
            case "#":
                return
            case "\"":
                // A basic string: to its closing quote, escapes skipped.
                while let next = rest.first {
                    rest.removeFirst()
                    if next == "\\" { rest = rest.dropFirst() } else if next == "\"" { break }
                }
            case "'":
                guard let end = rest.firstIndex(of: "'") else { return }
                rest = rest[rest.index(after: end)...]
            case "[":
                depth += 1
            case "]":
                depth = max(0, depth - 1)
            default:
                break
            }
        }
    }

    /// A key as written, without the spaces and quotes TOML allows around its parts.
    private static func key(_ text: String) -> String {
        text.filter { !$0.isWhitespace && $0 != "\"" && $0 != "'" }
    }

    /// True when the server is defined outside a table of its own: as a key of `[mcp_servers]`
    /// (`recordcall = { ... }`, `recordcall.command = ...`), as a dotted key, or inside an
    /// inline `mcp_servers = { ... }`.
    private static func definesServerOtherwise(_ text: String) -> Bool {
        let lines = text.components(separatedBy: "\n")
        var current = ""
        for (line, header) in zip(lines, tableHeaders(lines)) {
            if let header {
                current = header
                continue
            }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.hasPrefix("#"), let equals = trimmed.firstIndex(of: "=") else { continue }
            let name = key(String(trimmed[..<equals]))
            let full = current.isEmpty ? name : current + "." + name
            if isOurs(full) { return true }
            if full == "mcp_servers", trimmed[equals...].contains(serverName) { return true }
        }
        return false
    }

    private static func isBlank(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The inside of a TOML basic string: backslash, quote and control characters escaped.
    private static func escaped(_ value: String) -> String {
        var result = ""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\\": result += "\\\\"
            case "\"": result += "\\\""
            case "\t": result += "\\t"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    result += "\\" + "u" + String(format: "%04X", scalar.value)
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result
    }

    /// A TOML string value: basic ("...", with its escapes) or literal ('...').
    private static func string(_ value: String) -> String? {
        if value.hasPrefix("'") {
            let body = value.dropFirst()
            return body.firstIndex(of: "'").map { String(body[..<$0]) }
        }
        guard value.hasPrefix("\"") else { return nil }
        var result = ""
        var rest = value.unicodeScalars.dropFirst()
        while let scalar = rest.first {
            rest = rest.dropFirst()
            if scalar == "\"" { return result }
            guard scalar == "\\" else {
                result.unicodeScalars.append(scalar)
                continue
            }
            guard let escape = rest.first else { return nil }
            rest = rest.dropFirst()
            switch escape {
            case "b": result += "\u{8}"
            case "t": result += "\t"
            case "n": result += "\n"
            case "f": result += "\u{C}"
            case "r": result += "\r"
            case "u", "U":
                let length = escape == "u" ? 4 : 8
                var digits = String.UnicodeScalarView()
                digits.append(contentsOf: rest.prefix(length))
                guard digits.count == length, let code = UInt32(String(digits), radix: 16), let decoded = Unicode.Scalar(code) else { return nil }
                rest = rest.dropFirst(length)
                result.unicodeScalars.append(decoded)
            default:
                result.unicodeScalars.append(escape)
            }
        }
        return nil
    }
}

public enum AssistantConfigSnippet {
    /// The standard block for any other MCP client, for the clipboard.
    public static func json(command: String) -> String {
        let root: [String: Any] = ["mcpServers": [serverName: ["command": command, "args": [String]()]]]
        return (try? MCPJSONEditor.serialize(root)) ?? ""
    }
}

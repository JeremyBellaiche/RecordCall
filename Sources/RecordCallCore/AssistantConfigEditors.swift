import Foundation

/// Editing an assistant's configuration file: text in, text out, nothing else touched.
/// Our entry is always named `recordcall`.

public enum ConfigEditError: Error, Equatable {
    /// The file is not what the assistant writes: we do not touch it.
    case invalidFormat
}

private let serverName = "recordcall"

/// Claude (desktop): `claude_desktop_config.json`, key `mcpServers.recordcall`.
public enum ClaudeConfigEditor {
    public static func adding(command: String, to text: String?) throws -> String {
        var (root, servers) = try parse(text)
        servers[serverName] = ["command": command, "args": [String]()]
        root["mcpServers"] = servers
        return try serialize(root)
    }

    public static func removing(from text: String) throws -> String {
        var (root, servers) = try parse(text)
        servers[serverName] = nil
        root["mcpServers"] = servers.isEmpty ? nil : servers
        return try serialize(root)
    }

    /// The command currently registered for RecordCall, if any.
    public static func command(in text: String?) -> String? {
        guard let servers = try? parse(text).servers else { return nil }
        return (servers[serverName] as? [String: Any])?["command"] as? String
    }

    private static func parse(_ text: String?) throws -> (root: [String: Any], servers: [String: Any]) {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return ([:], [:]) }
        guard let root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw ConfigEditError.invalidFormat
        }
        guard let value = root["mcpServers"] else { return (root, [:]) }
        guard let servers = value as? [String: Any] else { throw ConfigEditError.invalidFormat }
        return (root, servers)
    }

    fileprivate static func serialize(_ root: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self) + "\n"
    }
}

/// ChatGPT (desktop) and Codex: `~/.codex/config.toml`, table `[mcp_servers.recordcall]`.
/// Line editing, without a TOML library: everything outside our table is returned byte for byte.
public enum CodexConfigEditor {
    private static let table = "mcp_servers.\(serverName)"

    /// Replaces our table if there is one, then appends it after a blank line.
    public static func adding(command: String, to text: String?) -> String {
        let base = removing(from: text ?? "")
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let block = "[\(table)]\ncommand = \"\(escaped)\"\nargs = []"
        if base.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return block + "\n" }
        // The file's own ending is kept, so that removing gives it back unchanged.
        return base.hasSuffix("\n") ? base + "\n" + block + "\n" : base + "\n\n" + block
    }

    /// Removes our table, its sub-tables and the blank line that separated it.
    public static func removing(from text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        guard var block = ourBlock(in: lines, withSubtables: true) else { return text }
        if block.lowerBound > 0, isBlank(lines[block.lowerBound - 1]) {
            block = (block.lowerBound - 1)..<block.upperBound
        }
        lines.removeSubrange(block)
        return lines.joined(separator: "\n")
    }

    /// The command currently registered for RecordCall, if any.
    public static func command(in text: String?) -> String? {
        guard let text else { return nil }
        let lines = text.components(separatedBy: "\n")
        guard let block = ourBlock(in: lines, withSubtables: false) else { return nil }
        for line in lines[block].dropFirst() {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == "command" { return string(parts[1]) }
        }
        return nil
    }

    // MARK: - Private

    /// From our table's header to the next table that is not ours, trailing blank lines excluded.
    private static func ourBlock(in lines: [String], withSubtables: Bool) -> Range<Int>? {
        guard let start = lines.firstIndex(where: { header($0) == table }) else { return nil }
        var end = lines.count
        for index in (start + 1)..<lines.count {
            guard let name = header(lines[index]) else { continue }
            if withSubtables, name == table || name.hasPrefix(table + ".") { continue }
            end = index
            break
        }
        while end > start + 1, isBlank(lines[end - 1]) { end -= 1 }
        return start..<end
    }

    /// The name of the table a line opens (`[a.b]` or `[[a.b]]`), spaces removed; nil for any other line.
    private static func header(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") else { return nil }
        let name = trimmed[trimmed.index(after: trimmed.startIndex)..<close].drop { $0 == "[" }
        return name.filter { !$0.isWhitespace }
    }

    private static func isBlank(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// A TOML string value: basic ("...", with \\ and \" escapes) or literal ('...').
    private static func string(_ value: String) -> String? {
        if value.hasPrefix("'") {
            let body = value.dropFirst()
            return body.firstIndex(of: "'").map { String(body[..<$0]) }
        }
        guard value.hasPrefix("\"") else { return nil }
        var result = ""
        var escaping = false
        for character in value.dropFirst() {
            if escaping {
                result.append(character)
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else if character == "\"" {
                return result
            } else {
                result.append(character)
            }
        }
        return nil
    }
}

public enum AssistantConfigSnippet {
    /// The standard block for any other MCP client, for the clipboard.
    public static func json(command: String) -> String {
        let root: [String: Any] = ["mcpServers": [serverName: ["command": command, "args": [String]()]]]
        return (try? ClaudeConfigEditor.serialize(root)) ?? ""
    }
}

import Foundation

/// The assistants RecordCall can connect with a button.
public enum Assistant: String, CaseIterable, Sendable {
    case claude, chatgpt

    /// Product names: not translated.
    public var displayName: String {
        switch self {
        case .claude: "Claude"
        case .chatgpt: "ChatGPT"
        }
    }

    /// Bundle identifiers of the desktop app that reads the configuration file.
    public var bundleIDs: [String] {
        switch self {
        case .claude: ["com.anthropic.claudefordesktop"]
        case .chatgpt: ["com.openai.codex"]
        }
    }

    public func configURL(home: URL) -> URL {
        switch self {
        case .claude: home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
        case .chatgpt: home.appendingPathComponent(".codex/config.toml")
        }
    }
}

public enum AssistantState: Equatable, Sendable {
    case notInstalled
    case notConnected
    case connected
    /// Our entry points to a place where RecordCall no longer is.
    case needsRepair
}

/// Adds RecordCall's MCP server to an assistant's configuration file, and removes it.
/// Never launches, quits or drives the assistant.
public struct AssistantConnector: @unchecked Sendable {
    public static let backupSuffix = ".recordcall-backup"

    private let home: URL
    private let helperPath: String
    private let isInstalled: @Sendable (Assistant) -> Bool
    private let fileManager: FileManager

    public init(home: URL, helperPath: String, isInstalled: @escaping @Sendable (Assistant) -> Bool, fileManager: FileManager = .default) {
        self.home = home
        self.helperPath = helperPath
        self.isInstalled = isInstalled
        self.fileManager = fileManager
    }

    public func state(of assistant: Assistant) -> AssistantState {
        guard isInstalled(assistant) else { return .notInstalled }
        guard let command = command(of: assistant) else { return .notConnected }
        return command == helperPath ? .connected : .needsRepair
    }

    /// True when the assistant's file holds our entry, even if the assistant itself is gone:
    /// the entry can then still be removed.
    public func hasEntry(_ assistant: Assistant) -> Bool {
        command(of: assistant) != nil
    }

    private func command(of assistant: Assistant) -> String? {
        let text = try? read(assistant)
        return switch assistant {
        case .claude: ClaudeConfigEditor.command(in: text)
        case .chatgpt: CodexConfigEditor.command(in: text)
        }
    }

    /// Writes our entry, replacing a stale one. Throws `ConfigEditError.invalidFormat` when the
    /// file is not what the assistant writes, and the file error when it cannot be written.
    public func connect(_ assistant: Assistant) throws {
        let text = try read(assistant)
        let updated: String = switch assistant {
        case .claude: try ClaudeConfigEditor.adding(command: helperPath, to: text)
        case .chatgpt: try CodexConfigEditor.adding(command: helperPath, to: text)
        }
        try write(updated, for: assistant)
    }

    /// Removes our entry; a file that does not hold it is left as it is.
    public func disconnect(_ assistant: Assistant) throws {
        guard let text = try read(assistant) else { return }
        let updated: String
        switch assistant {
        case .claude:
            updated = try ClaudeConfigEditor.removing(from: text)
            guard ClaudeConfigEditor.command(in: text) != nil else { return }
        case .chatgpt:
            updated = CodexConfigEditor.removing(from: text)
        }
        guard updated != text else { return }
        try write(updated, for: assistant)
    }

    /// True when the app runs from a macOS App Translocation path: a temporary, random place
    /// (app launched from the disk image or Downloads) that is gone at the next launch.
    public static func isTranslocated(_ path: String) -> Bool {
        path.contains("/AppTranslocation/")
    }

    // MARK: - Private

    /// The file behind a chain of symbolic links, even when it does not exist yet.
    private func resolved(_ url: URL) -> URL {
        var current = url
        for _ in 0..<16 {
            guard let target = try? fileManager.destinationOfSymbolicLink(atPath: current.path) else { break }
            current = URL(fileURLWithPath: target, relativeTo: current.deletingLastPathComponent()).standardizedFileURL
        }
        return current
    }

    /// The file's text; nil when there is no file. A file that is not UTF-8 text is refused
    /// rather than decoded approximately and written back damaged.
    private func read(_ assistant: Assistant) throws -> String? {
        guard let data = try? Data(contentsOf: assistant.configURL(home: home)) else { return nil }
        guard let text = String(data: data, encoding: .utf8) else { throw ConfigEditError.invalidFormat }
        return text
    }

    /// Backs the file up before the first write, then replaces it in one step, through a
    /// symbolic link if it is one, keeping its permissions (these files can hold tokens).
    private func write(_ text: String, for assistant: Assistant) throws {
        let url = assistant.configURL(home: home)
        let destination = resolved(url)
        let folder = destination.deletingLastPathComponent()
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        let exists = fileManager.fileExists(atPath: destination.path)
        var permissions = 0o600
        if exists {
            permissions = try fileManager.attributesOfItem(atPath: destination.path)[.posixPermissions] as? Int ?? permissions
            let backup = URL(fileURLWithPath: url.path + Self.backupSuffix)
            if !fileManager.fileExists(atPath: backup.path) {
                try fileManager.copyItem(at: destination, to: backup)
            }
        }

        let temporary = folder.appendingPathComponent(".\(destination.lastPathComponent).recordcall-\(UUID().uuidString)")
        guard fileManager.createFile(atPath: temporary.path, contents: Data(text.utf8), attributes: [.posixPermissions: permissions]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path])
        }
        do {
            if exists {
                _ = try fileManager.replaceItemAt(destination, withItemAt: temporary)
            } else {
                try fileManager.moveItem(at: temporary, to: destination)
            }
        } catch {
            try? fileManager.removeItem(at: temporary)
            throw error
        }
    }
}

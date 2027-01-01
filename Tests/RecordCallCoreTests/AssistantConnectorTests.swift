import Foundation
import Testing
@testable import RecordCallCore

private let helper = "/Applications/RecordCall.app/Contents/MacOS/recordcall-mcp"

private struct Desk {
    let home: URL
    let fileManager = FileManager.default

    init() {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("recordcall-home-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    func connector(helperPath: String = helper, installed: Set<Assistant> = Set(Assistant.allCases)) -> AssistantConnector {
        AssistantConnector(home: home, helperPath: helperPath, isInstalled: { installed.contains($0) })
    }

    func config(_ assistant: Assistant) -> URL { assistant.configURL(home: home) }

    func backup(_ assistant: Assistant) -> URL {
        URL(fileURLWithPath: config(assistant).path + AssistantConnector.backupSuffix)
    }

    func write(_ text: String, for assistant: Assistant) throws {
        try fileManager.createDirectory(at: config(assistant).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: config(assistant))
    }

    func read(_ url: URL) throws -> String { String(decoding: try Data(contentsOf: url), as: UTF8.self) }
}

/// A plausible existing file for each assistant, with another server already in it.
private let originals: [Assistant: String] = Dictionary(uniqueKeysWithValues: Assistant.allCases.map { assistant in
    switch assistant.format {
    case .toml:
        (assistant, "model = \"gpt-5\"\n\n[mcp_servers.whatsapp]\ncommand = \"/uv\"\n")
    case .json(let key, _):
        (assistant, "{\"preferences\": {\"sidebarMode\": \"chat\"}, \"\(key)\": {\"whatsapp\": {\"command\": \"/uv\"}}}")
    }
})

/// The assistants known by their app alone: without it, nothing says they are installed.
private let appOnly = Assistant.allCases.filter(\.markers.isEmpty)

private func registered(_ assistant: Assistant, in text: String) -> String? {
    switch assistant.format {
    case .toml: CodexConfigEditor.command(in: text)
    case .json(let key, let typed): MCPJSONEditor(serversKey: key, declaresType: typed).command(in: text)
    }
}

@Test func assistantsKnowTheirConfigFile() {
    let home = URL(fileURLWithPath: "/Users/me")
    #expect(Assistant.claude.configURL(home: home).path == "/Users/me/Library/Application Support/Claude/claude_desktop_config.json")
    #expect(Assistant.chatgpt.configURL(home: home).path == "/Users/me/.codex/config.toml")
    #expect(Assistant.claude.displayName == "Claude")
    #expect(Assistant.chatgpt.displayName == "ChatGPT")
    #expect(Assistant.claude.bundleIDs == ["com.anthropic.claudefordesktop"])
    #expect(Assistant.chatgpt.bundleIDs == ["com.openai.codex"])
    #expect(Assistant.claudeCode.configURL(home: home).path == "/Users/me/.claude.json")
    #expect(Assistant.antigravity.configURL(home: home).path == "/Users/me/.gemini/config/mcp_config.json")
    #expect(Assistant.antigravity.bundleIDs == ["com.google.antigravity"])
    #expect(Assistant.cursor.configURL(home: home).path == "/Users/me/.cursor/mcp.json")
    #expect(Assistant.geminiCLI.configURL(home: home).path == "/Users/me/.gemini/settings.json")
    #expect(Assistant.windsurf.configURL(home: home).path == "/Users/me/.codeium/windsurf/mcp_config.json")
    #expect(Assistant.lmStudio.configURL(home: home).path == "/Users/me/.lmstudio/mcp.json")
    #expect(Assistant.vsCode.configURL(home: home).path == "/Users/me/Library/Application Support/Code/User/mcp.json")
    #expect(Assistant.allCases.map(\.displayName) == ["Claude", "ChatGPT", "Claude Code", "Antigravity", "Cursor", "Gemini CLI", "Windsurf", "LM Studio", "VS Code"])
    // Only the two desktop assistants are always offered; the others when they are there.
    #expect(Assistant.allCases.filter(\.alwaysListed) == [.claude, .chatgpt])
}

@Test func assistantsWriteTheFormatTheirAppReads() throws {
    let desk = Desk()
    for assistant in Assistant.allCases {
        try desk.connector().connect(assistant)
    }
    func entry(_ assistant: Assistant, under key: String) throws -> [String: Any] {
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: desk.config(assistant))) as? [String: Any])
        return try #require((root[key] as? [String: Any])?["recordcall"] as? [String: Any])
    }
    for assistant in [Assistant.claude, .antigravity, .cursor, .geminiCLI, .windsurf, .lmStudio] {
        let ours = try entry(assistant, under: "mcpServers")
        #expect(ours["command"] as? String == helper, "\(assistant)")
        #expect(ours["type"] == nil, "\(assistant)")
    }
    // Claude Code and VS Code name the transport; VS Code calls the list "servers".
    #expect(try entry(.claudeCode, under: "mcpServers")["type"] as? String == "stdio")
    #expect(try entry(.vsCode, under: "servers")["type"] as? String == "stdio")
    #expect(try entry(.vsCode, under: "servers")["command"] as? String == helper)
    #expect(try desk.read(desk.config(.chatgpt)).contains("[mcp_servers.recordcall]"))
}

/// A command-line assistant has no app: its own folder or file says it is there.
@Test func markerFileMakesAnAssistantInstalled() throws {
    let desk = Desk()
    #expect(desk.connector(installed: []).state(of: .claudeCode) == .notInstalled)
    try Data("{}".utf8).write(to: desk.home.appendingPathComponent(".claude.json"))
    #expect(desk.connector(installed: []).state(of: .claudeCode) == .notConnected)
    #expect(desk.connector(installed: []).state(of: .cursor) == .notInstalled)
    try desk.fileManager.createDirectory(at: desk.home.appendingPathComponent(".cursor"), withIntermediateDirectories: true)
    #expect(desk.connector(installed: []).state(of: .cursor) == .notConnected)
    #expect(desk.connector(installed: []).state(of: .claude) == .notInstalled)
}

@Test func stateFollowsTheFileContents() throws {
    let desk = Desk()
    for assistant in Assistant.allCases {
        #expect(desk.connector(installed: []).state(of: assistant) == .notInstalled)
        #expect(desk.connector().state(of: assistant) == .notConnected)
        try desk.connector().connect(assistant)
        #expect(desk.connector().state(of: assistant) == .connected)
        #expect(desk.connector(helperPath: "/elsewhere/recordcall-mcp").state(of: assistant) == .needsRepair)
        // Repairing is connecting again from the new place.
        try desk.connector(helperPath: "/elsewhere/recordcall-mcp").connect(assistant)
        #expect(desk.connector(helperPath: "/elsewhere/recordcall-mcp").state(of: assistant) == .connected)
        if appOnly.contains(assistant) {
            #expect(desk.connector(installed: []).state(of: assistant) == .notInstalled)
        }
    }
}

@Test func invalidConfigReadsAsNotConnected() throws {
    let desk = Desk()
    try desk.write("{ pas du json", for: .claude)
    #expect(desk.connector().state(of: .claude) == .notConnected)
}

@Test func connectCreatesMissingFoldersAndFile() throws {
    let desk = Desk()
    for assistant in Assistant.allCases {
        // Its folder may be the home itself, or one it shares with another assistant.
        #expect(!desk.fileManager.fileExists(atPath: desk.config(assistant).path))
        try desk.connector().connect(assistant)
        #expect(desk.fileManager.fileExists(atPath: desk.config(assistant).path))
        // Nothing existed: nothing to back up.
        #expect(!desk.fileManager.fileExists(atPath: desk.backup(assistant).path))
    }
    for assistant in Assistant.allCases {
        #expect(registered(assistant, in: try desk.read(desk.config(assistant))) == helper, "\(assistant)")
    }
}

@Test func connectBacksUpOnceBeforeTheFirstWrite() throws {
    let desk = Desk()
    for assistant in Assistant.allCases {
        let original = try #require(originals[assistant])
        try desk.write(original, for: assistant)
        try desk.connector().connect(assistant)
        #expect(try desk.read(desk.backup(assistant)) == original)
        try desk.connector().disconnect(assistant)
        try desk.connector(helperPath: "/elsewhere/recordcall-mcp").connect(assistant)
        #expect(try desk.read(desk.backup(assistant)) == original)
    }
}

@Test func connectOnInvalidClaudeJsonThrowsAndWritesNothing() throws {
    let desk = Desk()
    // With comments, as VS Code allows: not something we can edit safely either.
    for (assistant, broken) in [(Assistant.claude, "{ pas du json"), (.vsCode, "{\n  // my servers\n  \"servers\": {}\n}"), (.claudeCode, "[]")] {
        try desk.write(broken, for: assistant)
        #expect(throws: ConfigEditError.invalidFormat) { try desk.connector().connect(assistant) }
        #expect(throws: ConfigEditError.invalidFormat) { try desk.connector().disconnect(assistant) }
        #expect(try desk.read(desk.config(assistant)) == broken)
        #expect(!desk.fileManager.fileExists(atPath: desk.backup(assistant).path))
    }
}

@Test func disconnectRestoresNotConnected() throws {
    let desk = Desk()
    for assistant in Assistant.allCases {
        try desk.write(try #require(originals[assistant]), for: assistant)
        try desk.connector().connect(assistant)
        try desk.connector().disconnect(assistant)
        #expect(desk.connector().state(of: assistant) == .notConnected)
    }
    // Adding then removing gives every file back as it was.
    for assistant in Assistant.allCases {
        #expect(try desk.read(desk.config(assistant)) == originals[assistant], "\(assistant)")
    }
}

@Test func disconnectWithoutFileDoesNothing() throws {
    let desk = Desk()
    for assistant in Assistant.allCases {
        try desk.connector().disconnect(assistant)
        #expect(!desk.fileManager.fileExists(atPath: desk.config(assistant).path))
    }
}

@Test func disconnectWithoutOurEntryLeavesTheFileUntouched() throws {
    let desk = Desk()
    for assistant in Assistant.allCases {
        let original = try #require(originals[assistant])
        try desk.write(original, for: assistant)
        try desk.connector().disconnect(assistant)
        #expect(try desk.read(desk.config(assistant)) == original)
        #expect(!desk.fileManager.fileExists(atPath: desk.backup(assistant).path))
    }
}

@Test func writesThroughSymlink() throws {
    let desk = Desk()
    let dotfiles = desk.home.appendingPathComponent("dotfiles")
    try desk.fileManager.createDirectory(at: dotfiles, withIntermediateDirectories: true)
    let target = dotfiles.appendingPathComponent("config.toml")
    try Data(try #require(originals[.chatgpt]).utf8).write(to: target)
    try desk.fileManager.createDirectory(at: desk.config(.chatgpt).deletingLastPathComponent(), withIntermediateDirectories: true)
    try desk.fileManager.createSymbolicLink(at: desk.config(.chatgpt), withDestinationURL: target)

    try desk.connector().connect(.chatgpt)

    let kind = try desk.fileManager.attributesOfItem(atPath: desk.config(.chatgpt).path)[.type] as? FileAttributeType
    #expect(kind == .typeSymbolicLink)
    #expect(CodexConfigEditor.command(in: try desk.read(target)) == helper)
    #expect(desk.connector().state(of: .chatgpt) == .connected)
}

/// These files can hold tokens: a private file stays private.
@Test func writeKeepsTheFilePrivate() throws {
    let desk = Desk()
    try desk.write(try #require(originals[.chatgpt]), for: .chatgpt)
    try desk.fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: desk.config(.chatgpt).path)
    try desk.connector().connect(.chatgpt)
    try desk.connector().connect(.claude)
    for url in [desk.config(.chatgpt), desk.backup(.chatgpt), desk.config(.claude)] {
        let mode = try desk.fileManager.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600, "\(url.lastPathComponent)")
    }
}

/// A file that is not UTF-8 text is not decoded approximately and written back damaged.
@Test func nonUtf8ConfigIsRefusedAndUntouched() throws {
    let desk = Desk()
    for assistant in Assistant.allCases {
        let bytes = Data([0x6E, 0x61, 0x6D, 0x65, 0x20, 0x3D, 0x20, 0x22, 0xE9, 0x22, 0x0A])
        try desk.fileManager.createDirectory(at: desk.config(assistant).deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: desk.config(assistant))
        #expect(desk.connector().state(of: assistant) == .notConnected)
        #expect(throws: ConfigEditError.invalidFormat) { try desk.connector().connect(assistant) }
        #expect(throws: ConfigEditError.invalidFormat) { try desk.connector().disconnect(assistant) }
        #expect(try Data(contentsOf: desk.config(assistant)) == bytes)
        #expect(!desk.fileManager.fileExists(atPath: desk.backup(assistant).path))
    }
}

/// A link whose target does not exist yet (dotfiles not checked out): the target is created.
@Test func danglingSymlinkIsWrittenThrough() throws {
    let desk = Desk()
    let target = desk.home.appendingPathComponent("dotfiles/codex/config.toml")
    try desk.fileManager.createDirectory(at: desk.config(.chatgpt).deletingLastPathComponent(), withIntermediateDirectories: true)
    try desk.fileManager.createSymbolicLink(atPath: desk.config(.chatgpt).path, withDestinationPath: "../dotfiles/codex/config.toml")
    try desk.connector().connect(.chatgpt)
    let kind = try desk.fileManager.attributesOfItem(atPath: desk.config(.chatgpt).path)[.type] as? FileAttributeType
    #expect(kind == .typeSymbolicLink)
    #expect(CodexConfigEditor.command(in: try desk.read(target)) == helper)
    #expect(desk.connector().state(of: .chatgpt) == .connected)
}

/// The assistant was uninstalled but its file still launches our server: it can be removed.
@Test func entryIsSeenEvenWhenTheAssistantIsNotInstalled() throws {
    let desk = Desk()
    for assistant in Assistant.allCases {
        #expect(desk.connector(installed: []).hasEntry(assistant) == false)
        try desk.connector().connect(assistant)
        if appOnly.contains(assistant) {
            #expect(desk.connector(installed: []).state(of: assistant) == .notInstalled)
        }
        #expect(desk.connector(installed: []).hasEntry(assistant))
        try desk.connector(installed: []).disconnect(assistant)
        #expect(desk.connector(installed: []).hasEntry(assistant) == false)
    }
}

@Test func translocatedPathIsDetected() {
    #expect(AssistantConnector.isTranslocated("/private/var/folders/x/T/AppTranslocation/ABC/d/RecordCall.app/Contents/MacOS/recordcall-mcp"))
    #expect(!AssistantConnector.isTranslocated("/Applications/RecordCall.app/Contents/MacOS/recordcall-mcp"))
    #expect(!AssistantConnector.isTranslocated("/Users/me/Sites/app/build/RecordCall.app/Contents/MacOS/recordcall-mcp"))
}

// MARK: - Uninstall

@Test func uninstallRemovesOurEntryFromEveryAssistantThatHoldsIt() throws {
    let desk = Desk()
    for assistant in [Assistant.claude, .chatgpt, .vsCode] {
        try desk.write(originals[assistant]!, for: assistant)
        try desk.connector().connect(assistant)
    }
    // One file we cannot edit, one without our entry: both are left as they are.
    try desk.write("{ pas du json", for: .cursor)
    try desk.write(originals[.geminiCLI]!, for: .geminiCLI)

    // Even for assistants that are no longer installed, and from wherever the app now is.
    let removed = desk.connector(helperPath: "/elsewhere/recordcall-mcp", installed: []).disconnectAll()

    #expect(Set(removed) == [.claude, .chatgpt, .vsCode])
    for assistant in [Assistant.claude, .chatgpt, .vsCode, .geminiCLI] {
        #expect(try desk.read(desk.config(assistant)) == originals[assistant], "\(assistant)")
    }
    #expect(try desk.read(desk.config(.cursor)) == "{ pas du json")
    #expect(Assistant.allCases.allSatisfy { !desk.connector().hasEntry($0) })
}

/// The copies made before the first write are ours to take away.
@Test func backupsLeftBehindAreListed() throws {
    let desk = Desk()
    try desk.write(originals[.claude]!, for: .claude)
    try desk.connector().connect(.claude)
    try desk.connector().connect(.cursor)
    #expect(desk.connector().backups().map(\.path) == [desk.backup(.claude).path])
}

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

private let originals: [Assistant: String] = [
    .claude: #"{"preferences": {"sidebarMode": "chat"}, "mcpServers": {"whatsapp": {"command": "/uv"}}}"#,
    .chatgpt: "model = \"gpt-5\"\n\n[mcp_servers.whatsapp]\ncommand = \"/uv\"\n",
]

@Test func assistantsKnowTheirConfigFile() {
    let home = URL(fileURLWithPath: "/Users/me")
    #expect(Assistant.claude.configURL(home: home).path == "/Users/me/Library/Application Support/Claude/claude_desktop_config.json")
    #expect(Assistant.chatgpt.configURL(home: home).path == "/Users/me/.codex/config.toml")
    #expect(Assistant.claude.displayName == "Claude")
    #expect(Assistant.chatgpt.displayName == "ChatGPT")
    #expect(Assistant.claude.bundleIDs == ["com.anthropic.claudefordesktop"])
    #expect(Assistant.chatgpt.bundleIDs == ["com.openai.codex"])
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
        #expect(desk.connector(installed: []).state(of: assistant) == .notInstalled)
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
        #expect(!desk.fileManager.fileExists(atPath: desk.config(assistant).deletingLastPathComponent().path))
        try desk.connector().connect(assistant)
        #expect(desk.fileManager.fileExists(atPath: desk.config(assistant).path))
        // Nothing existed: nothing to back up.
        #expect(!desk.fileManager.fileExists(atPath: desk.backup(assistant).path))
    }
    #expect(ClaudeConfigEditor.command(in: try desk.read(desk.config(.claude))) == helper)
    #expect(CodexConfigEditor.command(in: try desk.read(desk.config(.chatgpt))) == helper)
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
    try desk.write("{ pas du json", for: .claude)
    #expect(throws: ConfigEditError.invalidFormat) { try desk.connector().connect(.claude) }
    #expect(throws: ConfigEditError.invalidFormat) { try desk.connector().disconnect(.claude) }
    #expect(try desk.read(desk.config(.claude)) == "{ pas du json")
    #expect(!desk.fileManager.fileExists(atPath: desk.backup(.claude).path))
}

@Test func disconnectRestoresNotConnected() throws {
    let desk = Desk()
    for assistant in Assistant.allCases {
        try desk.write(try #require(originals[assistant]), for: assistant)
        try desk.connector().connect(assistant)
        try desk.connector().disconnect(assistant)
        #expect(desk.connector().state(of: assistant) == .notConnected)
    }
    #expect(try desk.read(desk.config(.chatgpt)) == originals[.chatgpt])
    #expect(try desk.read(desk.config(.claude)).contains("whatsapp"))
    #expect(try desk.read(desk.config(.claude)).contains("sidebarMode"))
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
        #expect(desk.connector(installed: []).state(of: assistant) == .notInstalled)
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

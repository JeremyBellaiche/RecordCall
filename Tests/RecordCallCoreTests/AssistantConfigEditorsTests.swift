import Foundation
import Testing
@testable import RecordCallCore

private let helper = "/Applications/RecordCall.app/Contents/MacOS/recordcall-mcp"
private let awkward = "/Users/José \"J\" Ünal/Apps\\x/RecordCall.app/Contents/MacOS/recordcall-mcp"

private func object(_ text: String) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
}

private let claudeExisting = """
{
  "coworkUserFilesPath": "/Users/me/Claude",
  "preferences": { "sidebarMode": "chat", "nested": { "keep": [1, 2, 3] } },
  "mcpServers": {
    "whatsapp": { "command": "/usr/local/bin/uv", "args": ["run", "main.py"], "env": { "A": "b" } }
  }
}
"""

private let codexExisting = """
model = "gpt-5"

[mcp_servers.unity_mcp]
command = "/Users/me/relay"
args = ["--mcp"]

[mcp_servers.whatsapp]
command = "/usr/local/bin/uv"
args = ["run", "main.py"]

"""

// MARK: - Claude

@Test func claudeAddingToAbsentFileCreatesOnlyOurEntry() throws {
    let result = try object(try ClaudeConfigEditor.adding(command: helper, to: nil))
    #expect(Array(result.keys) == ["mcpServers"])
    let servers = try #require(result["mcpServers"] as? [String: [String: Any]])
    #expect(Array(servers.keys) == ["recordcall"])
    #expect(servers["recordcall"]?["command"] as? String == helper)
    #expect((servers["recordcall"]?["args"] as? [Any])?.isEmpty == true)
}

@Test func emptyFileIsTreatedAsAbsent() throws {
    for blank in ["", "  \n"] {
        #expect(ClaudeConfigEditor.command(in: try ClaudeConfigEditor.adding(command: helper, to: blank)) == helper)
        #expect(try CodexConfigEditor.command(in: CodexConfigEditor.adding(command: helper, to: blank)) == helper)
        #expect(ClaudeConfigEditor.command(in: blank) == nil)
        #expect(CodexConfigEditor.command(in: blank) == nil)
    }
    #expect(try CodexConfigEditor.adding(command: helper, to: "").hasPrefix("[mcp_servers.recordcall]"))
}

@Test func claudeAddingKeepsOtherKeysAndServers() throws {
    let before = try object(claudeExisting)
    let after = try object(try ClaudeConfigEditor.adding(command: helper, to: claudeExisting))
    #expect(after["coworkUserFilesPath"] as? String == "/Users/me/Claude")
    #expect(NSDictionary(dictionary: try #require(after["preferences"] as? [String: Any])) == NSDictionary(dictionary: try #require(before["preferences"] as? [String: Any])))
    let servers = try #require(after["mcpServers"] as? [String: Any])
    #expect(Set(servers.keys) == ["whatsapp", "recordcall"])
    #expect(NSDictionary(dictionary: try #require(servers["whatsapp"] as? [String: Any])) == NSDictionary(dictionary: try #require((before["mcpServers"] as? [String: Any])?["whatsapp"] as? [String: Any])))
}

@Test func claudeAddingReplacesAStaleEntry() throws {
    let stale = try ClaudeConfigEditor.adding(command: "/old/recordcall-mcp", to: claudeExisting)
    let fresh = try ClaudeConfigEditor.adding(command: helper, to: stale)
    #expect(ClaudeConfigEditor.command(in: fresh) == helper)
    #expect((try object(fresh)["mcpServers"] as? [String: Any])?.count == 2)
}

@Test func claudeRemovingKeepsOthersAndDropsEmptyMcpServers() throws {
    let added = try ClaudeConfigEditor.adding(command: helper, to: claudeExisting)
    let removed = try object(try ClaudeConfigEditor.removing(from: added))
    #expect(NSDictionary(dictionary: removed) == NSDictionary(dictionary: try object(claudeExisting)))

    let alone = try ClaudeConfigEditor.adding(command: helper, to: #"{"preferences": {"a": true}}"#)
    let emptied = try object(try ClaudeConfigEditor.removing(from: alone))
    #expect(Array(emptied.keys) == ["preferences"])
    // Nothing of ours in the file: nothing changes.
    #expect(NSDictionary(dictionary: try object(try ClaudeConfigEditor.removing(from: claudeExisting))) == NSDictionary(dictionary: try object(claudeExisting)))
}

@Test func claudeInvalidJsonThrows() throws {
    for broken in ["{ pas du json", "[]", #"{"mcpServers": 3}"#, "12"] {
        #expect(throws: ConfigEditError.invalidFormat) { try ClaudeConfigEditor.adding(command: helper, to: broken) }
        #expect(throws: ConfigEditError.invalidFormat) { try ClaudeConfigEditor.removing(from: broken) }
    }
}

@Test func claudeCommandReadsTheRegisteredPath() throws {
    #expect(ClaudeConfigEditor.command(in: nil) == nil)
    #expect(ClaudeConfigEditor.command(in: claudeExisting) == nil)
    #expect(ClaudeConfigEditor.command(in: "{ pas du json") == nil)
    #expect(ClaudeConfigEditor.command(in: try ClaudeConfigEditor.adding(command: helper, to: claudeExisting)) == helper)
}

@Test func claudeOutputKeepsSlashesReadable() throws {
    #expect(try ClaudeConfigEditor.adding(command: helper, to: nil).contains(helper))
}

// MARK: - ChatGPT

@Test func codexAddingAppendsABlockAfterExistingTables() throws {
    let result = try CodexConfigEditor.adding(command: helper, to: codexExisting)
    #expect(result.hasPrefix(codexExisting))
    #expect(result.hasSuffix("""
    [mcp_servers.recordcall]
    command = "\(helper)"
    args = []

    """))
    #expect(CodexConfigEditor.command(in: result) == helper)
}

@Test func codexAddingReplacesAnExistingBlock() throws {
    let stale = try CodexConfigEditor.adding(command: "/old/recordcall-mcp", to: codexExisting)
    let fresh = try CodexConfigEditor.adding(command: helper, to: stale)
    #expect(fresh.components(separatedBy: "[mcp_servers.recordcall]").count == 2)
    #expect(CodexConfigEditor.command(in: fresh) == helper)
    #expect(try fresh == CodexConfigEditor.adding(command: helper, to: codexExisting))
}

@Test func codexAddThenRemoveIsIdentity() throws {
    let noFinalNewline = String(codexExisting.dropLast())
    let severalBlankLines = codexExisting + "\n\n"
    for original in [codexExisting, noFinalNewline, severalBlankLines, "model = \"gpt-5\"", "# only a comment\n"] {
        #expect(try CodexConfigEditor.removing(from: CodexConfigEditor.adding(command: helper, to: original)) == original)
    }
    // Nothing of ours in the file: nothing changes.
    #expect(CodexConfigEditor.removing(from: codexExisting) == codexExisting)
}

@Test func removingTakesSubtablesToo() throws {
    let text = """
    [mcp_servers.unity_mcp]
    command = "/Users/me/relay"

    [mcp_servers.recordcall]
    command = "/old/recordcall-mcp"
    args = []

    [mcp_servers.recordcall.env]
    A = "b"

    [mcp_servers.whatsapp]
    command = "/usr/local/bin/uv"

    """
    #expect(CodexConfigEditor.removing(from: text) == """
    [mcp_servers.unity_mcp]
    command = "/Users/me/relay"

    [mcp_servers.whatsapp]
    command = "/usr/local/bin/uv"

    """)
}

@Test func removingLastBlockWithoutTrailingNewline() throws {
    let text = "model = \"gpt-5\"\n\n[mcp_servers.recordcall]\ncommand = \"/old\"\nargs = []"
    #expect(CodexConfigEditor.removing(from: text) == "model = \"gpt-5\"")
}

@Test func codexRemovingLeavesSimilarNamesAlone() throws {
    let text = """
    [mcp_servers.recordcall_old]
    command = "/a"

    [mcp_servers.recordcall2]
    command = "/b"

    """
    #expect(CodexConfigEditor.command(in: text) == nil)
    #expect(CodexConfigEditor.removing(from: text) == text)
    #expect(try CodexConfigEditor.removing(from: CodexConfigEditor.adding(command: helper, to: text)) == text)
}

@Test func codexHeaderToleratesSpacesAndComments() throws {
    let text = "  [ mcp_servers.recordcall ]  # ours\ncommand = '/single/quoted'\n"
    #expect(CodexConfigEditor.command(in: text) == "/single/quoted")
    #expect(CodexConfigEditor.removing(from: text) == "")
}

@Test func codexCommandReadsTheRegisteredPath() throws {
    #expect(CodexConfigEditor.command(in: nil) == nil)
    #expect(CodexConfigEditor.command(in: codexExisting) == nil)
    #expect(try CodexConfigEditor.command(in: CodexConfigEditor.adding(command: helper, to: codexExisting)) == helper)
}

// MARK: - Both

@Test func pathWithQuotesAndAccentsRoundTrips() throws {
    #expect(ClaudeConfigEditor.command(in: try ClaudeConfigEditor.adding(command: awkward, to: claudeExisting)) == awkward)
    #expect(try CodexConfigEditor.command(in: CodexConfigEditor.adding(command: awkward, to: codexExisting)) == awkward)
    #expect(try CodexConfigEditor.removing(from: CodexConfigEditor.adding(command: awkward, to: codexExisting)) == codexExisting)
}

@Test func snippetIsValidJsonWithOurEntry() throws {
    let snippet = AssistantConfigSnippet.json(command: awkward)
    let servers = try #require(try object(snippet)["mcpServers"] as? [String: [String: Any]])
    #expect(servers["recordcall"]?["command"] as? String == awkward)
    #expect(snippet.contains("\n"))
}

// MARK: - Other ways to spell our entry in TOML

@Test func codexQuotedHeaderIsOurs() throws {
    let text = "[mcp_servers.\"recordcall\"]\ncommand = \"/old/recordcall-mcp\"\n\n[mcp_servers.whatsapp]\ncommand = \"/uv\"\n"
    #expect(CodexConfigEditor.command(in: text) == "/old/recordcall-mcp")
    let fresh = try CodexConfigEditor.adding(command: helper, to: text)
    #expect(CodexConfigEditor.command(in: fresh) == helper)
    #expect(fresh.components(separatedBy: "recordcall").count == 3)
    #expect(fresh.contains("[mcp_servers.whatsapp]\ncommand = \"/uv\"\n"))
}

@Test func codexRemovingTakesDetachedSubtables() throws {
    let text = """
    [mcp_servers.recordcall]
    command = "/old/recordcall-mcp"

    [mcp_servers.whatsapp]
    command = "/uv"

    [mcp_servers.recordcall.env]
    A = "b"

    [profiles.work]
    model = "gpt-5"

    """
    let removed = CodexConfigEditor.removing(from: text)
    #expect(!removed.contains("recordcall"))
    #expect(removed.contains("[mcp_servers.whatsapp]\ncommand = \"/uv\"\n"))
    #expect(removed.contains("[profiles.work]\nmodel = \"gpt-5\"\n"))
    let fresh = try CodexConfigEditor.adding(command: helper, to: text)
    #expect(fresh.components(separatedBy: "[mcp_servers.recordcall").count == 2)
}

/// Spellings we do not edit: appending our table next to them would define the server
/// twice and make the whole file invalid, so we refuse.
@Test func codexOtherSpellingsAreRefused() {
    let spellings = [
        "[mcp_servers]\nrecordcall = { command = \"/old\" }\n",
        "[mcp_servers]\n\"recordcall\" = { command = \"/old\" }\n",
        "[mcp_servers]\nrecordcall.command = \"/old\"\n",
        "mcp_servers.recordcall.command = \"/old\"\n",
        "mcp_servers = { recordcall = { command = \"/old\" } }\n",
    ]
    for text in spellings {
        #expect(throws: ConfigEditError.invalidFormat, "\(text)") { try CodexConfigEditor.adding(command: helper, to: text) }
    }
}

@Test func codexLookAlikeKeysAreNotRefused() throws {
    let text = "[mcp_servers]\nrecordcall_old = { command = \"/a\" }\n\n[other]\nrecordcall = 1\n# mcp_servers.recordcall.command = \"/x\"\n"
    #expect(try CodexConfigEditor.adding(command: helper, to: text).hasPrefix(text))
}

// MARK: - Leaving the rest of the file as it is

private let claudeHandWritten = """
{
    "zeta": 1.1,
    "preferences": { "ratio": 72.35, "sidebarMode": "chat" },
    "alpha": [1,2,
              3],
    "mcpServers": {
        "whatsapp": { "command": "/usr/local/bin/uv", "args": ["run"] }
    }
}

"""

@Test func claudeAddingLeavesEveryOtherCharacterAlone() throws {
    let added = try ClaudeConfigEditor.adding(command: helper, to: claudeHandWritten)
    #expect(ClaudeConfigEditor.command(in: added) == helper)
    for line in claudeHandWritten.components(separatedBy: "\n").dropLast(4) {
        #expect(added.contains(line + "\n"), "\(line)")
    }
    #expect(added.contains("\"whatsapp\": { \"command\": \"/usr/local/bin/uv\", \"args\": [\"run\"] }"))
    #expect(added.hasPrefix("{\n    \"zeta\": 1.1,\n"))
    #expect(added.hasSuffix("        }\n    }\n}\n"))
    // Our entry follows the file's own indentation.
    #expect(added.contains("\n        \"recordcall\": {\n            \"args\": [],\n            \"command\": \"\(helper)\"\n        }\n    }\n}"))
}

@Test func claudeAddThenRemoveIsIdentity() throws {
    let withoutServers = "{\n  \"preferences\": { \"ratio\": 72.35 },\n  \"zeta\": 1.1\n}\n"
    let compact = #"{"a":1.1,"mcpServers":{"x":{"command":"/x"}}}"#
    let compactWithoutServers = #"{"a":1.1}"#
    let tabs = "{\n\t\"a\": 1,\n\t\"mcpServers\": {\n\t\t\"x\": {\"command\": \"/x\"}\n\t}\n}"
    let windows = "{\r\n  \"a\": 1.1\r\n}\r\n"
    for original in [claudeHandWritten, withoutServers, compact, compactWithoutServers, tabs, windows, "{}", "{ }\n"] {
        let added = try ClaudeConfigEditor.adding(command: helper, to: original)
        #expect(ClaudeConfigEditor.command(in: added) == helper, "\(original)")
        #expect(try ClaudeConfigEditor.removing(from: added) == original, "\(original)")
        // Replacing a stale entry changes nothing else either.
        let stale = try ClaudeConfigEditor.adding(command: "/old/recordcall-mcp", to: original)
        #expect(try ClaudeConfigEditor.adding(command: helper, to: stale) == added, "\(original)")
    }
    #expect(try ClaudeConfigEditor.adding(command: helper, to: windows).contains("\r\n  \"mcpServers\": {\r\n"))
    #expect(!(try ClaudeConfigEditor.adding(command: helper, to: withoutServers).contains("\r")))
}

@Test func claudeRemovingWithoutOurEntryReturnsTheSameText() throws {
    #expect(try ClaudeConfigEditor.removing(from: claudeHandWritten) == claudeHandWritten)
}

@Test func claudeKeyNamedLikeOursElsewhereIsNotTouched() throws {
    let tricky = #"{"note": "see \"mcpServers\" and {\"recordcall\": 1}", "other": {"recordcall": {"command": "/not-ours"}}, "mcpServers": {"x": {"recordcall": 2}}}"#
    #expect(ClaudeConfigEditor.command(in: tricky) == nil)
    let added = try ClaudeConfigEditor.adding(command: helper, to: tricky)
    #expect(ClaudeConfigEditor.command(in: added) == helper)
    #expect(try ClaudeConfigEditor.removing(from: added) == tricky)
}

// MARK: - TOML details

@Test func arrayContinuationLineIsNotATableHeader() throws {
    let text = """
    [mcp_servers.recordcall]
    command = "/old/recordcall-mcp"
    args = [
      "a",
      ["nested"]
    ]
    note = \"\"\"
    [not.a.table]
    \"\"\"

    [mcp_servers.whatsapp]
    command = "/uv"
    args = [
    ["mcp_servers.recordcall"]
    ]

    """
    #expect(CodexConfigEditor.removing(from: text) == """
    [mcp_servers.whatsapp]
    command = "/uv"
    args = [
    ["mcp_servers.recordcall"]
    ]

    """)
}

@Test func removingTheFirstBlockLeavesNoLeadingBlankLine() throws {
    let text = "[mcp_servers.recordcall]\ncommand = \"/old\"\n\n[mcp_servers.whatsapp]\ncommand = \"/uv\"\n"
    #expect(CodexConfigEditor.removing(from: text) == "[mcp_servers.whatsapp]\ncommand = \"/uv\"\n")
}

@Test func windowsLineEndingsAreKept() throws {
    let original = "model = \"gpt-5\"\r\n\r\n[mcp_servers.whatsapp]\r\ncommand = \"/uv\"\r\n"
    let added = try CodexConfigEditor.adding(command: helper, to: original)
    #expect(added == original + "\r\n[mcp_servers.recordcall]\r\ncommand = \"\(helper)\"\r\nargs = []\r\n")
    #expect(CodexConfigEditor.command(in: added) == helper)
    #expect(CodexConfigEditor.removing(from: added) == original)
}

@Test func tomlEscapesAreDecoded() throws {
    let text = "[mcp_servers.recordcall]\ncommand = \"/Users/Jos\\u00E9/a\\tb/\\U0001F600\"\n"
    #expect(CodexConfigEditor.command(in: text) == "/Users/José/a\tb/😀")
}

@Test func controlCharactersInThePathAreEscaped() throws {
    let odd = "/Users/me/a\tb\nc\u{7}/RecordCall.app/Contents/MacOS/recordcall-mcp"
    let added = try CodexConfigEditor.adding(command: odd, to: codexExisting)
    #expect(CodexConfigEditor.command(in: added) == odd)
    #expect(added.components(separatedBy: "\n").count == codexExisting.components(separatedBy: "\n").count + 4)
    #expect(!added.contains("\t"))
    #expect(CodexConfigEditor.removing(from: added) == codexExisting)
    #expect(ClaudeConfigEditor.command(in: try ClaudeConfigEditor.adding(command: odd, to: claudeHandWritten)) == odd)
}

// MARK: - The same editor for the assistants that share Claude's format

@Test func jsonEditorFollowsTheAssistantsKeyAndNamesTheTransport() throws {
    let editor = MCPJSONEditor(serversKey: "servers", declaresType: true)
    let original = "{\n\t\"servers\": {\n\t\t\"herd\": {\n\t\t\t\"type\": \"stdio\",\n\t\t\t\"command\": \"/herd\"\n\t\t}\n\t},\n\t\"mcpServers\": {\"recordcall\": {\"command\": \"/not-this-key\"}}\n}\n"
    #expect(editor.command(in: original) == nil)
    let added = try editor.adding(command: helper, to: original)
    #expect(editor.command(in: added) == helper)
    #expect(added.contains("\n\t\t\"recordcall\": {\n\t\t\t\"args\": [],\n\t\t\t\"command\": \"\(helper)\",\n\t\t\t\"type\": \"stdio\"\n\t\t}\n\t},"))
    #expect(try editor.removing(from: added) == original)
    let fresh = try object(try editor.adding(command: helper, to: nil))
    #expect(((fresh["servers"] as? [String: Any])?["recordcall"] as? [String: Any])?["type"] as? String == "stdio")
    #expect(throws: ConfigEditError.invalidFormat) { try editor.adding(command: helper, to: #"{"servers": []}"#) }
}

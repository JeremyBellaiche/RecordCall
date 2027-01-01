import Foundation
import RecordCallCore

// The MCP server an assistant (Claude, ChatGPT...) launches to read the meetings.
// stdin: one JSON-RPC message per line. stdout: the answers, nothing else.

// Inside RecordCall.app the main bundle is the app, and macOS refuses a suite named after
// the main bundle: `.standard` is then the same domain. Outside the bundle the suite works.
let insideApp = Bundle.main.bundleIdentifier == AppSettings.appBundleID
let defaults = (insideApp ? nil : UserDefaults(suiteName: AppSettings.appBundleID)) ?? .standard
let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
let server = MCPServer(store: MeetingStore(settings: AppSettings(defaults: defaults)), version: version)

while let line = readLine(strippingNewline: true) {
    guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
    if let answer = server.handle(line: line) {
        FileHandle.standardOutput.write(Data((answer + "\n").utf8))
    }
}

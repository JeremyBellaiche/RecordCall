import AppKit
import RecordCallCore
import SwiftUI

/// The AI assistants and whether each one is connected to RecordCall's MCP server.
/// The state is read from the assistants' own files, again each time the app comes back to
/// the front: an assistant may rewrite its configuration when it quits.
@MainActor
final class AssistantsModel: ObservableObject {
    @Published private(set) var states: [Assistant: AssistantState] = [:]
    /// The assistants whose file holds our entry, installed or not.
    @Published private(set) var entries: Set<Assistant> = []
    @Published private(set) var notice = ""
    @Published private(set) var noticeIsError = false
    /// What was just put on the clipboard, for a short confirmation next to its button.
    @Published private(set) var copied: Copied?

    enum Copied {
        case configuration, prompt
    }
    /// Running from a temporary place: a path written now would be dead at the next launch.
    let isTranslocated: Bool

    private let connector: AssistantConnector
    private let helperPath: String
    private var observer: NSObjectProtocol?

    init(connector: AssistantConnector? = nil, helperPath: String? = nil) {
        let helperPath = helperPath ?? Self.bundledHelperPath
        self.helperPath = helperPath
        self.connector = connector ?? Self.systemConnector(helperPath: helperPath)
        isTranslocated = AssistantConnector.isTranslocated(helperPath)
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    /// The connector over the user's real files and installed apps.
    static func systemConnector(helperPath: String? = nil) -> AssistantConnector {
        AssistantConnector(
            home: FileManager.default.homeDirectoryForCurrentUser,
            helperPath: helperPath ?? bundledHelperPath,
            isInstalled: { assistant in
                assistant.bundleIDs.contains { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
            }
        )
    }

    /// The MCP server shipped next to the app's own executable.
    static var bundledHelperPath: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/recordcall-mcp").path
    }

    func state(_ assistant: Assistant) -> AssistantState { states[assistant] ?? .notConnected }

    /// Claude and ChatGPT always; the others only when they are on this Mac, or still hold
    /// our entry.
    var listed: [Assistant] {
        Assistant.allCases.filter { $0.alwaysListed || state($0) != .notInstalled || entries.contains($0) }
    }

    func refresh() {
        var next: [Assistant: AssistantState] = [:]
        for assistant in Assistant.allCases { next[assistant] = connector.state(of: assistant) }
        if next != states { states = next }
        let held = Set(Assistant.allCases.filter { connector.hasEntry($0) })
        if held != entries { entries = held }
    }

    /// The section comes on screen: the messages of an earlier visit are no longer news.
    func sectionAppeared() {
        notice = ""
        noticeIsError = false
        copied = nil
        refresh()
    }

    /// Adds the entry, or repairs one that points to an old place.
    func connect(_ assistant: Assistant) {
        apply(assistant) { try connector.connect(assistant) }
    }

    func disconnect(_ assistant: Assistant) {
        apply(assistant) { try connector.disconnect(assistant) }
    }

    func copyConfiguration() {
        copy(AssistantConfigSnippet.json(command: helperPath), as: .configuration)
    }

    /// A message to paste into the assistant, so that it knows it can read the meetings.
    func copyPrompt() {
        copy(tr("settings.assistants.prompt.text"), as: .prompt)
    }

    private func copy(_ text: String, as item: Copied) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = item
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if self?.copied == item { self?.copied = nil }
        }
    }

    private func apply(_ assistant: Assistant, _ change: () throws -> Void) {
        do {
            try change()
            notice = tr("settings.assistants.restart", assistant.displayName)
            noticeIsError = false
        } catch ConfigEditError.invalidFormat {
            notice = tr("settings.assistants.invalidConfig", assistant.displayName)
            noticeIsError = true
        } catch {
            notice = tr("settings.assistants.writeFailed", assistant.displayName)
            noticeIsError = true
        }
        refresh()
    }
}

/// The "AI assistants" settings section.
struct AssistantsSection: View {
    @ObservedObject var model: AssistantsModel

    var body: some View {
        SettingsGroup(footer: tr("settings.assistants.privacy")) {
            ForEach(Array(model.listed.enumerated()), id: \.element) { index, assistant in
                if index > 0 { SettingsDivider() }
                row(assistant)
            }
            if model.isTranslocated {
                SettingsNote(text: tr("settings.assistants.translocated"), tint: Theme.warning)
            } else if !model.notice.isEmpty {
                SettingsNote(text: model.notice, tint: model.noticeIsError ? Theme.warning : Theme.secondary)
            }
        }
        .onAppear { model.sectionAppeared() }
        SettingsGroup(footer: tr("settings.assistants.prompt.hint")) {
            SettingsRow {
                Text(tr("settings.assistants.prompt.title"))
                Spacer()
                if model.copied == .prompt {
                    Text(tr("settings.assistants.copied")).foregroundStyle(Theme.secondary)
                }
                Button(tr("settings.assistants.prompt.copy")) { model.copyPrompt() }
            }
        }
        SettingsGroup {
            SettingsRow {
                Text(tr("settings.assistants.other"))
                Spacer()
                if model.copied == .configuration {
                    Text(tr("settings.assistants.copied")).foregroundStyle(Theme.secondary)
                }
                Button(tr("settings.assistants.copy")) { model.copyConfiguration() }
                    .disabled(model.isTranslocated)
            }
        }
    }

    private func row(_ assistant: Assistant) -> some View {
        let state = model.state(assistant)
        return SettingsRow(minHeight: 56) {
            Group {
                if let icon = Self.icon(for: assistant) {
                    Image(nsImage: icon).resizable()
                } else {
                    // Used from the command line: no app here, hence no icon to show.
                    Image(systemName: "terminal")
                        .font(.system(size: 17))
                        .foregroundStyle(Theme.secondary)
                }
            }
            .frame(width: 28, height: 28)
            .opacity(state == .notInstalled ? 0.4 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: assistant.displayName)
                Text(Self.label(state))
                    .font(.system(size: 12))
                    .foregroundStyle(state == .needsRepair ? Theme.warning : Theme.muted)
            }
            Spacer(minLength: 12)
            switch state {
            case .notInstalled:
                // Uninstalled, but its file still launches our server.
                if model.entries.contains(assistant) {
                    Button(tr("settings.assistants.remove")) { model.disconnect(assistant) }
                }
            case .notConnected:
                Button(tr("settings.assistants.add", assistant.displayName)) { model.connect(assistant) }
                    .disabled(model.isTranslocated)
            case .needsRepair:
                Button(tr("settings.assistants.remove")) { model.disconnect(assistant) }
                Button(tr("settings.assistants.repair")) { model.connect(assistant) }
                    .disabled(model.isTranslocated)
            case .connected:
                Button(tr("settings.assistants.remove")) { model.disconnect(assistant) }
            }
        }
    }

    private static func label(_ state: AssistantState) -> String {
        switch state {
        case .notInstalled: tr("settings.assistants.notInstalled")
        case .notConnected: tr("settings.assistants.notConnected")
        case .connected: tr("settings.assistants.connected")
        case .needsRepair: tr("settings.assistants.needsRepair")
        }
    }

    private static func icon(for assistant: Assistant) -> NSImage? {
        for bundleID in assistant.bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                return NSWorkspace.shared.icon(forFile: url.path)
            }
        }
        return nil
    }
}

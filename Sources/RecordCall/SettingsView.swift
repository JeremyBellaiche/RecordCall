import AppKit
import RecordCallCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// State shown by the settings window; every change is written to AppSettings right away.
@MainActor
final class SettingsModel: ObservableObject {
    private let settings: AppSettings
    private let store: MeetingStore
    private let engine: WhisperEngine
    private let onIgnoredAppsChanged: () -> Void
    private let onUninstall: () -> Void
    /// Absent when the app does not update itself (local builds).
    let updates: UpdateController?
    /// The AI assistants connected to the meetings.
    let assistants: AssistantsModel
    /// A model download is in progress.
    var isDownloadingModel: Bool { !downloadProgress.isEmpty }

    @Published var folderPath: String
    @Published var usedFallbackFolder: Bool
    @Published var modelID: String { didSet { settings.modelID = modelID } }
    @Published var language: TranscriptionLanguage { didSet { settings.language = language } }
    @Published var webhookURL: String { didSet { settings.webhookURL = webhookURL; webhookStatus = "" } }
    @Published var webhookStatus = ""
    @Published var sendingTest = false
    @Published var ignoredApps: [AudioProcess]
    @Published var downloaded: Set<String> = []
    @Published var downloadProgress: [String: Double] = [:]
    @Published var downloadErrors: [String: String] = [:]
    @Published var launchAtLogin: Bool
    @Published var launchAtLoginError = ""
    @Published var liveSuggestions: Bool
    @Published var liveAvailability: SuggestionAvailability
    @Published var suggestionModel: SuggestionModelChoice {
        didSet {
            settings.suggestionModel = suggestionModel
            refreshLiveAvailability()
        }
    }
    /// Models installed in Ollama; nil while Ollama does not answer.
    @Published var ollamaModels: [String]?
    private let suggestions: SuggestionProvider

    init(settings: AppSettings, store: MeetingStore, engine: WhisperEngine, updates: UpdateController? = nil, suggestions: SuggestionProvider = SuggestionProviders.make(), assistants: AssistantsModel? = nil, onIgnoredAppsChanged: @escaping () -> Void, onUninstall: @escaping () -> Void = {}) {
        self.settings = settings
        self.assistants = assistants ?? AssistantsModel()
        self.suggestions = suggestions
        liveSuggestions = settings.liveSuggestionsEnabled
        suggestionModel = settings.suggestionModel
        liveAvailability = suggestions.availability
        self.updates = updates
        self.store = store
        self.engine = engine
        self.onIgnoredAppsChanged = onIgnoredAppsChanged
        self.onUninstall = onUninstall
        folderPath = settings.meetingsFolder.path
        usedFallbackFolder = store.usedFallbackFolder
        modelID = settings.modelID
        language = settings.language
        webhookURL = settings.webhookURL
        ignoredApps = settings.ignoredApps
        launchAtLogin = SMAppService.mainApp.status == .enabled
        refresh()
    }

    /// Rereads what may have changed outside the window.
    func refresh() {
        folderPath = settings.meetingsFolder.path
        usedFallbackFolder = store.usedFallbackFolder
        ignoredApps = settings.ignoredApps
        downloaded = Set(ModelCatalog.all.filter { engine.isDownloaded($0) }.map(\.id))
        // A selection that is not on disk gives way to a model that is.
        let usable = ModelCatalog.usableID(selected: settings.modelID, downloaded: downloaded)
        if modelID != usable { modelID = usable }
        refreshLiveAvailability()
        Task {
            ollamaModels = await Ollama.models()
            refreshLiveAvailability()
        }
    }

    /// The Ollama models to offer: those installed, plus the chosen one if it has gone missing.
    var ollamaChoices: [String] {
        var names = ollamaModels ?? []
        if case let .ollama(name) = suggestionModel, !names.contains(name) { names.append(name) }
        return names
    }

    private func refreshLiveAvailability() {
        switch suggestionModel {
        case .apple:
            liveAvailability = suggestions.availability
        case let .ollama(name):
            guard let ollamaModels else { return liveAvailability = .ollamaNotRunning }
            liveAvailability = ollamaModels.contains(name) ? .available : .ollamaModelMissing
        }
    }

    /// The live transcript needs the fast Whisper model: turning the mode on fetches it.
    func setLiveSuggestions(_ enabled: Bool) {
        settings.liveSuggestionsEnabled = enabled
        liveSuggestions = enabled
        let model = LiveSession.whisperModel
        // Fetched for the live transcript only: it must not take over the final transcripts.
        if enabled, !downloaded.contains(model.id) { download(model, selecting: false) }
    }

    var webhookIsInvalid: Bool {
        !webhookURL.trimmingCharacters(in: .whitespaces).isEmpty && WebhookURL.validate(webhookURL) == nil
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = tr("settings.choose")
        panel.directoryURL = settings.meetingsFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.meetingsFolder = url
        refresh()
    }

    /// `selecting`: whether this model may become the one used for the final transcripts.
    func download(_ model: TranscriptionModel, selecting: Bool = true) {
        guard downloadProgress[model.id] == nil else { return }
        downloadProgress[model.id] = 0
        downloadErrors[model.id] = nil
        Task {
            do {
                try await engine.download(model) { fraction in
                    Task { @MainActor in
                        if self.downloadProgress[model.id] != nil { self.downloadProgress[model.id] = fraction }
                    }
                }
                // The first model on disk becomes the one in use: nothing else can be picked yet.
                if selecting, let current = ModelCatalog.model(id: modelID), !engine.isDownloaded(current) {
                    modelID = model.id
                }
                downloaded.insert(model.id)
            } catch {
                downloadErrors[model.id] = tr("settings.model.downloadFailed")
            }
            downloadProgress[model.id] = nil
            // An update may have been waiting for the download to finish.
            updates?.activityChanged()
        }
    }

    func sendTestWebhook() {
        guard let url = WebhookURL.validate(webhookURL) else { return }
        sendingTest = true
        webhookStatus = ""
        Task {
            do {
                // A single attempt: here we want an immediate answer, not retries.
                try await WebhookSender(transport: URLSessionTransport(), retryDelays: []).send(.sample(), to: url)
                webhookStatus = tr("settings.webhook.sent")
            } catch let WebhookError.httpStatus(code) {
                webhookStatus = tr("settings.webhook.httpError", code)
            } catch {
                webhookStatus = tr("settings.webhook.unreachable")
            }
            sendingTest = false
        }
    }

    /// Adds the app at this URL (a .app bundle dropped or picked) to the ignored apps.
    func addIgnoredApp(at url: URL) {
        guard url.pathExtension == "app", let bundleID = Bundle(url: url)?.bundleIdentifier,
              !ignoredApps.contains(where: { $0.bundleID == bundleID }) else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        ignoredApps.append(AudioProcess(bundleID: bundleID, name: name))
        settings.ignoredApps = ignoredApps
        onIgnoredAppsChanged()
    }

    func chooseIgnoredApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach(addIgnoredApp(at:))
    }

    func removeIgnoredApp(_ app: AudioProcess) {
        ignoredApps.removeAll { $0 == app }
        settings.ignoredApps = ignoredApps
        onIgnoredAppsChanged()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = ""
        } catch {
            launchAtLoginError = tr("settings.login.error")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Asks for confirmation, then removes the app and everything it left on the Mac.
    func uninstall() {
        onUninstall()
    }
}

/// Settings: the sections on the left, the chosen section on the right.
struct SettingsScreen: View {
    @ObservedObject var library: LibraryModel
    @ObservedObject var model: SettingsModel
    @ObservedObject var permissions: PermissionsModel

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("common.settings"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                ForEach(SettingsSection.allCases, id: \.self) { section in
                    SettingsSectionRow(
                        section: section,
                        selected: library.settingsSection == section,
                        badge: section == .permissions ? permissions.pending.count : 0
                    ) {
                        library.settingsSection = section
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(width: 220)
            .frame(maxHeight: .infinity)
            .glassPanel()
            .focusable()
            .focusEffectDisabled()
            .onMoveCommand { direction in
                let all = SettingsSection.allCases
                guard let index = all.firstIndex(of: library.settingsSection) else { return }
                switch direction {
                case .down: library.settingsSection = all[min(index + 1, all.count - 1)]
                case .up: library.settingsSection = all[max(index - 1, 0)]
                default: break
                }
            }
            Group {
                if library.settingsSection == .permissions {
                    PermissionsView(permissions: permissions, library: library)
                } else {
                    SettingsView(model: model, section: library.settingsSection)
                }
            }
            .buttonStyle(GlassButtonStyle(compact: true))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassPanel()
        }
    }
}

private struct SettingsSectionRow: View {
    let section: SettingsSection
    let selected: Bool
    let badge: Int
    let action: () -> Void
    @StateObject private var hovering = Box(false)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: section.symbol)
                    .font(.system(size: 13))
                    .foregroundStyle(selected ? Theme.ink : Theme.secondary)
                    .frame(width: 20)
                Text(section.title)
                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                    .foregroundStyle(selected ? Theme.ink : Theme.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if badge > 0 {
                    Text(verbatim: "\(badge)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(Circle().fill(Color.orange))
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.ink.opacity(selected ? 0.1 : hovering.value ? 0.05 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering.value = $0 }
    }
}

/// The content of a settings section (other than permissions).
struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    var section = SettingsSection.general

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(section.title).font(.system(size: 20, weight: .semibold))
                    if section == .assistants {
                        Text(tr("settings.assistants.intro"))
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                switch section {
                case .general, .permissions:
                    folder
                    SettingsGroup {
                        SettingsRow {
                            Text(tr("settings.login.toggle"))
                            Spacer()
                            Toggle("", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                                .settingsSwitch()
                        }
                        if !model.launchAtLoginError.isEmpty {
                            SettingsNote(text: model.launchAtLoginError, tint: Theme.warning)
                        }
                    }
                    if let updates = model.updates {
                        UpdatesSection(updates: updates)
                    }
                    SettingsGroup(footer: tr("settings.uninstall.hint")) {
                        SettingsRow {
                            Text(tr("settings.uninstall.label"))
                            Spacer()
                            Button(tr("settings.uninstall.button")) { model.uninstall() }
                        }
                    }
                case .transcription:
                    models
                    language
                case .webhook:
                    webhook
                case .assistants:
                    AssistantsSection(model: model.assistants)
                case .ignoredApps:
                    ignoredApps
                case .beta:
                    beta
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 28)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var folder: some View {
        SettingsGroup(title: tr("common.meetingsFolder")) {
            SettingsRow {
                Image(systemName: "folder").foregroundStyle(Theme.secondary)
                Text(model.folderPath)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer()
                Button(tr("settings.chooseEllipsis")) { model.chooseFolder() }
            }
            if model.usedFallbackFolder {
                SettingsNote(text: tr("settings.folder.fallback", AppSettings.defaultMeetingsFolder.lastPathComponent), tint: Theme.warning)
            }
        }
    }

    /// One model per row: you pick it on the left, you see whether it is on disk on the right.
    /// Only a model on disk can be picked.
    private var models: some View {
        SettingsGroup(title: tr("settings.model.title"), footer: tr("settings.model.hint")) {
            ForEach(Array(ModelCatalog.all.enumerated()), id: \.element.id) { index, item in
                let isDownloaded = model.downloaded.contains(item.id)
                let isSelected = isDownloaded && model.modelID == item.id
                if index > 0 { SettingsDivider() }
                SettingsRow(minHeight: 56) {
                    Button { model.modelID = item.id } label: {
                        HStack(spacing: 12) {
                            Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                                .font(.system(size: 16))
                                .foregroundStyle(isSelected ? Theme.ink : Theme.muted)
                                .opacity(isDownloaded ? 1 : 0.4)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.label)
                                Text(verbatim: "\(item.id) · \(item.approxSize)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.muted)
                            }
                            Spacer(minLength: 12)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .allowsHitTesting(isDownloaded)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    if let progress = model.downloadProgress[item.id] {
                        ProgressView(value: progress).tint(Theme.ink).frame(width: 120)
                        Text(verbatim: progress.formatted(.percent.precision(.fractionLength(0)).locale(L10n.locale)))
                            .monospacedDigit()
                            .foregroundStyle(Theme.secondary)
                    } else if isDownloaded {
                        Label(tr("settings.model.downloaded"), systemImage: "checkmark")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                    } else {
                        if let error = model.downloadErrors[item.id] {
                            Text(error).font(.system(size: 12)).foregroundStyle(Theme.warning)
                        }
                        Button(tr("settings.model.download")) { model.download(item) }
                    }
                }
            }
        }
    }

    private var language: some View {
        SettingsGroup(title: tr("settings.language.title"), footer: tr("settings.language.hint")) {
            SettingsRow {
                Text(tr("settings.language.picker"))
                Spacer()
                Picker(tr("settings.language.picker"), selection: $model.language) {
                    Text(TranscriptionLanguage.auto.displayName).tag(TranscriptionLanguage.auto)
                    Divider()
                    ForEach(TranscriptionLanguage.all, id: \.self) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    private var webhook: some View {
        SettingsGroup(footer: tr("settings.webhook.hint")) {
            SettingsRow {
                Image(systemName: "link").foregroundStyle(Theme.secondary)
                TextField("URL", text: $model.webhookURL, prompt: Text(verbatim: "https://example.com/webhook"))
                    .textFieldStyle(.plain)
                    .labelsHidden()
            }
            if model.webhookIsInvalid {
                SettingsNote(text: tr("settings.webhook.invalid"), tint: Theme.warning)
            }
            SettingsDivider()
            SettingsRow {
                Button(tr("settings.webhook.sendTest")) { model.sendTestWebhook() }
                    .disabled(WebhookURL.validate(model.webhookURL) == nil || model.sendingTest)
                if model.sendingTest { ProgressView().controlSize(.small) }
                Text(model.webhookStatus).foregroundStyle(Theme.secondary)
                Spacer()
            }
        }
    }

    private var ignoredApps: some View {
        IgnoredAppsList(model: model)
    }

    private var beta: some View {
        VStack(alignment: .leading, spacing: 28) {
            liveToggle
            SettingsGroup(footer: tr("settings.live.modelHint")) {
                SettingsRow {
                    Text(tr("settings.live.model"))
                    Spacer()
                    Picker(tr("settings.live.model"), selection: $model.suggestionModel) {
                        Text(verbatim: "Apple Intelligence").tag(SuggestionModelChoice.apple)
                        if !model.ollamaChoices.isEmpty {
                            Divider()
                            ForEach(model.ollamaChoices, id: \.self) { name in
                                Text(verbatim: "Ollama · \(name)").tag(SuggestionModelChoice.ollama(name))
                            }
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if let message = model.liveAvailability.message {
                    SettingsNote(text: message, tint: Theme.warning)
                    if model.liveAvailability == .intelligenceDisabled {
                        SettingsRow {
                            Button(tr("settings.live.openSystemSettings")) {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            Spacer()
                        }
                    }
                }
            }
        }
        .onAppear { model.refresh() }
    }

    private var liveToggle: some View {
        SettingsGroup(footer: tr("settings.live.hint")) {
            SettingsRow {
                Text(tr("settings.live.toggle"))
                Spacer()
                Toggle("", isOn: Binding(get: { model.liveSuggestions }, set: { model.setLiveSuggestions($0) }))
                    .settingsSwitch()
                    // Can always be turned off, even if the model went away since.
                    .disabled(model.liveAvailability != .available && !model.liveSuggestions)
            }
            let liveModel = LiveSession.whisperModel
            if let progress = model.downloadProgress[liveModel.id] {
                SettingsDivider()
                SettingsRow {
                    Text(tr("settings.live.downloading")).foregroundStyle(Theme.secondary)
                    Spacer()
                    ProgressView(value: progress).tint(Theme.ink).frame(width: 120)
                }
            } else if model.liveSuggestions, let error = model.downloadErrors[liveModel.id] {
                SettingsNote(text: error, tint: Theme.warning)
            }
        }
    }
}

/// The ignored apps: drop an app from the Finder anywhere on the list, or pick one.
private struct IgnoredAppsList: View {
    @ObservedObject var model: SettingsModel
    @StateObject private var targeted = Box(false)

    var body: some View {
        SettingsGroup(footer: model.ignoredApps.isEmpty ? tr("settings.ignored.empty") : nil) {
            ForEach(model.ignoredApps, id: \.bundleID) { app in
                SettingsRow {
                    Image(nsImage: Self.icon(for: app))
                        .resizable()
                        .frame(width: 24, height: 24)
                    Text(app.name)
                    Spacer()
                    Button(tr("settings.ignored.remove")) { model.removeIgnoredApp(app) }
                }
                SettingsDivider()
            }
            SettingsRow(minHeight: 56) {
                Image(systemName: "plus.app")
                    .font(.system(size: 16))
                    .foregroundStyle(targeted.value ? Color(nsColor: .systemBlue) : Theme.muted)
                    .frame(width: 24)
                Text(tr("settings.ignored.drop"))
                    .foregroundStyle(targeted.value ? Theme.ink : Theme.secondary)
                Spacer()
                Button(tr("settings.chooseEllipsis")) { model.chooseIgnoredApps() }
            }
            .background(
                UnevenRoundedRectangle(
                    topLeadingRadius: model.ignoredApps.isEmpty ? 12 : 0,
                    bottomLeadingRadius: 12,
                    bottomTrailingRadius: 12,
                    topTrailingRadius: model.ignoredApps.isEmpty ? 12 : 0,
                    style: .continuous
                )
                .fill(Color(nsColor: .systemBlue).opacity(targeted.value ? 0.2 : 0))
            )
        }
        .onDrop(of: [.fileURL], isTargeted: $targeted.value) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { model.addIgnoredApp(at: url) }
                }
            }
            return true
        }
    }

    private static func icon(for app: AudioProcess) -> NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSWorkspace.shared.icon(for: .application)
    }
}

/// Updates: kept apart, to follow the UpdateController's state.
private struct UpdatesSection: View {
    @ObservedObject var updates: UpdateController

    var body: some View {
        SettingsGroup(title: tr("settings.updates.title")) {
            SettingsRow {
                Text(tr("settings.updates.automatic"))
                Spacer()
                Toggle("", isOn: $updates.automatic).settingsSwitch()
            }
            SettingsDivider()
            SettingsRow {
                Text(tr("settings.updates.version", updates.version)).foregroundStyle(Theme.secondary)
                Spacer()
                switch updates.manualAction {
                case .install:
                    Button(tr("settings.updates.install")) { updates.installNow() }
                case .check:
                    Button(tr("settings.updates.check")) { updates.checkNow() }
                case .unavailable:
                    Button(tr("settings.updates.check")) {}.disabled(true)
                }
            }
        }
    }
}

/// A settings group: its title, its rows in a frame, a note underneath.
struct SettingsGroup<Content: View>: View {
    let title: String?
    let footer: String?
    let content: Content

    init(title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                    .padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.ink.opacity(0.04)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.edge))
            if let footer {
                Text(footer)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 4)
            }
        }
    }
}

struct SettingsRow<Content: View>: View {
    let minHeight: CGFloat
    let content: Content

    init(minHeight: CGFloat = 44, @ViewBuilder content: () -> Content) {
        self.minHeight = minHeight
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 12) { content }
            .padding(.horizontal, 16)
            .frame(minHeight: minHeight)
    }
}

struct SettingsDivider: View {
    var body: some View {
        Rectangle().fill(Theme.edge).frame(height: 1).padding(.leading, 16)
    }
}

/// A remark below a row: fallback folder, invalid URL.
struct SettingsNote: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
    }
}

private extension View {
    /// Switch that is blue when on, as in the Mac's Settings.
    func settingsSwitch() -> some View {
        labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Color(nsColor: .systemBlue))
    }
}

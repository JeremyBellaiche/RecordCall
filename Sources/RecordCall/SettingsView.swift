import AppKit
import RecordCallCore
import ServiceManagement
import SwiftUI

/// État affiché par la fenêtre de réglages ; chaque changement est écrit aussitôt dans AppSettings.
@MainActor
final class SettingsModel: ObservableObject {
    private let settings: AppSettings
    private let store: MeetingStore
    private let engine: WhisperEngine
    private let onIgnoredAppsChanged: () -> Void
    /// Absent quand l'app ne se met pas à jour seule (builds locaux).
    let updates: UpdateController?
    /// Un téléchargement de modèle est en cours.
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

    init(settings: AppSettings, store: MeetingStore, engine: WhisperEngine, updates: UpdateController? = nil, onIgnoredAppsChanged: @escaping () -> Void) {
        self.settings = settings
        self.updates = updates
        self.store = store
        self.engine = engine
        self.onIgnoredAppsChanged = onIgnoredAppsChanged
        folderPath = settings.meetingsFolder.path
        usedFallbackFolder = store.usedFallbackFolder
        modelID = settings.modelID
        language = settings.language
        webhookURL = settings.webhookURL
        ignoredApps = settings.ignoredApps
        launchAtLogin = SMAppService.mainApp.status == .enabled
        refresh()
    }

    /// Relit ce qui peut avoir changé hors de la fenêtre.
    func refresh() {
        folderPath = settings.meetingsFolder.path
        usedFallbackFolder = store.usedFallbackFolder
        ignoredApps = settings.ignoredApps
        downloaded = Set(ModelCatalog.all.filter { engine.isDownloaded($0) }.map(\.id))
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

    func download(_ model: TranscriptionModel) {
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
                downloaded.insert(model.id)
            } catch {
                downloadErrors[model.id] = tr("settings.model.downloadFailed")
            }
            downloadProgress[model.id] = nil
            // Une mise à jour attendait peut-être la fin du téléchargement.
            updates?.activityChanged()
        }
    }

    func sendTestWebhook() {
        guard let url = WebhookURL.validate(webhookURL) else { return }
        sendingTest = true
        webhookStatus = ""
        Task {
            do {
                // Un seul essai : ici on veut une réponse immédiate, pas des relances.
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
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section(tr("common.meetingsFolder")) {
                HStack {
                    Text(model.folderPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer()
                    Button(tr("settings.chooseEllipsis")) { model.chooseFolder() }
                }
                if model.usedFallbackFolder {
                    Label(tr("settings.folder.fallback", AppSettings.defaultMeetingsFolder.lastPathComponent), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }

            Section(tr("settings.model.title")) {
                Picker(tr("settings.model.picker"), selection: $model.modelID) {
                    ForEach(ModelCatalog.all) { item in
                        Text(verbatim: "\(item.label) — \(item.id) (\(item.approxSize))").tag(item.id)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()

                ForEach(ModelCatalog.all) { item in
                    HStack {
                        Text(item.id)
                        Spacer()
                        if let progress = model.downloadProgress[item.id] {
                            ProgressView(value: progress).frame(width: 140)
                            Text(verbatim: progress.formatted(.percent.precision(.fractionLength(0)).locale(L10n.locale))).monospacedDigit().foregroundStyle(.secondary)
                        } else if model.downloaded.contains(item.id) {
                            Text(tr("settings.model.downloaded")).foregroundStyle(.secondary)
                        } else {
                            if let error = model.downloadErrors[item.id] {
                                Text(error).foregroundStyle(.red)
                            }
                            Button(tr("settings.model.download")) { model.download(item) }
                        }
                    }
                }
                Text(tr("settings.model.hint"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section(tr("settings.language.title")) {
                Picker(tr("settings.language.picker"), selection: $model.language) {
                    Text(TranscriptionLanguage.auto.displayName).tag(TranscriptionLanguage.auto)
                    Divider()
                    ForEach(TranscriptionLanguage.all, id: \.self) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                Text(tr("settings.language.hint"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section(tr("settings.webhook.title")) {
                TextField("URL", text: $model.webhookURL, prompt: Text(verbatim: "https://example.com/webhook"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                if model.webhookIsInvalid {
                    Text(tr("settings.webhook.invalid")).foregroundStyle(.red)
                }
                HStack {
                    Button(tr("settings.webhook.sendTest")) { model.sendTestWebhook() }
                        .disabled(WebhookURL.validate(model.webhookURL) == nil || model.sendingTest)
                    if model.sendingTest { ProgressView().controlSize(.small) }
                    Text(model.webhookStatus).foregroundStyle(.secondary)
                }
                Text(tr("settings.webhook.hint"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section(tr("settings.ignored.title")) {
                if model.ignoredApps.isEmpty {
                    Text(tr("settings.ignored.empty"))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.ignoredApps, id: \.bundleID) { app in
                        HStack {
                            Text(app.name)
                            Spacer()
                            Button(tr("settings.ignored.remove")) { model.removeIgnoredApp(app) }
                        }
                    }
                }
            }

            Section {
                Toggle(tr("settings.login.toggle"), isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                if !model.launchAtLoginError.isEmpty {
                    Text(model.launchAtLoginError).foregroundStyle(.red)
                }
            }

            if let updates = model.updates {
                UpdatesSection(updates: updates)
            }
        }
        .formStyle(.grouped)
    }
}

/// Mises à jour : à part, pour suivre l'état de l'UpdateController.
private struct UpdatesSection: View {
    @ObservedObject var updates: UpdateController

    var body: some View {
        Section(tr("settings.updates.title")) {
            Toggle(tr("settings.updates.automatic"), isOn: $updates.automatic)
            HStack {
                Text(tr("settings.updates.version", updates.version)).foregroundStyle(.secondary)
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

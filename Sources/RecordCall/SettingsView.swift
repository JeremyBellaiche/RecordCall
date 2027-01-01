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

/// Les réglages : les rubriques à gauche, la rubrique choisie à droite.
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
                    .foregroundStyle(selected ? Color.white : Theme.secondary)
                    .frame(width: 20)
                Text(section.title)
                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                    .foregroundStyle(selected ? Color.white : Theme.secondary)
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
                    .fill(Color.white.opacity(selected ? 0.1 : hovering.value ? 0.05 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering.value = $0 }
    }
}

/// Le contenu d'une rubrique des réglages (hors autorisations).
struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    var section = SettingsSection.general

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text(section.title).font(.system(size: 20, weight: .semibold))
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
                            SettingsNote(text: model.launchAtLoginError, tint: .orange)
                        }
                    }
                    if let updates = model.updates {
                        UpdatesSection(updates: updates)
                    }
                case .transcription:
                    models
                    language
                case .webhook:
                    webhook
                case .ignoredApps:
                    ignoredApps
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
                SettingsNote(text: tr("settings.folder.fallback", AppSettings.defaultMeetingsFolder.lastPathComponent), tint: .orange)
            }
        }
    }

    /// Un modèle par ligne : on le choisit à gauche, on voit s'il est sur le disque à droite.
    private var models: some View {
        SettingsGroup(title: tr("settings.model.title"), footer: tr("settings.model.hint")) {
            ForEach(Array(ModelCatalog.all.enumerated()), id: \.element.id) { index, item in
                if index > 0 { SettingsDivider() }
                SettingsRow(minHeight: 56) {
                    Button { model.modelID = item.id } label: {
                        HStack(spacing: 12) {
                            Image(systemName: model.modelID == item.id ? "largecircle.fill.circle" : "circle")
                                .font(.system(size: 16))
                                .foregroundStyle(model.modelID == item.id ? Color.white : Theme.muted)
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
                    if let progress = model.downloadProgress[item.id] {
                        ProgressView(value: progress).tint(.white).frame(width: 120)
                        Text(verbatim: progress.formatted(.percent.precision(.fractionLength(0)).locale(L10n.locale)))
                            .monospacedDigit()
                            .foregroundStyle(Theme.secondary)
                    } else if model.downloaded.contains(item.id) {
                        Label(tr("settings.model.downloaded"), systemImage: "checkmark")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                    } else {
                        if let error = model.downloadErrors[item.id] {
                            Text(error).font(.system(size: 12)).foregroundStyle(.orange)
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
                SettingsNote(text: tr("settings.webhook.invalid"), tint: .orange)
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
        SettingsGroup(footer: model.ignoredApps.isEmpty ? tr("settings.ignored.empty") : nil) {
            ForEach(Array(model.ignoredApps.enumerated()), id: \.element.bundleID) { index, app in
                if index > 0 { SettingsDivider() }
                SettingsRow {
                    Text(app.name)
                    Spacer()
                    Button(tr("settings.ignored.remove")) { model.removeIgnoredApp(app) }
                }
            }
        }
    }
}

/// Mises à jour : à part, pour suivre l'état de l'UpdateController.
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

/// Un groupe de réglages : son titre, ses lignes dans un cadre, une note dessous.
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
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.04)))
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

/// Une remarque sous une ligne : dossier de repli, URL non valide.
private struct SettingsNote: View {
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
    /// Interrupteur bleu quand il est allumé, comme dans les Réglages du Mac.
    func settingsSwitch() -> some View {
        labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Color(nsColor: .systemBlue))
    }
}

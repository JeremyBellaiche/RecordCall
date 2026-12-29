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

    init(settings: AppSettings, store: MeetingStore, engine: WhisperEngine, onIgnoredAppsChanged: @escaping () -> Void) {
        self.settings = settings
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
        panel.prompt = "Choisir"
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
                downloadErrors[model.id] = "Téléchargement impossible."
            }
            downloadProgress[model.id] = nil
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
                webhookStatus = "Envoyé"
            } catch let WebhookError.httpStatus(code) {
                webhookStatus = "Échec : le serveur a répondu \(code)."
            } catch {
                webhookStatus = "Échec : serveur injoignable."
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
            launchAtLoginError = "Réglage impossible. Placez RecordCall dans le dossier Applications, puis réessayez."
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("Dossier des réunions") {
                HStack {
                    Text(model.folderPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer()
                    Button("Choisir…") { model.chooseFolder() }
                }
                if model.usedFallbackFolder {
                    Label("Dossier inaccessible, les réunions vont dans Documents/Réunions.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }

            Section("Modèle de transcription") {
                Picker("Modèle", selection: $model.modelID) {
                    ForEach(ModelCatalog.all) { item in
                        Text("\(item.label) — \(item.id) (\(item.approxSize))").tag(item.id)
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
                            Text("\(Int(progress * 100)) %").monospacedDigit().foregroundStyle(.secondary)
                        } else if model.downloaded.contains(item.id) {
                            Text("Téléchargé").foregroundStyle(.secondary)
                        } else {
                            if let error = model.downloadErrors[item.id] {
                                Text(error).foregroundStyle(.red)
                            }
                            Button("Télécharger") { model.download(item) }
                        }
                    }
                }
                Text("Un modèle non téléchargé l'est automatiquement à la première transcription qui l'utilise.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Langue") {
                Picker("Langue des réunions", selection: $model.language) {
                    Text("Automatique").tag(TranscriptionLanguage.auto)
                    Text("Français").tag(TranscriptionLanguage.fr)
                    Text("Anglais").tag(TranscriptionLanguage.en)
                }
            }

            Section("Webhook") {
                TextField("URL", text: $model.webhookURL, prompt: Text("https://exemple.fr/webhook"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                if model.webhookIsInvalid {
                    Text("URL non valide (https requis)").foregroundStyle(.red)
                }
                HStack {
                    Button("Envoyer un essai") { model.sendTestWebhook() }
                        .disabled(WebhookURL.validate(model.webhookURL) == nil || model.sendingTest)
                    if model.sendingTest { ProgressView().controlSize(.small) }
                    Text(model.webhookStatus).foregroundStyle(.secondary)
                }
                Text("Laissez vide pour ne rien envoyer. Seul le texte de la transcription est envoyé, jamais l'audio.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Apps ignorées") {
                if model.ignoredApps.isEmpty {
                    Text("Aucune. Le bouton « Toujours ignorer cette app » d'une notification ajoute l'app ici.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.ignoredApps, id: \.bundleID) { app in
                        HStack {
                            Text(app.name)
                            Spacer()
                            Button("Retirer") { model.removeIgnoredApp(app) }
                        }
                    }
                }
            }

            Section {
                Toggle("Lancer RecordCall à l'ouverture de session", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                if !model.launchAtLoginError.isEmpty {
                    Text(model.launchAtLoginError).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 640)
    }
}

@MainActor
final class SettingsWindowController {
    private let model: SettingsModel
    private var window: NSWindow?

    init(settings: AppSettings, store: MeetingStore, engine: WhisperEngine, onIgnoredAppsChanged: @escaping () -> Void) {
        model = SettingsModel(settings: settings, store: store, engine: engine, onIgnoredAppsChanged: onIgnoredAppsChanged)
    }

    func show() {
        model.refresh()
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            window.title = "Réglages de RecordCall"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

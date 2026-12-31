import AVFoundation
import AppKit
import RecordCallAudio
import RecordCallCore
import SwiftUI
import UserNotifications

/// État des autorisations macOS, relu à chaque retour dans l'app.
@MainActor
final class PermissionsModel: ObservableObject {
    @Published private(set) var states: [PermissionKind: PermissionState] = [:]
    @Published private(set) var testingSystemAudio = false
    @Published private(set) var systemAudioTestFailed = false

    private static let systemAudioKey = "systemAudioConfirmed"
    private let store: MeetingStore
    private let defaults: UserDefaults
    private var observer: NSObjectProtocol?

    init(store: MeetingStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    var pending: [PermissionKind] { PermissionChecklist.pending(states) }

    func state(_ kind: PermissionKind) -> PermissionState { states[kind] ?? .unknown }

    func refresh() {
        var next = states
        next[.microphone] = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
        next[.systemAudio] = defaults.bool(forKey: Self.systemAudioKey) ? .granted : .unknown
        next[.meetingsFolder] = (store.meetingsFolderUnreadable || store.usedFallbackFolder) ? .denied : .granted
        if next != states { states = next }

        // UNUserNotificationCenter exige un bundle : indisponible quand le binaire est lancé nu.
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let state: PermissionState = switch settings.authorizationStatus {
            case .authorized, .provisional: .granted
            case .notDetermined: .notAsked
            default: .denied
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.states[.notifications] != state else { return }
                self.states[.notifications] = state
            }
        }
    }

    /// Le dernier enregistrement dit si le son de l'ordinateur passe vraiment.
    func recordSystemAudio(captured: Bool) {
        defaults.set(captured, forKey: Self.systemAudioKey)
        refresh()
    }

    func request(_ kind: PermissionKind) {
        switch kind {
        case .microphone:
            Task {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                refresh()
            }
        case .notifications:
            Task {
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                refresh()
            }
        case .systemAudio:
            testSystemAudio()
        case .meetingsFolder:
            openSystemSettings(for: kind)
        }
    }

    func openSystemSettings(for kind: PermissionKind) {
        let address = switch kind {
        case .microphone: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .systemAudio: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .meetingsFolder: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders"
        case .notifications: "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        }
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }

    /// Capte deux secondes pendant qu'un son système est joué : c'est le seul moyen de
    /// savoir si macOS laisse passer le son de l'ordinateur. Déclenche aussi sa demande d'accès.
    private func testSystemAudio() {
        guard !testingSystemAudio else { return }
        testingSystemAudio = true
        systemAudioTestFailed = false
        Task {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("recordcall-essai-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            var captured = false
            let recorder = Recorder(folder: folder)
            do {
                try await recorder.start()
                for _ in 0..<4 {
                    NSSound(named: "Tink")?.play()
                    try? await Task.sleep(for: .milliseconds(500))
                }
                captured = try await !recorder.stop().systemSilent
            } catch {
                NSLog("RecordCall : essai du son de l'ordinateur impossible : %@", String(describing: error))
            }
            testingSystemAudio = false
            systemAudioTestFailed = !captured
            recordSystemAudio(captured: captured)
        }
    }
}

extension PermissionKind {
    var title: String {
        switch self {
        case .microphone: "Microphone"
        case .systemAudio: "Son de l'ordinateur"
        case .meetingsFolder: "Dossier des réunions"
        case .notifications: "Notifications"
        }
    }

    var reason: String {
        switch self {
        case .microphone: "Pour enregistrer votre voix."
        case .systemAudio: "Pour enregistrer les autres participants."
        case .meetingsFolder: "Pour ranger l'audio et les transcriptions."
        case .notifications: "Pour vous prévenir quand une transcription est prête. Facultatif."
        }
    }

    var symbol: String {
        switch self {
        case .microphone: "mic"
        case .systemAudio: "speaker.wave.2"
        case .meetingsFolder: "folder"
        case .notifications: "bell"
        }
    }
}

/// Mini-parcours d'accueil : une ligne par autorisation, avec son état et le bouton qui la règle.
struct PermissionsView: View {
    @ObservedObject var permissions: PermissionsModel
    @ObservedObject var library: LibraryModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(permissions.pending.isEmpty ? "Tout est prêt" : "Quelques autorisations à régler")
                        .font(.title2.weight(.semibold))
                    Text(permissions.pending.isEmpty
                        ? "RecordCall a tout ce qu'il faut pour enregistrer et transcrire vos réunions."
                        : "macOS demande votre accord pour chacun de ces accès. Rien n'est envoyé hors de votre Mac.")
                        .foregroundStyle(.secondary)
                }
                VStack(spacing: 0) {
                    ForEach(Array(PermissionKind.allCases.enumerated()), id: \.element) { index, kind in
                        if index > 0 { Divider().padding(.leading, 50) }
                        row(kind)
                    }
                }
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
            }
            .padding(24)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { permissions.refresh() }
    }

    private func row(_ kind: PermissionKind) -> some View {
        let state = permissions.state(kind)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: kind.symbol)
                .font(.system(size: 18))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 24)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(kind.title).fontWeight(.medium)
                    badge(kind, state)
                }
                Text(kind.reason).font(.callout).foregroundStyle(.secondary)
                if let hint = hint(kind, state) {
                    Text(hint).font(.callout).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 12)
            action(kind, state)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    @ViewBuilder private func badge(_ kind: PermissionKind, _ state: PermissionState) -> some View {
        switch state {
        case .granted:
            Label("Autorisé", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.callout)
        case .denied:
            Label("Refusé", systemImage: "xmark.circle.fill")
                .foregroundStyle(PermissionChecklist.needsAttention(kind, state) ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .font(.callout)
        case .notAsked:
            Label("À autoriser", systemImage: "circle.dashed").foregroundStyle(.orange).font(.callout)
        case .unknown:
            Label("À vérifier", systemImage: "questionmark.circle")
                .foregroundStyle(PermissionChecklist.needsAttention(kind, state) ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .font(.callout)
        }
    }

    private func hint(_ kind: PermissionKind, _ state: PermissionState) -> String? {
        switch (kind, state) {
        case (.systemAudio, .unknown) where permissions.systemAudioTestFailed:
            "Rien n'a été capté. Si macOS vient de vous demander l'accès, acceptez puis relancez l'essai. Sinon, montez le volume ou autorisez RecordCall dans Réglages Système."
        case (.systemAudio, .unknown):
            "macOS ne dit pas si cet accès est accordé : un essai de deux secondes joue un son et vérifie qu'il est capté."
        case (.meetingsFolder, .denied):
            "RecordCall ne peut pas lire ou écrire dans ce dossier. Autorisez-le dans Fichiers et dossiers, ou choisissez un autre dossier dans Réglages."
        case (.microphone, .denied):
            "Activez RecordCall dans la liste Microphone des Réglages Système."
        default:
            nil
        }
    }

    @ViewBuilder private func action(_ kind: PermissionKind, _ state: PermissionState) -> some View {
        switch (kind, state) {
        case (_, .granted):
            EmptyView()
        case (.systemAudio, _):
            VStack(alignment: .trailing, spacing: 6) {
                if permissions.testingSystemAudio {
                    ProgressView().controlSize(.small)
                } else {
                    Button(permissions.systemAudioTestFailed ? "Refaire l'essai" : "Faire l'essai") { permissions.request(kind) }
                        .disabled(isRecording)
                }
                if permissions.systemAudioTestFailed {
                    Button("Ouvrir les Réglages") { permissions.openSystemSettings(for: kind) }
                }
            }
        case (_, .notAsked):
            Button("Autoriser") { permissions.request(kind) }
        default:
            Button("Ouvrir les Réglages") { permissions.openSystemSettings(for: kind) }
        }
    }

    private var isRecording: Bool {
        if case .recording = library.state { return true }
        return false
    }
}

import AVFoundation
import AppKit
import RecordCallAudio
import RecordCallCore
import SwiftUI
import UserNotifications

/// State of the macOS permissions, reread each time the app comes back to the front.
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

        // UNUserNotificationCenter requires a bundle: unavailable when the binary is run bare.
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

    /// The last recording tells whether the computer's sound really gets through.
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

    /// Captures two seconds while a system sound is played: it is the only way to
    /// know whether macOS lets the computer's sound through. Also triggers its access request.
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
        case .microphone: tr("permission.microphone.title")
        case .systemAudio: tr("permission.systemAudio.title")
        case .meetingsFolder: tr("common.meetingsFolder")
        case .notifications: tr("permission.notifications.title")
        }
    }

    var reason: String {
        switch self {
        case .microphone: tr("permission.microphone.reason")
        case .systemAudio: tr("permission.systemAudio.reason")
        case .meetingsFolder: tr("permission.meetingsFolder.reason")
        case .notifications: tr("permission.notifications.reason")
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

/// Mini onboarding: one row per permission, with its state and the button that sets it up.
struct PermissionsView: View {
    @ObservedObject var permissions: PermissionsModel
    @ObservedObject var library: LibraryModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(permissions.pending.isEmpty ? tr("permissions.ready.title") : tr("permissions.pending.title"))
                        .font(.system(size: 20, weight: .semibold))
                    Text(permissions.pending.isEmpty
                        ? tr("permissions.ready.detail")
                        : tr("permissions.pending.detail"))
                        .foregroundStyle(Theme.secondary)
                }
                VStack(spacing: 0) {
                    ForEach(Array(PermissionKind.allCases.enumerated()), id: \.element) { index, kind in
                        if index > 0 { Rectangle().fill(Theme.edge).frame(height: 1).padding(.leading, 54) }
                        row(kind)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.ink.opacity(0.04)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.edge))
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 28)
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
                    Text(hint).font(.callout).foregroundStyle(Theme.warning)
                }
            }
            Spacer(minLength: 12)
            action(kind, state)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder private func badge(_ kind: PermissionKind, _ state: PermissionState) -> some View {
        switch state {
        case .granted:
            Label(tr("badge.granted"), systemImage: "checkmark.circle.fill").foregroundStyle(Theme.positive).font(.callout)
        case .denied:
            Label(tr("badge.denied"), systemImage: "xmark.circle.fill")
                .foregroundStyle(PermissionChecklist.needsAttention(kind, state) ? AnyShapeStyle(Theme.warning) : AnyShapeStyle(.secondary))
                .font(.callout)
        case .notAsked:
            Label(tr("badge.toAllow"), systemImage: "circle.dashed").foregroundStyle(Theme.warning).font(.callout)
        case .unknown:
            Label(tr("badge.toCheck"), systemImage: "questionmark.circle")
                .foregroundStyle(PermissionChecklist.needsAttention(kind, state) ? AnyShapeStyle(Theme.warning) : AnyShapeStyle(.secondary))
                .font(.callout)
        }
    }

    private func hint(_ kind: PermissionKind, _ state: PermissionState) -> String? {
        switch (kind, state) {
        case (.systemAudio, .unknown) where permissions.systemAudioTestFailed:
            tr("hint.systemTestFailed")
        case (.systemAudio, .unknown):
            tr("hint.systemTest")
        case (.meetingsFolder, .denied):
            tr("hint.folder")
        case (.microphone, .denied):
            tr("hint.mic")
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
                    Button(permissions.systemAudioTestFailed ? tr("action.rerunTest") : tr("action.runTest")) { permissions.request(kind) }
                        .disabled(isRecording)
                }
                if permissions.systemAudioTestFailed {
                    Button(tr("action.openSettings")) { permissions.openSystemSettings(for: kind) }
                }
            }
        case (_, .notAsked):
            Button(tr("action.allow")) { permissions.request(kind) }
        default:
            Button(tr("action.openSettings")) { permissions.openSystemSettings(for: kind) }
        }
    }

    private var isRecording: Bool {
        if case .recording = library.state { return true }
        return false
    }
}

import AppKit
import RecordCallCore
import SwiftUI

/// Floating panel shown during a recording (beta): the last lines of the live
/// transcript and the suggested replies. It does not take focus from the call,
/// and asks the system to leave it out of screen sharing and screen recordings.
@MainActor
final class LivePanel {
    static let size = NSSize(width: 360, height: 300)
    private let model: LiveModel
    private var panel: NSPanel?

    init(model: LiveModel) {
        self.model = model
    }

    func show() {
        if let panel {
            panel.orderFrontRegardless()
            return
        }
        let view = LivePanelView(model: model) { [weak self] in self?.panel?.orderOut(nil) }
        let hosting = NSHostingView(rootView: view)
        hosting.setFrameSize(Self.size)

        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        // What is suggested to "me" is not for the others to see. Recent capture APIs
        // ignore this when the whole screen is shared: hence the shortcut that hides the panel.
        panel.sharingType = .none
        panel.contentView = hosting

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: area.maxX - Self.size.width - 16, y: area.maxY - Self.size.height - 16))
        }
        // Where the user last left it, if anywhere.
        panel.setFrameUsingName("LivePanel")
        panel.setFrameAutosaveName("LivePanel")
        panel.orderFrontRegardless()
        self.panel = panel
    }

    /// The shortcut: out of sight before sharing the screen, back afterwards.
    func toggle() {
        if let panel, panel.isVisible { panel.orderOut(nil) } else { show() }
    }

    /// End of the recording.
    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

struct LivePanelView: View {
    @ObservedObject var model: LiveModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Circle().fill(Theme.record).frame(width: 8, height: 8)
                Text(tr("live.panel.title")).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
                Spacer()
                Text(verbatim: GlobalHotKey.livePanelLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                    .help(tr("live.panel.shortcutHelp"))
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.muted)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 6)

            transcript
            Rectangle().fill(Theme.edge).frame(height: 1)
            bottom
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: LivePanel.size.width, height: LivePanel.size.height)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.edge))
    }

    private var transcript: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if model.lines.isEmpty, model.status == .ok {
                    Text(tr("live.panel.listening")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
                ForEach(model.lines.suffix(12)) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(line.speaker == .me ? tr("speaker.me") : tr("speaker.others"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(line.speaker == .me ? Theme.muted : Theme.secondary)
                            .frame(width: 46, alignment: .leading)
                        Text(line.text)
                            .font(.system(size: 12))
                            .foregroundStyle(line.speaker == .me ? Theme.muted : Theme.ink.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.bottom)
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private var bottom: some View {
        if let message = model.status.message {
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        } else if model.replies.isEmpty {
            // Keeps the panel from jumping when the first replies come in.
            Color.clear.frame(height: 14)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(model.replies, id: \.self) { reply in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "arrow.turn.down.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.muted)
                        Text(reply)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
            .opacity(model.repliesStale ? 0.35 : 1)
            .animation(.easeOut(duration: 0.2), value: model.repliesStale)
        }
    }
}

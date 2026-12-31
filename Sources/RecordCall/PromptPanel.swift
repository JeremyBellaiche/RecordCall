import AppKit
import RecordCallCore
import SwiftUI

/// Petite fenêtre flottante « Réunion détectée » : ne dépend ni des notifications
/// système ni du mode Concentration, et ne prend pas le focus de l'app d'appel.
@MainActor
final class PromptPanel {
    var onAction: ((PromptAction) -> Void)?
    private var panel: NSPanel?

    func show(for process: AudioProcess) {
        hide()
        let view = PromptView(appName: process.name) { [weak self] action in
            self?.hide()
            self?.onAction?(action)
        }
        let hosting = NSHostingView(rootView: view)
        hosting.setFrameSize(hosting.fittingSize)

        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.contentView = hosting

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(
                x: area.maxX - panel.frame.width - 16,
                y: area.maxY - panel.frame.height - 16
            ))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct PromptView: View {
    let appName: String
    let onAction: (PromptAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                RecordOrb(mood: .alert, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("prompt.title")).font(.headline)
                    Text(tr("prompt.body", appName))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            HStack(spacing: 8) {
                Button(tr("action.record")) { onAction(.record) }
                    .buttonStyle(GlassButtonStyle(kind: .record))
                    .keyboardShortcut(.defaultAction)
                Button(tr("action.ignore")) { onAction(.ignore) }
                    .buttonStyle(GlassButtonStyle())
                Spacer(minLength: 0)
                Menu {
                    Button(tr("action.alwaysIgnoreNamed", appName)) { onAction(.alwaysIgnore) }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
        .padding(16)
        .frame(width: 320)
        .background(
            LinearGradient(colors: [Color(white: 0.27), Color(white: 0.14)], startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.edge))
        .environment(\.colorScheme, .dark)
    }
}

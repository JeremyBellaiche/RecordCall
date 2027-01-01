import AppKit
import Carbon.HIToolbox

/// A keyboard shortcut that works while another app is in front (the call),
/// without asking for the Accessibility permission.
@MainActor
final class GlobalHotKey {
    /// Control-Option-L: hides or shows the live panel.
    static let livePanelLabel = "⌃⌥L"

    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(keyCode: Int = kVK_ANSI_L, modifiers: Int = controlKey | optionKey, action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return noErr }
            let shortcut = Unmanaged<GlobalHotKey>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { shortcut.action() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        // "RCLV": any four letters, they only tell our shortcuts apart.
        let id = EventHotKeyID(signature: 0x5243_4C56, id: 1)
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &hotKey)
        if status != noErr { NSLog("RecordCall : raccourci du direct indisponible (%d)", status) }
    }

    /// Before letting go of the object: the system must stop calling into it.
    func invalidate() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }
}

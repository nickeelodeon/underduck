import AppKit
import Carbon.HIToolbox

/// Register only the requested chord. No keyboard monitoring or Accessibility permission.
@MainActor final class MixerShortcut {
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private static let signature: UInt32 = 0x55444B31

    func enable(_ on: Bool) -> Bool {
        if !on {
            if let key { UnregisterEventHotKey(key) }
            key = nil
            return true
        }
        if key != nil { return true }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                guard let event, GetEventParameter(event, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                    id.signature == MixerShortcut.signature, id.id == 1 else { return OSStatus(eventNotHandledErr) }
                DispatchQueue.main.async { MixerShortcut.togglePanel() }
                return noErr
            }, 1, &spec, nil, &handler)
            guard result == noErr else { return false }
        }
        return RegisterEventHotKey(UInt32(kVK_ANSI_U), UInt32(cmdKey | optionKey),
            EventHotKeyID(signature: Self.signature, id: 1), GetApplicationEventTarget(), 0, &key) == noErr
    }

    private static func togglePanel() {
        // MenuBarExtra owns the status item. Activate its button just like a mouse click.
        func button(in view: NSView) -> NSStatusBarButton? {
            if let button = view as? NSStatusBarButton { return button }
            for child in view.subviews { if let found = button(in: child) { return found } }
            return nil
        }
        for window in NSApp.windows where window.level == .statusBar {
            if let content = window.contentView, let duck = button(in: content) {
                duck.performClick(nil)
                return
            }
        }
    }
}

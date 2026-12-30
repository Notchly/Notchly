import AppKit
import Carbon.HIToolbox

/// The dedicated shortcut works independently of Accessibility and the hold gesture.
@MainActor
final class ClipboardShortcut {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void
    private static let keyID = EventHotKeyID(signature: 0x4E544348, id: 1) // NTCH

    init(action: @escaping () -> Void) {
        self.action = action
    }

    func register() -> Bool {
        guard hotKey == nil else { return true }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let target = GetApplicationEventTarget()
        let status = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard result == noErr, key.signature == ClipboardShortcut.keyID.signature,
                  key.id == ClipboardShortcut.keyID.id else { return OSStatus(eventNotHandledErr) }
            // Carbon delivers application events on the main thread.
            MainActor.assumeIsolated {
                Unmanaged<ClipboardShortcut>.fromOpaque(context).takeUnretainedValue().action()
            }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return false }
        let result = RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(controlKey | optionKey),
                                         Self.keyID, target, 0, &hotKey)
        if result != noErr { unregister() }
        return result == noErr
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }

    isolated deinit { unregister() }
}

import AppKit
import ApplicationServices
import Carbon.HIToolbox

@MainActor
enum ClipboardPaste {
    nonisolated static let eventTag: Int64 = 0x4E54_4348_5041_5354 // NTCHPAST
    private(set) static var keyCode: CGKeyCode? = CGKeyCode(kVK_ANSI_V)
    private(set) static var copyKeyCode: CGKeyCode? = CGKeyCode(kVK_ANSI_C)

    // Resolve the shortcut from layout metadata, including Dvorak's Command layer.
    // Never translate keys typed by the user.
    static func refreshLayout() {
        let current = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
        let ascii = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
        keyCode = commandKey("v", in: current) ?? commandKey("v", in: ascii)
        copyKeyCode = commandKey("c", in: current) ?? commandKey("c", in: ascii)
    }

    private static func commandKey(_ letter: Unicode.Scalar, in source: TISInputSource?) -> CGKeyCode? {
        guard let source, let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue()
        defer { withExtendedLifetime(data) {} }
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        let upper = letter.properties.uppercaseMapping.utf16.first
        let keyboard = UInt32(LMGetKbdType())
        for key in 0...CGKeyCode(50) {
            var dead: UInt32 = 0
            var length = 0
            var character: UniChar = 0
            let result = UCKeyTranslate(layout, key, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8),
                                        keyboard, OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead,
                                        1, &length, &character)
            if result == noErr, length == 1, character == letter.value || character == upper { return key }
        }
        return nil
    }

    static var available: Bool {
        AXIsProcessTrusted() && CGPreflightPostEventAccess()
    }

    static func events(for key: CGKeyCode) -> (down: CGEvent, up: CGEvent)? {
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return nil }

        for event in [down, up] {
            event.flags = .maskCommand
            event.setIntegerValueField(.eventSourceUserData, value: eventTag)
        }

        return (down, up)
    }

    static func send(to pid: pid_t) {
        // Target the original app explicitly so a focus change cannot redirect the paste.
        guard let key = keyCode, pid > 1, pid != getpid(), available, !IsSecureEventInputEnabled(),
              let pair = events(for: key), !isScreenLocked(), let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier == pid, app.isActive, !app.isTerminated else { return }
        pair.down.postToPid(pid)
        pair.up.postToPid(pid)
    }
}

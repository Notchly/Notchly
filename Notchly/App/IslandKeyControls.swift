import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Delay only plain Command-V until the first release or the hold threshold.
/// Keep eating V repeats after a hold so the newly opened panel never receives them.
@MainActor
final class PasteHold {
    private static let threshold: UInt64 = 350_000_000 // CGEvent timestamps are nanoseconds.
    private let destination: () -> pid_t?
    private let open: () -> Void
    private var timer: Task<Void, Never>?
    private var pending: (pid: pid_t, down: CGEvent)?
    private var heldKey: Int64?
    private var deliveredDown = false

    init(destination: @escaping () -> pid_t?, open: @escaping () -> Void) {
        self.destination = destination
        self.open = open
    }

    func handle(_ type: CGEventType, event: CGEvent, replay: (CGEvent) -> Void) -> Bool {
        guard event.getIntegerValueField(.eventSourceUserData) != ClipboardPaste.eventTag else { return false }
        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            // A click can change the insertion point without switching apps.
            cancelPending()
            return false
        }
        let chord = event.flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn])
        if type == .flagsChanged {
            if pending != nil && chord != .maskCommand { finish(at: event.timestamp, replay: replay) }
            return false
        }
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .keyUp {
            guard key == heldKey else { return false }
            finish(at: event.timestamp, replay: replay)
            let consume = !deliveredDown
            reset()
            return consume
        }
        guard type == .keyDown else { return false }
        if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return key == heldKey }
        if pending != nil {
            // Deliver a quick paste before an overlapping shortcut or keystroke.
            finish(at: event.timestamp, replay: replay)
        }
        guard chord == .maskCommand, let pasteKey = ClipboardPaste.keyCode, key == Int64(pasteKey),
              let pid = destination(), let down = event.copy() else { return false }
        reset()
        heldKey = key
        pending = (pid, down)
        timer = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: Self.threshold) } catch { return }
            guard !Task.isCancelled else { return }
            self?.showHistory()
        }
        return true
    }

    private func finish(at release: CGEventTimestamp, replay: (CGEvent) -> Void) {
        guard let press = pending else { return }
        let start = press.down.timestamp
        if release >= start && release - start >= Self.threshold {
            showHistory()
        } else {
            cancelPending()
            guard destination() == press.pid else { return }
            deliveredDown = true
            replay(press.down)
        }
    }

    private func showHistory() {
        guard let press = pending else { return }
        cancelPending()
        if destination() == press.pid { open() }
    }

    private func cancelPending() {
        timer?.cancel()
        timer = nil
        pending = nil
    }

    func reset() {
        cancelPending()
        heldKey = nil
        deliveredDown = false
    }
}

/// System-defined auxiliary controls encode a key and state in data1.
/// Only suppress a press if its device accepted the change.
struct MediaKeyHandler {
    private var handled = Set<Int>()

    mutating func handle(data: Int, modifiers: NSEvent.ModifierFlags, apply: (Int, Float) -> Bool) -> Bool {
        let key = (data >> 16) & 0xFFFF
        let state = (data >> 8) & 0xFF
        if state == 0x0B { return handled.remove(key) != nil }
        guard state == 0x0A, [0, 1, 2, 3, 7].contains(key) else { return false }
        let repeated = data & 1 != 0
        if repeated {
            guard handled.contains(key) else { return false }
            if key == 7 { return true } // One mute toggle per press.
        }
        handled.remove(key)
        let flags = modifiers.intersection([.command, .control, .shift, .option])
        guard flags.isEmpty || (flags == [.option, .shift] && key != 7),
              apply(key, flags.isEmpty ? 1 / 16 : 1 / 64) else { return false }
        handled.insert(key)
        return true
    }
}

/// One session tap, registered only for the enabled controls while unlocked.
/// No typed text is requested. The ordinary Carbon shortcut works without this tap.
@MainActor
final class IslandKeyControls {
    private let hold: PasteHold
    private let apply: (Int, Float) -> Bool
    private let statusChanged: (SettingsManager.MediaKeyStatus) -> Void
    private var media = MediaKeyHandler()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var mask: CGEventMask = 0

    init(hold: PasteHold, apply: @escaping (Int, Float) -> Bool,
         statusChanged: @escaping (SettingsManager.MediaKeyStatus) -> Void) {
        self.hold = hold
        self.apply = apply
        self.statusChanged = statusChanged
    }

    func configure(paste: Bool, mediaKeys: Bool) {
        let trusted = (paste || mediaKeys) && AXIsProcessTrusted()
        defer { reportStatus(mediaKeys: mediaKeys, trusted: trusted) }
        guard trusted else { stop(); return }
        var events: CGEventMask = mediaKeys ? 1 << NSEvent.EventType.systemDefined.rawValue : 0
        if paste && ClipboardPaste.available {
            for type in [CGEventType.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown] {
                events |= 1 << type.rawValue
            }
        }
        if mask == events, isEnabled { return }
        stop()
        guard events != 0,
              let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: events, callback: { proxy, type, event, context in
                    guard let context else { return Unmanaged.passUnretained(event) }
                    // Installed on the main run loop only.
                    let consumed = MainActor.assumeIsolated {
                        let owner = Unmanaged<IslandKeyControls>.fromOpaque(context).takeUnretainedValue()
                        return owner.handle(type, event: event, proxy: proxy)
                    }
                    return consumed ? nil : Unmanaged.passUnretained(event)
                }, userInfo: Unmanaged.passUnretained(self).toOpaque()
              ) else { return }
        guard let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            CFMachPortInvalidate(tap)
            return
        }
        self.tap = tap
        self.source = source
        mask = events
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private var isEnabled: Bool {
        guard let tap else { return false }
        return CFMachPortIsValid(tap) && CGEvent.tapIsEnabled(tap: tap)
    }

    private func reportStatus(mediaKeys: Bool, trusted: Bool) {
        statusChanged(.init(requested: mediaKeys, trusted: trusted, filterEnabled: isEnabled))
    }

    private func handle(_ type: CGEventType, event: CGEvent, proxy: CGEventTapProxy) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            hold.reset()
            media = MediaKeyHandler()
            let trusted = AXIsProcessTrusted()
            if type == .tapDisabledByTimeout, let tap, trusted {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            reportStatus(mediaKeys: mask & (1 << NSEvent.EventType.systemDefined.rawValue) != 0, trusted: trusted)
            return false
        }
        guard type.rawValue == NSEvent.EventType.systemDefined.rawValue else {
            // Replay the original down *before* this event. Keep system routing and
            // the physical key-up, including when a nonactivating panel has focus.
            return hold.handle(type, event: event) { $0.tapPostEvent(proxy) }
        }
        guard let key = NSEvent(cgEvent: event), key.subtype.rawValue == 8 else { return false }
        return media.handle(data: key.data1, modifiers: key.modifierFlags, apply: apply)
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
        mask = 0
        hold.reset()
        media = MediaKeyHandler()
    }

    isolated deinit { stop() }
}

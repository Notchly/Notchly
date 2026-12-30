import AppKit
import Carbon.HIToolbox
import Combine

@MainActor
func testIslandKeyControls() async throws {
    // Feed the state machine in-process. No event tap, keyboard posting or hardware access.
    var target: pid_t? = 111
    var pastes = [CGEventTimestamp]()
    var opens = 0
    let hold = PasteHold(destination: { target }, open: { opens += 1 })
    func press(_ type: CGEventType, _ time: UInt64, flags: CGEventFlags = .maskCommand,
               key: Int = kVK_ANSI_V, repeated: Bool = false, tagged: Bool = false) -> Bool {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: type == .keyDown)!
        event.flags = flags
        event.timestamp = time * 1_000_000
        if repeated { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        if tagged { event.setIntegerValueField(.eventSourceUserData, value: ClipboardPaste.eventTag) }
        return hold.handle(type, event: event) { original in
            precondition(original.type == .keyDown && original.flags == .maskCommand)
            pastes.append(original.timestamp)
        }
    }

    precondition(!press(.keyDown, 0, flags: []))
    precondition(!press(.keyDown, 0, key: kVK_ANSI_C))
    precondition(!press(.keyDown, 0, flags: [.maskCommand, .maskShift]))
    precondition(!press(.keyDown, 0, flags: [.maskCommand, .maskAlternate]))
    precondition(!press(.keyDown, 0, flags: [.maskCommand, .maskControl]))
    precondition(!press(.keyDown, 0, tagged: true))
    let pair = ClipboardPaste.events(for: CGKeyCode(kVK_ANSI_V))!
    precondition(pair.down.type == .keyDown && pair.up.type == .keyUp)
    for event in [pair.down, pair.up] {
        precondition(event.flags == .maskCommand)
        precondition(event.getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_V)
        precondition(event.getIntegerValueField(.eventSourceUserData) == ClipboardPaste.eventTag)
        precondition(!hold.handle(event.type, event: event) { _ in preconditionFailure("Replayed generated paste") })
    }
    precondition(!press(.keyDown, 0, repeated: true))
    precondition(press(.keyDown, 0) && pastes.isEmpty)
    precondition(!press(.keyUp, 105))
    precondition(pastes == [0] && opens == 0)
    precondition(press(.keyDown, 150))
    precondition(!press(.flagsChanged, 180, flags: [], key: kVK_Command))
    precondition(press(.keyDown, 200, flags: [], repeated: true))
    precondition(!press(.keyUp, 201, flags: []))
    precondition(pastes == [0, 150_000_000] && opens == 0)

    precondition(press(.keyDown, 300))
    precondition(press(.keyUp, 650))
    precondition(pastes.count == 2 && opens == 1)
    precondition(press(.keyDown, 700))
    try await Task.sleep(for: .milliseconds(420))
    precondition(opens == 2 && pastes.count == 2)
    precondition(press(.keyDown, 1150, repeated: true))
    precondition(press(.keyUp, 1200))
    precondition(opens == 2 && pastes.count == 2)

    precondition(press(.keyDown, 1300))
    target = 222
    precondition(press(.keyUp, 1320))
    precondition(press(.keyDown, 1400))
    target = nil
    precondition(press(.keyUp, 1800))
    precondition(!press(.keyDown, 1900))
    target = 333
    precondition(press(.keyDown, 2000))
    hold.reset()
    precondition(!press(.keyUp, 2100))
    precondition(opens == 2 && pastes.count == 2)
    precondition(press(.keyDown, 2200))
    precondition(!press(.keyDown, 2250, key: kVK_ANSI_Z))
    precondition(pastes.last == 2_200_000_000 && !press(.keyUp, 2300))
    precondition(press(.keyDown, 2400))
    precondition(!press(.leftMouseDown, 2410))
    precondition(press(.keyUp, 2450) && pastes.count == 3 && opens == 2)
    print("Command-V tap, hold, repeats, modifier order, synthetic bypass and focus checks passed.")

    var media = MediaKeyHandler()
    var writes = [(Int, Float)]()
    func key(_ code: Int, _ state: Int = 0x0A00, flags: NSEvent.ModifierFlags = [], success: Bool = true) -> Bool {
        media.handle(data: (code << 16) | state, modifiers: flags) {
            writes.append(($0, $1))
            return success
        }
    }
    precondition(!key(16) && !key(4) && !key(0, 0x0B00) && !key(1, 0x0A01))
    precondition(!key(0, flags: .option) && !key(2, flags: .control) && !key(1, flags: .shift))
    precondition(!key(3, flags: .command) && !key(7, flags: [.option, .shift]))
    precondition(writes.isEmpty)
    for code in [0, 1, 2, 3] {
        precondition(key(code) && writes.last!.0 == code && writes.last!.1 == 1.0 / 16)
        precondition(key(code, 0x0A01, flags: [.option, .shift]) && writes.last!.1 == 1.0 / 64)
        precondition(key(code, 0x0B00) && !key(code, 0x0B00))
    }
    precondition(key(7) && key(7, 0x0A01) && key(7, 0x0B00))
    precondition(writes.count == 9)
    precondition(!key(1, success: false) && !key(1, 0x0A01) && !key(1, 0x0B00))
    precondition(key(2) && !key(2, 0x0A01, success: false) && !key(2, 0x0B00))
    print("Volume, mute, brightness, fine steps, repeat and native fallback routing passed.")
    testMediaFeedback()
}

@MainActor
private func testMediaFeedback() {
    typealias Status = SettingsManager.MediaKeyStatus
    precondition(Status(requested: false, trusted: true, filterEnabled: true) == .inactive)
    precondition(Status(requested: true, trusted: false, filterEnabled: false) == .needsAccessibility)
    precondition(Status(requested: true, trusted: true, filterEnabled: false) == .unavailable)
    precondition(Status(requested: true, trusted: true, filterEnabled: true) == .active)

    let monitor = ManualSystemControlMonitor()
    var brightnessRefreshes = 0
    var volumeRefreshes = 0
    let brightness = NotificationCenter.default.publisher(for: .notchlyManualBrightnessInput)
        .sink { _ in brightnessRefreshes += 1 }
    let volume = NotificationCenter.default.publisher(for: .notchlyManualVolumeInput)
        .sink { _ in volumeRefreshes += 1 }
    defer { brightness.cancel(); volume.cancel() }

    // macOS receives the original press when access is missing or a device
    // rejects a write. Device refreshes must not schedule an island preview.
    for code in [0, 1, 2, 3, 7] { monitor.recordSystemKey(code) }
    precondition(brightnessRefreshes == 2 && volumeRefreshes == 3)
    precondition(monitor.recentVolumeInput(after: 0) == nil)
    precondition(monitor.recentBrightnessInput(after: 0) == nil)

    // Even delayed reads from before the mode changed must stay silent.
    monitor.islandOnly = false
    monitor.recordSystemKey(1)
    monitor.recordSystemKey(2)
    precondition(monitor.recentVolumeInput(after: 0) != nil)
    precondition(monitor.recentBrightnessInput(after: 0) != nil)
    monitor.islandOnly = true
    precondition(monitor.recentVolumeInput(after: 0) == nil)
    precondition(monitor.recentBrightnessInput(after: 0) == nil)
    monitor.recordSystemKey(0)
    monitor.recordSystemKey(3)
    monitor.islandOnly = false
    precondition(monitor.recentVolumeInput(after: 0) == nil)
    precondition(monitor.recentBrightnessInput(after: 0) == nil)
    print("Media-key authorization, native fallback, single HUD and delayed read checks passed.")
}

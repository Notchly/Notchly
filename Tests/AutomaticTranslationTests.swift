import AppKit
import Carbon.HIToolbox
import Combine

private actor HighlightEngine: TranslationEngine {
    func translate(_ request: TranslationRequest, onGenerating: @escaping @Sendable () -> Void) async throws -> String {
        onGenerating()
        return "translated " + request.text
    }
    func cancel(_ id: UUID) {}
    func unload() {}
}

/// Simulate an AX read which ignores cancellation until the remote app replies.
private actor HighlightReader {
    private var waiting: CheckedContinuation<TranslationSelection?, Never>?
    private(set) var requests = 0

    func read(_ pid: pid_t) async -> TranslationSelection? {
        precondition(pid == 123 && waiting == nil)
        requests += 1
        return await withCheckedContinuation { waiting = $0 }
    }

    func reply(_ value: TranslationSelection?) {
        guard let waiting else { preconditionFailure("Missing AX read") }
        self.waiting = nil
        waiting.resume(returning: value)
    }
}

@MainActor
func testAutomaticTranslation() async throws {
    await testWebAccessibilityRetry()
    var gesture = SelectionGesture()
    let down = CGPoint(x: 150, y: 120)
    let up = CGPoint(x: 280, y: 120)
    gesture.start = down
    precondition(gesture.finish(at: down, clicks: 1, extending: false) == nil)
    gesture.start = down
    precondition(gesture.finish(at: up, clicks: 1, extending: false) == [down, up])
    gesture.drag(to: down) // Activation may have swallowed the original down.
    precondition(gesture.finish(at: up, clicks: 1, extending: false) == [down, up])
    precondition(gesture.finish(at: up, clicks: 2, extending: false) == [up, up])

    var monitors = SelectionEventMonitors()
    var mouseAttempts = 0
    var keyAttempts = 0
    var localAttempts = 0
    func installMonitors() -> TranslationManager.SelectionStatus {
        monitors.install(global: { _ in }, localClick: { $0 }, addGlobal: { mask, _ in
            if mask == .keyDown {
                keyAttempts += 1
                return "keyboard"
            }
            precondition(mask.contains(.leftMouseDragged))
            mouseAttempts += 1
            return mouseAttempts > 1 ? "mouse" : nil
        }, addLocal: { _, _ in
            localAttempts += 1
            return "local"
        })
    }
    precondition(installMonitors() == .mouseUnavailable)
    precondition(installMonitors() == .ready)
    precondition(installMonitors() == .ready)
    precondition(localAttempts == 1 && keyAttempts == 1 && mouseAttempts == 2)

    let suite = "Notchly-Test-Selection-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    let root = URL.temporaryDirectory.appending(path: suite)
    let store = try makeInstalledTestStore(root: root)
    var permissionRequests = 0
    var copies: [String] = []
    func makeManager() -> TranslationManager {
        TranslationManager(store: store, engine: HighlightEngine(), defaults: defaults,
                           requirements: { nil }, locked: { false }, detect: { _, _ in .en },
                           requestSelectionAccess: { permissionRequests += 1 },
                           copy: { copies.append($0); return true })
    }
    func wait(_ condition: () async -> Bool, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !(await condition()) {
            precondition(ContinuousClock.now < deadline, "Auto-translation timeout at line \(line)")
            try await Task.sleep(for: .milliseconds(5))
        }
    }
    let manager = makeManager()
    defer {
        manager.shutdown()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let key = AutomaticTranslationController.isSelectionKey
    precondition(key(UInt16(kVK_ANSI_A), .command))
    precondition(key(UInt16(kVK_RightArrow), [.shift, .option]))
    precondition(!key(UInt16(kVK_RightArrow), .command))
    precondition(!key(UInt16(kVK_ANSI_C), .command))
    let source = SelectionTranslationTrigger.Source(pid: 123, bundleID: "test.editor")
    let reader = HighlightReader()
    var focused: SelectionTranslationTrigger.Source? = source
    let trigger = SelectionTranslationTrigger(manager: manager, delay: .milliseconds(20),
                                               source: { focused }, read: { pid, _ in await reader.read(pid) })
    let bounds = CGRect(x: 200, y: 120, width: 100, height: 22)
    let sample = TranslationSelection(text: "Selected text", bounds: bounds)
    var monitoring = false
    let subscription = manager.selectionMonitoringAllowed.sink { monitoring = $0 }
    defer { subscription.cancel(); trigger.cancel() }
    manager.setEnabled(true)
    manager.preferredTarget = .de
    precondition(!monitoring && !manager.autoTranslateSelection && permissionRequests == 0)
    trigger.schedule()
    manager.setTranslationAppExcluded(source.bundleID, excluded: true)
    manager.setAutoTranslateSelection(true)
    manager.setAutoTranslateSelection(true)
    precondition(monitoring && permissionRequests == 1)
    let restored = makeManager()
    precondition(restored.autoTranslateSelection && restored.excludedTranslationApps == [source.bundleID])
    precondition(!restored.acceptsSelection(from: source.bundleID) && permissionRequests == 1)
    trigger.schedule()
    try await Task.sleep(for: .milliseconds(50))
    let skipped = await reader.requests
    precondition(skipped == 0 && manager.presentation == .closed)

    manager.setTranslationAppExcluded(source.bundleID, excluded: false)
    for _ in 0..<4 { trigger.schedule() }
    try await wait { await reader.requests == 1 }
    focused = nil
    await reader.reply(sample)
    try await Task.sleep(for: .milliseconds(20))
    precondition(manager.sessionID == nil)
    focused = source
    trigger.schedule()
    try await wait { await reader.requests == 2 }
    trigger.cancel()
    await reader.reply(sample)
    try await Task.sleep(for: .milliseconds(20))
    precondition(manager.sessionID == nil)

    trigger.schedule()
    try await wait { await reader.requests == 3 }
    await reader.reply(sample)
    try await wait { manager.stage == .result }
    precondition(manager.presentation == .selection && manager.selectionBounds == bounds && monitoring)
    precondition(manager.selectionStatus == .selected)
    precondition(manager.text == sample.text && manager.result == "translated Selected text" && copies.isEmpty)
    precondition(manager.effectiveTarget == .de)
    precondition(!manager.canPaste)
    manager.pasteResult()
    precondition(!manager.isPasting)
    manager.copyResult()
    precondition(copies == [manager.result])
    manager.openSelectionInPanel()
    precondition(!monitoring && manager.presentation == .island && manager.selectionBounds == nil)
    manager.receiveAutomaticSelection("Ignore this", bounds: bounds, from: source.bundleID)
    precondition(manager.text == sample.text && manager.presentation == .island)
    manager.close()
    precondition(monitoring)

    // A verified partial selection supports Paste. Changing to another
    // process with the same bundle ID must prevent even attempting the write.
    trigger.schedule()
    try await wait { await reader.requests == 4 }
    await reader.reply(TranslationSelection(text: "Hello", bounds: bounds, pasteTarget: syntheticPasteTarget(location: 12)))
    try await wait { manager.stage == .result }
    precondition(manager.canPaste)
    focused = .init(pid: 456, bundleID: source.bundleID)
    manager.pasteResult()
    try await wait { !manager.isPasting }
    precondition(manager.pasteError != nil && !manager.canPaste && manager.result == "translated Hello")
    manager.copyResult()
    precondition(copies == ["translated Selected text", "translated Hello"] && manager.pasteError == nil)
    focused = source

    var pastes: [String] = []
    manager.receiveAutomaticSelection("Entire field", bounds: bounds, from: source.bundleID) { value in
        pastes.append(value)
        return true
    }
    precondition(!manager.canPaste && manager.pasteError == nil)
    try await wait { manager.canPaste }
    manager.chooseTarget(.fr)
    manager.translate()
    try await wait { manager.canPaste }
    manager.pasteResult()
    manager.pasteResult()
    try await wait { manager.presentation == .closed }
    precondition(pastes == ["translated Entire field"] && copies.count == 2)
    precondition(!manager.isPasting && !manager.canPaste && manager.text.isEmpty && manager.result.isEmpty)

    // A slow AX reply cannot close a new popup or leak a target to the editor.
    var reply: CheckedContinuation<Bool, Never>?
    manager.receiveAutomaticSelection("First field", bounds: bounds, from: source.bundleID) { _ in
        await withCheckedContinuation { reply = $0 }
    }
    try await wait { manager.canPaste }
    manager.pasteResult()
    try await wait { reply != nil }
    manager.receiveAutomaticSelection("Next field", bounds: bounds, from: source.bundleID) { _ in
        preconditionFailure("Reused a paste target after opening the editor")
    }
    reply?.resume(returning: true)
    try await wait { manager.canPaste }
    precondition(!manager.isPasting && manager.text == "Next field")
    manager.openSelectionInPanel()
    manager.pasteResult()
    precondition(!manager.canPaste && !manager.isPasting && manager.presentation == .island)
    manager.close()

    manager.receiveAutomaticSelection("Before approval", bounds: bounds, from: source.bundleID)
    manager.setApproval(true)
    precondition(!monitoring && manager.sessionID == nil && manager.text.isEmpty)
    manager.setApproval(false)
    manager.receiveAutomaticSelection("Before lock", bounds: bounds, from: source.bundleID)
    manager.setBlocked(true)
    precondition(!monitoring && manager.result.isEmpty && manager.selectionBounds == nil)
    manager.setBlocked(false)
    manager.receiveAutomaticSelection("Before disable", bounds: bounds, from: source.bundleID)
    manager.setAutoTranslateSelection(false)
    precondition(!monitoring && manager.presentation == .closed && manager.text.isEmpty)
    manager.setAutoTranslateSelection(true)
    manager.setEnabled(false)
    precondition(!monitoring)
    manager.setEnabled(true)
    precondition(monitoring)
    manager.setTranslationAppExcluded(source.bundleID, excluded: true)
    manager.uninstall()
    try await wait { !manager.isRemoving }
    precondition(!monitoring && !manager.autoTranslateSelection && manager.excludedTranslationApps.isEmpty)
    precondition(defaults.persistentDomain(forName: suite)?.isEmpty ?? true)
    print("Automatic translation opt-in, debounce, exclusion, stale reads, copy, paste, priority and cleanup passed.")
}

/// Drive the passive event handler directly. No global monitor, live app,
/// general pasteboard, or system Accessibility permission is involved.
@MainActor
func testDoubleCopyTranslation() async throws {
    let suite = "Notchly-Test-DoubleCopy-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    let root = URL.temporaryDirectory.appending(path: suite)
    let store = try makeInstalledTestStore(root: root)
    let board = NSPasteboard.withUniqueName()
    var permissions = 0
    func makeManager() -> TranslationManager {
        TranslationManager(store: store, engine: HighlightEngine(), defaults: defaults,
            requirements: { nil }, locked: { false }, requestSelectionAccess: { permissions += 1 },
            copy: { _ in preconditionFailure("Replaced the original copy") })
    }
    let manager = makeManager()
    let app = SelectionTranslationTrigger.Source(pid: 123, bundleID: "test.editor")
    var focused: SelectionTranslationTrigger.Source? = app
    let bounds = CGRect(x: 120, y: 210, width: 150, height: 24)
    let pointer = CGPoint(x: 400, y: 230)
    var location: TranslationSelection.CopyAnchor? = .selection(bounds)
    var anchorReads = 0
    var boardRequests = 0
    var onAnchor: (() -> Void)?
    let trigger = SelectionTranslationTrigger(manager: manager, source: { focused },
        read: { _, _ in preconditionFailure("A shortcut must not request the selection text") },
        anchor: { pid, _ in
            precondition(pid == app.pid)
            anchorReads += 1
            onAnchor?()
            return location
        },
        clipboard: { boardRequests += 1; return board }, pointerLocation: { pointer })
    let controller = AutomaticTranslationController(manager: manager, trigger: trigger)
    var monitoring = false
    let subscription = manager.selectionMonitoringAllowed.sink { monitoring = $0 }
    defer {
        controller.stop()
        subscription.cancel()
        manager.shutdown()
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let copyKey = ClipboardPaste.copyKeyCode!
    func press(_ time: TimeInterval, _ flags: NSEvent.ModifierFlags = .command,
               repeatKey: Bool = false, code: UInt16? = nil) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: time,
            windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: repeatKey, keyCode: code ?? copyKey)!
        controller.handle(event)
    }
    func write(_ value: String) {
        board.clearContents()
        precondition(board.setString(value, forType: .string))
    }
    func wait(_ done: () -> Bool, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !done() {
            precondition(ContinuousClock.now < deadline, "Double Copy timeout at line \(line)")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    manager.setEnabled(true)
    press(1)
    press(1.2)
    precondition(!monitoring && !manager.translateOnDoubleCopy && permissions == 0 && boardRequests == 0)
    manager.setTranslateOnDoubleCopy(true)
    manager.setTranslateOnDoubleCopy(true)
    precondition(monitoring && permissions == 1 && !manager.autoTranslateSelection)
    precondition(makeManager().translateOnDoubleCopy && permissions == 1)
    let original = "Please confirm the new meeting time."
    let reverse = "Подтвердите новое время встречи."
    press(2)
    write(original)
    press(2.1, repeatKey: true)
    press(2.2, [.command, .shift])
    press(2.3)
    press(2.4, code: UInt16(kVK_Escape))
    press(2.5)
    press(3.1) // Too slow.
    write(original)
    try await Task.sleep(for: .milliseconds(100))
    precondition(manager.sessionID == nil && anchorReads == 0 && boardRequests == 4)
    press(3.6) // Exactly half a second, even if the second copy is identical.
    let before = board.changeCount
    try await wait { manager.stage == .result }
    precondition(manager.presentation == .selection && manager.selectionBounds == bounds && anchorReads == 1)
    precondition(manager.text == original && manager.effectiveTarget == .ru && board.changeCount == before)
    manager.setAutoTranslateSelection(true)
    manager.setAutoTranslateSelection(false)
    precondition(monitoring && manager.presentation == .selection)
    manager.setTranslateOnDoubleCopy(false)
    precondition(!monitoring && manager.sessionID == nil)
    manager.setTranslateOnDoubleCopy(true)
    location = .unavailable
    manager.preferredTarget = .uk
    press(4)
    press(4.1)
    write(reverse) // The app handles Copy after the passive key notification.
    try await wait { manager.stage == .result }
    precondition(manager.text == reverse && manager.effectiveTarget == .uk)
    precondition(manager.selectionBounds?.contains(pointer) == true && board.string(forType: .string) == reverse)

    press(5)
    press(5.1)
    try await wait { manager.selectionStatus == .unavailableCopy }
    precondition(manager.sessionID == nil && anchorReads == 2) // Never translate an old clipboard.
    manager.reportSelectionStatus(.ready)
    press(6)
    board.clearContents()
    let concealed = NSPasteboardItem()
    concealed.setString("sensitive", forType: .string)
    concealed.setString("", forType: .init("org.nspasteboard.ConcealedType"))
    precondition(board.writeObjects([concealed]))
    press(6.1)
    try await wait { manager.selectionStatus == .unavailableCopy }
    precondition(manager.text.isEmpty)
    location = nil // Protected field or unstable focus.
    press(7)
    write(original)
    press(7.1)
    try await wait { manager.selectionStatus == .unavailableSelection }
    precondition(manager.text.isEmpty)
    location = .approximate(bounds)
    onAnchor = { write("Another copy") }
    press(8)
    write(reverse)
    press(8.1)
    try await wait { manager.selectionStatus == .unavailableCopy }
    precondition(manager.sessionID == nil)
    onAnchor = nil
    press(9)
    focused = .init(pid: 456, bundleID: app.bundleID)
    write(original)
    press(9.1)
    let priorReads = anchorReads
    try await Task.sleep(for: .milliseconds(100))
    precondition(manager.sessionID == nil && anchorReads == priorReads)
    focused = app
    trigger.cancel()
    manager.setTranslationAppExcluded(app.bundleID, excluded: true)
    let priorRequests = boardRequests
    press(10)
    press(10.2)
    precondition(manager.selectionStatus == .excluded && priorRequests == boardRequests)
    manager.setTranslationAppExcluded(app.bundleID, excluded: false)
    press(11)
    write(reverse)
    press(11.1)
    manager.setBlocked(true)
    try await Task.sleep(for: .milliseconds(100))
    precondition(!monitoring && manager.sessionID == nil && anchorReads == priorReads)
    manager.setBlocked(false)
    location = .editable(bounds, syntheticPasteTarget(location: 8))
    press(12)
    write(original) // The fresh copy does not match the length of the selected phrase.
    press(12.1)
    try await wait { manager.stage == .result }
    precondition(!manager.canPaste)
    press(13)
    write("Hello")
    press(13.1)
    try await wait { manager.stage == .result }
    precondition(manager.canPaste && manager.selectionBounds == bounds && board.string(forType: .string) == "Hello")
    manager.setTranslateOnDoubleCopy(false)
    precondition(!manager.canPaste && manager.presentation == .closed)
    manager.uninstall()
    try await wait { !manager.isRemoving }
    precondition(!monitoring && !manager.translateOnDoubleCopy)
    precondition(defaults.persistentDomain(forName: suite)?.isEmpty ?? true)
    print("Double Copy timing, fresh text, placement, privacy, cancellation and removal passed.")
}

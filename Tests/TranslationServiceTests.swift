import AppKit

private actor ServiceEngine: TranslationEngine {
    func translate(_ request: TranslationRequest, onGenerating: @escaping @Sendable () -> Void) async throws -> String {
        precondition(request.source == "en" && request.target == "de")
        precondition(request.text == "The build failed after the update.")
        onGenerating()
        return "Der Build ist nach dem Update fehlgeschlagen."
    }
    func cancel(_ id: UUID) {}
    func unload() {}
}

@MainActor
func testTranslationService() async throws {
    _ = NSApplication.shared
    let suite = "Notchly-Tests-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    let root = URL.temporaryDirectory.appending(path: suite)
    let selection = NSPasteboard.withUniqueName()
    let destination = NSPasteboard.withUniqueName()
    let history = ClipboardHistory(pasteboard: destination)
    history.setMonitoring(true, locked: false)
    defer {
        history.setMonitoring(false, locked: false)
        selection.releaseGlobally()
        destination.releaseGlobally()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let store = try makeInstalledTestStore(root: root)
    let manager = TranslationManager(store: store, engine: ServiceEngine(), defaults: defaults,
                                     requirements: { nil }, locked: { false }) { text in
        guard TranslationServiceProvider.write(text, to: destination) else { return false }
        history.ignoreCurrentCopy()
        return true
    }
    var openedSettings = 0
    manager.showExtensions = { openedSettings += 1 }
    let provider = TranslationServiceProvider(manager: manager)
    precondition(provider.responds(to: NSSelectorFromString("translateInNotchly:userData:error:")))
    let original = "The build failed after the update."
    selection.setString(original, forType: .string)
    var error: NSString?
    provider.translateInNotchly(selection, userData: nil, error: &error)
    precondition(error == nil && openedSettings == 1 && manager.text.isEmpty)
    manager.setEnabled(true)
    manager.preferredTarget = .de
    manager.receiveSelection {
        manager.openSeparate()
        return "Discard this stale clipboard reply"
    }
    precondition(manager.presentation == .separate && manager.text.isEmpty && !manager.isBusy)
    let before = destination.changeCount
    provider.translateInNotchly(selection, userData: nil, error: &error)
    let deadline = ContinuousClock.now + .seconds(5)
    while manager.stage != .result {
        precondition(ContinuousClock.now < deadline, "Expected a translation of the Services pasteboard")
        try await Task.sleep(for: .milliseconds(5))
    }
    precondition(error == nil && manager.text == original && manager.detectedSource == .en)
    precondition(destination.changeCount == before)
    manager.copyResult()
    precondition(manager.copied && destination.string(forType: .string) == manager.result)
    history.capturePendingChange()
    history.captureNow()
    precondition(history.entries.isEmpty && selection.string(forType: .string) == original)
    let copied = destination.changeCount

    // The explicit clipboard command reads one unmarked copy, even when the
    // notch is hidden. It must leave the clipboard alone and reject file URLs.
    manager.setFullscreenHidden(true)
    let originalChange = selection.changeCount
    manager.receiveSelection { TranslationServiceProvider.clipboardText(from: selection) }
    let clipboardDeadline = ContinuousClock.now + .seconds(5)
    while manager.stage != .result {
        precondition(ContinuousClock.now < clipboardDeadline, "Expected a translation of the copied text")
        try await Task.sleep(for: .milliseconds(5))
    }
    precondition(manager.presentation == .separate && manager.text == original)
    precondition(selection.changeCount == originalChange && destination.changeCount == copied)
    manager.setFullscreenHidden(false)
    for type in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "com.agilebits.onepassword",
                 NSPasteboard.PasteboardType.fileURL.rawValue] {
        let item = NSPasteboardItem()
        item.setString("Private", forType: .string)
        item.setString("file:///tmp/fixture.txt", forType: NSPasteboard.PasteboardType(type))
        selection.clearContents()
        precondition(selection.writeObjects([item]))
        manager.receiveSelection { TranslationServiceProvider.clipboardText(from: selection) }
        guard case .failed = manager.stage else { preconditionFailure("Accepted a protected copy") }
        precondition(manager.text.isEmpty && manager.result.isEmpty)
    }
    selection.clearContents()
    selection.setString(original, forType: .string)
    let lifecycle = TranslationLifecycle(manager: manager)
    let workspace = NotificationCenter()
    lifecycle.start(center: workspace)
    lifecycle.setLocked(true)
    precondition(manager.text.isEmpty && manager.result.isEmpty && manager.presentation == .closed)
    provider.translateInNotchly(selection, userData: nil, error: &error)
    precondition(manager.sessionID == nil && destination.changeCount == copied)
    lifecycle.setLocked(false)
    manager.openManual()
    precondition(manager.presentation == .island && manager.text.isEmpty)
    manager.text = "Session in progress"
    workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
    workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
    manager.openSeparate()
    precondition(manager.sessionID == nil && manager.text.isEmpty)
    lifecycle.setLocked(true)
    workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
    manager.openManual()
    precondition(manager.sessionID == nil)
    lifecycle.setLocked(false)
    manager.openSeparate()
    precondition(manager.presentation == .separate && manager.text.isEmpty)
    lifecycle.stop()
    try await testAutomaticDirection(store: store)
    print("Services selection, language detection, local copy, history exclusion and lock cleanup passed.")
}

private actor DirectionEngine: TranslationEngine {
    func translate(_ request: TranslationRequest, onGenerating: @escaping @Sendable () -> Void) async throws -> String {
        onGenerating()
        return request.source + " → " + request.target
    }
    func cancel(_ id: UUID) {}
    func unload() {}
}

@MainActor
private func testAutomaticDirection(store: ModelStore) async throws {
    let suite = "Notchly-Directions-" + UUID().uuidString
    let settings = UserDefaults(suiteName: suite)!
    func makeManager() -> TranslationManager {
        TranslationManager(store: store, engine: DirectionEngine(), defaults: settings,
                           requirements: { nil }, locked: { false }, requestSelectionAccess: {},
                           copy: { _ in preconditionFailure("Unexpected copy") })
    }
    let manager = makeManager()
    defer {
        manager.shutdown()
        settings.removePersistentDomain(forName: suite)
    }
    let english = "The train arrives at the station tomorrow morning."
    let russian = "Завтра утром поезд прибывает на станцию."
    let german = "Der Zug kommt morgen früh am Bahnhof an."
    let french = "Le train arrive à la gare demain matin."
    func check(_ expected: String, on instance: TranslationManager? = nil, line: UInt = #line) async throws {
        let current = instance ?? manager
        let deadline = ContinuousClock.now + .seconds(5)
        while current.isBusy {
            precondition(ContinuousClock.now < deadline, "Translation timeout at line \(line)")
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(current.stage == .result && current.result == expected,
                     "Wrong direction at line \(line), received \(current.stage) \(current.result)")
        precondition(expected.hasSuffix(current.effectiveTarget.rawValue))
    }
    func select(_ text: String) {
        manager.receiveAutomaticSelection(text, bounds: CGRect(x: 10, y: 40, width: 120, height: 20), from: "test.editor")
    }
    precondition(manager.automaticTarget && manager.firstLanguage == .en && manager.secondLanguage == .ru)
    precondition(!manager.autoTranslateSelection)
    manager.setEnabled(true)
    manager.setAutoTranslateSelection(true)
    manager.fallbackLanguage = .de
    select(english)
    try await check("en → ru")
    manager.chooseTarget(.fr)
    manager.translate()
    try await check("en → fr")
    precondition(manager.fallbackLanguage == .de && !manager.usesAutomaticTarget)
    manager.resetTargetChoice()
    manager.translate()
    try await check("en → ru")
    select(russian)
    try await check("ru → en")
    select(french)
    try await check("fr → de")
    select(german)
    try await check("de → en")
    select(english)
    select(russian)
    try await check("ru → en")
    manager.openSelectionInPanel()
    manager.swapLanguages()
    precondition(manager.source == .en && manager.effectiveTarget == .ru && manager.fallbackLanguage == .de)
    manager.translate()
    try await check("en → ru")
    manager.openManual()
    manager.chooseTarget(.de) // Explicitly choosing the current fallback before detection must stick.
    manager.text = english
    manager.translate()
    try await check("en → de")
    manager.receiveSelection { english }
    try await check("en → ru")
    manager.setSecondLanguage(.fr)
    manager.setFirstLanguage(.fr)
    precondition(manager.firstLanguage == .fr && manager.secondLanguage == .en)
    manager.receiveSelection { french }
    try await check("fr → en")
    manager.receiveSelection { english }
    try await check("en → fr")
    manager.receiveSelection { english }
    manager.preferredTarget = .uk
    precondition(!manager.isBusy && manager.result.isEmpty)
    manager.translate()
    try await check("en → uk")
    manager.chooseTarget(.de)
    manager.translate()
    try await check("en → de")
    manager.close()
    select(russian)
    try await check("ru → uk")
    let restored = makeManager()
    precondition(!restored.automaticTarget && restored.preferredTarget == .uk)
    precondition(restored.fallbackLanguage == .de)
    precondition(restored.firstLanguage == .fr && restored.secondLanguage == .en)
    restored.preferredTarget = nil
    precondition(restored.automaticTarget)
    let automatic = makeManager()
    precondition(automatic.preferredTarget == nil && automatic.fallbackLanguage == .de)
    automatic.receiveSelection { english }
    try await check("en → fr", on: automatic)
    automatic.receiveSelection { russian }
    try await check("ru → de", on: automatic)
    // Both previous modes shared one saved language. Upgrading must not
    // silently change which destination the user selected.
    settings.removeObject(forKey: "ai-translator.fallback-language")
    settings.set("pl", forKey: "ai-translator.target")
    settings.set(false, forKey: "ai-translator.automatic-target")
    precondition(makeManager().preferredTarget == .pl)
    settings.set(true, forKey: "ai-translator.automatic-target")
    let legacyAutomatic = makeManager()
    precondition(legacyAutomatic.automaticTarget && legacyAutomatic.fallbackLanguage == .pl)
    automatic.shutdown()
    restored.shutdown()
    print("Automatic bidirectional routing, fallback, overrides, swap, replacement and preferences passed.")
}

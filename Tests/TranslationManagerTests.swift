import Foundation

/// Deliberately return stale output on demand, even after cancellation, to exercise
/// the coordinator's independent identity checks and native teardown barrier.
private actor TranslationTestEngine: TranslationEngine {
    private(set) var requests = [TranslationRequest]()
    private(set) var cancelled = Set<UUID>()
    private(set) var unloads = 0
    private var completion: CheckedContinuation<String, Error>?

    func translate(_ request: TranslationRequest, onGenerating: @escaping @Sendable () -> Void) async throws -> String {
        precondition(completion == nil, "Overlapping native requests")
        requests.append(request)
        onGenerating()
        return try await withCheckedThrowingContinuation { completion = $0 }
    }

    func finish(_ result: Result<String, Error>) {
        guard let continuation = completion else { preconditionFailure("Missing request") }
        completion = nil
        continuation.resume(with: result)
    }

    func cancel(_ id: UUID) { cancelled.insert(id) }
    func unload() {
        precondition(completion == nil, "Freed a model in use")
        unloads += 1
    }
}

private actor TranslationTestClock {
    private var waits = [UUID: (Duration, CheckedContinuation<Void, Error>)]()

    func sleep(_ duration: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { waits[id] = (duration, $0) }
        } onCancel: { Task { await self.cancel(id) } }
    }

    private func cancel(_ id: UUID) {
        waits.removeValue(forKey: id)?.1.resume(throwing: CancellationError())
    }

    func hasWait(_ duration: Duration) -> Bool { waits.values.contains { $0.0 == duration } }
    func fire(_ duration: Duration) {
        for (id, value) in waits where value.0 == duration {
            waits.removeValue(forKey: id)?.1.resume()
        }
    }
}

@MainActor
private func waitForTranslation(_ predicate: () async -> Bool, line: UInt = #line) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !(await predicate()) {
        precondition(ContinuousClock.now < deadline, "Translation timeout at line \(line)")
        try await Task.sleep(for: .milliseconds(5))
    }
}

@MainActor
private func testInputAndCopy(_ manager: TranslationManager, _ engine: TranslationTestEngine) async throws {
    manager.preferredTarget = .ru
    for invalid in ["   \n", "OK", "Uncertain", "Russian", String(repeating: "a", count: 4_001)] {
        manager.receiveSelection { invalid }
        try await waitForTranslation { !manager.isBusy }
        guard case .failed = manager.stage else { preconditionFailure("Invalid source accepted") }
        precondition(manager.result.isEmpty && !manager.isBusy)
    }
    let attempts = await engine.requests
    precondition(attempts.isEmpty && manager.text.isEmpty)
    manager.openManual()
    manager.text = "OK"
    manager.source = .en
    manager.translate()
    try await waitForTranslation { manager.stage == .translating }
    let request = await engine.requests.last!
    precondition(request.explicitSource && request.source == "en" && request.target == "ru")
    await engine.finish(.success("Хорошо"))
    try await waitForTranslation { manager.stage == .result }
    manager.preferredTarget = .de
    precondition(manager.stage == .editing && manager.text == "OK" && manager.result.isEmpty)
    manager.receiveSelection { "The build failed after the update." }
    try await waitForTranslation { manager.stage == .translating }
    let detected = await engine.requests.last!
    precondition(!detected.explicitSource && detected.source == "en" && detected.target == "de")
    await engine.finish(.success("Der Build ist nach dem Update fehlgeschlagen."))
    try await waitForTranslation { manager.stage == .result }
    let translated = manager.result
    manager.copyResult()
    precondition(!manager.copied && manager.copyError != nil)
    manager.copyResult()
    precondition(manager.copied && manager.copyError == nil && manager.presentation == .island)
    manager.swapLanguages()
    precondition(manager.stage == .editing && manager.text == translated && manager.result.isEmpty)
    precondition(manager.source == .de && manager.effectiveTarget == .en && !manager.copied)
    precondition(manager.preferredTarget == .de)
    manager.translate()
    try await waitForTranslation { manager.stage == .translating }
    await engine.finish(.failure(TranslationFailure.incomplete))
    try await waitForTranslation { manager.stage == .incomplete }
    manager.copyResult()
    precondition(!manager.copied && manager.result.isEmpty && manager.store.installed)
    manager.translate()
    try await waitForTranslation { manager.stage == .translating }
    await engine.finish(.success("  "))
    try await waitForTranslation { !manager.isBusy }
    guard case .failed = manager.stage else { preconditionFailure("Accepted an empty result") }
    precondition(manager.enabled)
}

@MainActor
private func testReplacementAndLock(_ manager: TranslationManager, _ engine: TranslationTestEngine) async throws {
    manager.preferredTarget = .ru
    manager.receiveSelection { "First" }
    try await waitForTranslation { manager.stage == .translating }
    let first = await engine.requests.last!
    manager.receiveSelection { "Discarded" }
    manager.receiveSelection { "Latest" }
    try await waitForTranslation { await engine.cancelled.contains(first.id) }
    await engine.finish(.success("Stale"))
    try await waitForTranslation { manager.stage == .translating }
    let recent = await engine.requests.suffix(2).map(\.text)
    precondition(recent == ["First", "Latest"] && manager.result.isEmpty)
    manager.close()
    await engine.finish(.success("After Esc"))
    precondition(manager.presentation == .closed && manager.text.isEmpty)
    manager.receiveSelection { "Before lock" }
    try await waitForTranslation { manager.stage == .translating }
    let initial = await engine.unloads
    manager.setBlocked(true)
    precondition(manager.sessionID == nil && manager.text.isEmpty && manager.result.isEmpty)
    manager.receiveSelection { preconditionFailure("Read a locked selection") }
    await engine.finish(.success("After lock"))
    try await waitForTranslation { await engine.unloads > initial }
    manager.setBlocked(false)
    precondition(manager.presentation == .closed && manager.result.isEmpty)
}

@MainActor
private func testSuspensionAndTimeouts(_ manager: TranslationManager, _ engine: TranslationTestEngine,
                                       _ clock: TranslationTestClock) async throws {
    manager.receiveSelection { "Translate this." }
    try await waitForTranslation { manager.stage == .translating }
    manager.setApproval(true)
    manager.resume()
    precondition(manager.presentation == .suspended)
    await engine.finish(.success("Переведи это."))
    try await waitForTranslation { manager.stage == .result }
    manager.setApproval(false)
    precondition(manager.presentation == .suspended)
    manager.resume()
    precondition(manager.presentation == .island)
    manager.setFullscreenHidden(true)
    manager.resume()
    precondition(manager.presentation == .suspended)
    manager.openSeparate()
    precondition(manager.presentation == .separate)
    manager.setFullscreenHidden(false)
    let initial = await engine.unloads
    try await waitForTranslation { await clock.hasWait(.seconds(60)) }
    await clock.fire(.seconds(60))
    try await waitForTranslation { await engine.unloads > initial }
    precondition(manager.stage == .result && manager.result == "Переведи это.")
    try await waitForTranslation { await clock.hasWait(.seconds(300)) }
    await clock.fire(.seconds(300))
    try await waitForTranslation { manager.presentation == .closed }
    precondition(manager.result.isEmpty && manager.text.isEmpty)
}

@MainActor
func testTranslationManager() async throws {
    // The full recognizer on macOS often rates single words well below 70%.
    let samples: [(String, TranslationLanguage)] = [
        ("Hello", .en), ("Привет", .ru), ("Hallo", .de), ("Wie geht es dir?", .de),
        ("Добрый день", .ru), ("Thank you", .en), ("Привіт", .uk),
        ("Merci beaucoup pour votre aide.", .fr), ("Muchas gracias por su ayuda.", .es),
        ("Grazie per il tuo aiuto.", .it), ("Muito obrigado pela sua ajuda.", .pt),
        ("Goedemorgen, hoe gaat het met u?", .nl), ("Dzień dobry, jak się masz?", .pl),
        ("Ahoj světe!", .cs), ("Svenska är ett vackert språk.", .sv),
        ("Çok teşekkür ederim.", .tr), ("مرحبا كيف حالك اليوم؟", .ar),
        ("こんにちは", .ja), ("안녕하세요", .ko), ("你好", .zh), ("谢谢", .zh), ("謝謝你", .zh)
    ]
    precondition(Set(samples.map(\.1)) == Set(TranslationLanguage.allCases))
    for (sample, expected) in samples {
        precondition(TranslationLanguage.detect(sample) == expected, "Language detection failed for \(sample)")
    }
    precondition(TranslationLanguage.preferred(in: ["fi-FI", "uk-UA"]) == .uk)
    precondition(TranslationLanguage.preferred(in: ["zh-Hans-CN"]) == .zh)
    precondition(TranslationLanguage.detect("Hello", preferring: [.en, .nl]) == .en)
    precondition(TranslationLanguage.detect("Thank you", preferring: [.cs, .de]) == .en)
    for ambiguous in ["OK", "1. 2. 3.", "Здароўе", "Kiitos paljon avustasi!"] {
        precondition(TranslationLanguage.detect(ambiguous) == nil)
    }
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let suite = "NotchlyTranslatorTests-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let store = try makeInstalledTestStore(root: root)
    await store.uninstall()
    let engine = TranslationTestEngine()
    let clock = TranslationTestClock()
    var copies = [String]()
    var settingsOpens = 0
    let manager = TranslationManager(
        store: store, engine: engine, defaults: defaults, requirements: { nil }, locked: { false },
        detect: { text, _ in
            if text == "OK" || text == "Uncertain" { return nil }
            return text == "Russian" ? .ru : .en
        },
        sleep: { try await clock.sleep($0) },
        copy: { copies.append($0); return copies.count > 1 }
    )
    defer { manager.shutdown() }
    manager.showExtensions = { settingsOpens += 1 }
    manager.receiveSelection { preconditionFailure("Read text before installation") }
    precondition(settingsOpens == 1 && !manager.enabled && manager.sessionID == nil)
    manager.install()
    manager.install()
    try await waitForTranslation { manager.enabled && store.installed }
    try await testInputAndCopy(manager, engine)
    precondition(copies == Array(repeating: "Der Build ist nach dem Update fehlgeschlagen.", count: 2))
    try await testReplacementAndLock(manager, engine)
    try await testSuspensionAndTimeouts(manager, engine, clock)
    manager.receiveSelection { "Disable while working" }
    try await waitForTranslation { manager.stage == .translating }
    manager.setEnabled(false)
    precondition(!manager.enabled && store.installed && manager.text.isEmpty && manager.presentation == .closed)
    manager.receiveSelection { preconditionFailure("Read text while disabled") }
    await engine.finish(.success("Ignored"))
    manager.setEnabled(true)
    manager.receiveSelection { "Last request" }
    try await waitForTranslation { manager.stage == .translating }
    manager.uninstall()
    precondition(!manager.enabled && manager.isRemoving && manager.text.isEmpty && store.hasFiles)
    await engine.finish(.success("Ignored"))
    try await waitForTranslation { !manager.isRemoving }
    precondition(!store.hasFiles && store.state == .notInstalled && !manager.enabled)
    precondition(manager.result.isEmpty && manager.sessionID == nil)
    precondition(defaults.persistentDomain(forName: suite)?.isEmpty ?? true)
    print("Translator input, copy, cancellation, replacement, privacy, timeouts and removal passed.")
}

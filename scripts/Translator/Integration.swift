import AppKit

/// scripts/Translator/integration.zsh runs the two phases in separate processes.
@main
struct TranslatorIntegration {
    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ text: String) { description = text }
    }

    static func main() async {
        let args = CommandLine.arguments
        guard args.count >= 3, let run = UUID(uuidString: args[1]) else { exit(2) }
        let suite = "NotchlyTranslatorIntegration-" + run.uuidString
        let root = URL(fileURLWithPath: args[0]).deletingLastPathComponent().appending(path: suite)
        guard let defaults = UserDefaults(suiteName: suite) else { exit(1) }
        do {
            let store = ModelStore(root: root, download: { manifest, destination, progress in
                // Only replace the transport. Keep the normal preflight, hash and atomic install.
                guard args.count == 4, args[2] == "install" else { throw Failure("Unexpected download") }
                try FileManager.default.copyItem(at: URL(fileURLWithPath: args[3]), to: destination)
                progress(manifest.bytes)
            })
            let output = NSPasteboard.withUniqueName()
            defer { output.releaseGlobally() }
            let manager = TranslationManager(
                store: store, engine: LlamaEngine(), defaults: defaults,
                requirements: { LlamaEngine.isAvailable ? nil : "Requires Apple Silicon" },
                requestSelectionAccess: { }, // Simulated selection, never prompt for real permissions.
                copy: { TranslationServiceProvider.write($0, to: output) }
            )
            defer { manager.shutdown() }
            switch args[2] {
            case "install":
                guard !manager.enabled, store.state == .notInstalled else { throw Failure("Expected a fresh install") }
                manager.install()
                manager.install()
                try await wait("installation") {
                    if case .failed(let reason) = store.state { throw Failure(reason) }
                    return manager.enabled
                }
                guard store.diskBytes == store.manifest.bytes else { throw Failure("Wrong installed size") }
                manager.fallbackLanguage = .ru
                manager.preferredTarget = .de
                guard defaults.synchronize() else { throw Failure("Preferences unavailable") }
                print("Verified local model, installed and enabled. Restarting the test process.")
            case "relaunch":
                defer { defaults.removePersistentDomain(forName: suite) }
                guard manager.enabled, manager.fallbackLanguage == .ru,
                      manager.preferredTarget == .de, manager.sessionID == nil else {
                    throw Failure("Installation or preferences did not survive relaunch")
                }
                try await exercise(manager, output: output)
                manager.uninstall()
                try await wait("uninstall") { !manager.isRemoving }
                guard !store.hasFiles, !manager.enabled, store.state == .notInstalled,
                      manager.sessionID == nil, defaults.persistentDomain(forName: suite)?.isEmpty ?? true else {
                    throw Failure("Incomplete removal")
                }
                print("Engine unloaded, model removed and preferences cleared.")
            default:
                throw Failure("Expected install or relaunch")
            }
        } catch {
            defaults.removePersistentDomain(forName: suite)
            print("Translator integration failed (\(error)).")
            exit(1)
        }
    }

    private static func exercise(_ manager: TranslationManager, output: NSPasteboard) async throws {
        let provider = TranslationServiceProvider(manager: manager)
        let input = NSPasteboard.withUniqueName()
        defer { input.releaseGlobally() }
        let text = "Please confirm that the meeting will begin tomorrow at 14:30."
        guard input.setString(text, forType: .string) else { throw Failure("Private pasteboard unavailable") }
        var error: NSString?
        provider.translateInNotchly(input, userData: nil, error: &error)
        try await result(manager, language: .de)
        manager.preferredTarget = nil
        print("Saved fixed German target and return to Automatic passed.")
        provider.translateInNotchly(input, userData: nil, error: &error)
        try await result(manager, language: .ru)
        guard error == nil, manager.presentation == .island, manager.detectedSource == .en,
              input.string(forType: .string) == text, output.string(forType: .string) == nil else {
            throw Failure("Unexpected service input, presentation or copy")
        }
        manager.copyResult()
        guard manager.copied, output.string(forType: .string) == manager.result else { throw Failure("Copy failed") }
        print("Offline Services selection, English → Russian translation and private copy passed.")
        let prior = manager.result
        manager.swapLanguages()
        guard manager.source == .ru, manager.effectiveTarget == .en, manager.fallbackLanguage == .ru,
              manager.text == prior, manager.result.isEmpty else {
            throw Failure("Language swap failed")
        }
        manager.translate()
        try await result(manager, language: .en)
        guard output.string(forType: .string) == prior else { throw Failure("Unexpected automatic copy") }
        print("Manual Russian → English reverse translation passed.")
        manager.close()
        manager.setFullscreenHidden(true)
        manager.receiveSelection { TranslationServiceProvider.clipboardText(from: output) }
        try await result(manager, language: .en)
        guard manager.presentation == .separate, manager.text == prior, manager.detectedSource == .ru,
              output.string(forType: .string) == prior else { throw Failure("Explicit clipboard fallback failed") }
        manager.close()
        manager.setFullscreenHidden(false)
        print("Explicit clipboard translation in a separate panel passed.")
        let bounds = CGRect(x: 120, y: 220, width: 70, height: 20)
        // Simulate the app writing a fresh copy. No keyboard events are sent
        // and the unhosted test never registers a monitor or opens a panel.
        manager.setTranslateOnDoubleCopy(true)
        let trigger = SelectionTranslationTrigger(manager: manager,
            source: { .init(pid: 123, bundleID: "test.editor") },
            anchor: { _, _ in .selection(bounds) }, clipboard: { input })
        trigger.copyPressed(at: 1, near: [])
        input.clearContents()
        guard input.setString(text, forType: .string) else { throw Failure("Private clipboard unavailable") }
        let change = input.changeCount
        trigger.copyPressed(at: 1.15, near: [])
        try await wait("double Copy") { manager.presentation == .selection }
        try await result(manager, language: .ru)
        guard manager.selectionBounds == bounds, manager.text == text, input.changeCount == change,
              input.string(forType: .string) == text else { throw Failure("Double Copy changed the input") }
        manager.setTranslateOnDoubleCopy(false)
        print("Double Copy popup routing and offline translation with unchanged clipboard passed.")
        manager.setAutoTranslateSelection(true)
        manager.fallbackLanguage = .en
        for (word, source) in [("Привет", TranslationLanguage.ru), ("Hallo", .de), ("Hello", .en)] {
            manager.receiveAutomaticSelection(word, bounds: bounds, from: "test.editor")
            try await wait("single-word selection") { !manager.isBusy }
            guard manager.presentation == .selection, manager.detectedSource == source, manager.stage == .result,
                  manager.effectiveTarget == (source == .en ? .ru : .en), manager.fallbackLanguage == .en,
                  !manager.result.isEmpty, output.string(forType: .string) == prior else {
                throw Failure("Single-word translation failed for \(source.name)")
            }
        }
        print("Automatic English, Russian and German single-word selections passed.")
        // Exercise every target and feed each result back through the same
        // selection path. No human text, manual source, or explicit target.
        let sample = "The new museum will open in 2026. Please bring your ticket and arrive ten minutes early."
        for language in TranslationLanguage.allCases where language != .en {
            manager.setSecondLanguage(language)
            manager.receiveAutomaticSelection(sample, bounds: bounds, from: "test.editor")
            try await result(manager, language: language)
            let translated = manager.result
            manager.receiveAutomaticSelection(translated, bounds: bounds, from: "test.editor")
            try await result(manager, language: .en)
            guard manager.detectedSource == language, manager.effectiveTarget == .en,
                  translated.contains("2026"), manager.result.contains("2026"),
                  output.string(forType: .string) == prior else {
                throw Failure("Unexpected automatic direction, number or clipboard change for \(language.name)")
            }
            print("English ↔ \(language.name) automatic selection passed.")
        }
    }

    private static func result(_ manager: TranslationManager, language: TranslationLanguage) async throws {
        try await wait("translation") { !manager.isBusy }
        guard manager.stage == .result else { throw Failure("No translation (\(manager.stage))") }
        guard manager.effectiveTarget == language,
              TranslationLanguage.detect(manager.result) == language else {
            throw Failure("Expected \(language.name) output for \(manager.secondLanguage.name) pair")
        }
    }

    private static func wait(_ phase: String, until complete: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(120)
        while try !complete() {
            guard ContinuousClock.now < deadline else { throw Failure("Timed out during \(phase)") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}

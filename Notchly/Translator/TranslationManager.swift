import AppKit
@preconcurrency import ApplicationServices
import Combine

/// Code and metadata ship together. Installing a feature never loads a plug-in.
struct BuiltInExtensions {
    let translator: TranslationManager
}

@MainActor
final class TranslationManager: ObservableObject {
    struct Feature {
        let id = "ai-translator"
        let title = "AI Translator"
        let description = "Translate selected text directly in Notchly. Once you download the model, translation works offline."
    }
    enum Stage: Equatable {
        case editing, loading, translating, result, incomplete, failed(String)
    }
    enum SelectionStatus: Equatable {
        case inactive, needsAccess, mouseUnavailable, keyboardUnavailable, ready
        case unavailableSelection, unavailableCopy, selected, excluded, secure

        func message(automatic: Bool, doubleCopy: Bool) -> String {
            switch self {
            case .inactive: "Paused while the translator or an approval is open."
            case .needsAccess: "Allow this copy of Notchly in Privacy & Security → Accessibility."
            case .mouseUnavailable: "Mouse monitoring couldn’t start. Try again or restart Notchly."
            case .keyboardUnavailable: "Keyboard monitoring couldn’t start. Check Accessibility access and try again."
            case .ready:
                if automatic && doubleCopy { "Ready. Highlight text or press ⌘C twice." }
                else if doubleCopy { "Ready. Select text in another app and press ⌘C twice." }
                else { "Ready. Highlight a sentence in another app to translate it." }
            case .unavailableSelection: "Couldn’t read the selection. Copy the text and choose Translate Clipboard… in the Notchly menu."
            case .unavailableCopy: "Couldn’t read a new copy. Check clipboard access and copy up to 4,000 characters of plain text."
            case .selected: "Last selection detected."
            case .excluded: "The last selection was in an excluded app."
            case .secure: "macOS Secure Input prevented access to the selection."
            }
        }
    }

    enum Presentation: Equatable {
        case closed, island, separate, suspended, selection
        var usesPanel: Bool { self == .island || self == .separate }
        var visible: Bool { usesPanel || self == .selection }
    }
    private enum Key {
        static let enabled = "ai-translator.enabled"
        static let target = "ai-translator.target"
        static let fallbackLanguage = "ai-translator.fallback-language"
        static let automaticTarget = "ai-translator.automatic-target"
        static let pair = "ai-translator.language-pair"
        static let autoTranslate = "ai-translator.auto-selection"
        static let doubleCopy = "ai-translator.double-copy"
        static let excludedApps = "ai-translator.excluded-apps"
    }
    typealias Sleep = @Sendable (Duration) async throws -> Void
    typealias Detector = @Sendable (String, [TranslationLanguage]) -> TranslationLanguage?
    typealias PasteAction = @MainActor (_ translation: String) async -> Bool

    let feature = Feature()
    let store: ModelStore
    private let engine: any TranslationEngine
    private let defaults: UserDefaults
    private let sleep: Sleep
    private let detect: Detector
    private let requirements: () -> String?
    private let locked: @MainActor () -> Bool
    private let copy: (String) -> Bool
    private let requestSelectionAccess: () -> Void
    private var subscriptions = Set<AnyCancellable>()
    var showExtensions: () -> Void = {}
    var refreshFullscreen: () -> Void = {}

    @Published private(set) var stage: Stage = .editing
    @Published private(set) var presentation: Presentation = .closed
    @Published private(set) var sessionID: UUID?
    @Published private(set) var detectedSource: TranslationLanguage?
    @Published private(set) var result = ""
    @Published private(set) var copied = false
    @Published private(set) var copyError: String?
    @Published private(set) var isRemoving = false
    @Published private(set) var settingsNotice: String?
    @Published private var optedIn: Bool
    @Published private(set) var autoTranslateSelection: Bool
    @Published private(set) var translateOnDoubleCopy: Bool
    @Published private(set) var excludedTranslationApps: [String]
    private(set) var selectionBounds: CGRect?
    private var selectionFromDoubleCopy = false
    private var pasteAction: PasteAction?
    @Published private var pasteTask: Task<Void, Never>?
    @Published private(set) var pasteError: String?
    var isPasting: Bool { pasteTask != nil }
    var canPaste: Bool { presentation == .selection && stage == .result && pasteAction != nil }
    @Published private(set) var selectionStatus: SelectionStatus = .inactive
    let retrySelectionMonitoring = PassthroughSubject<Void, Never>()

    func reportSelectionStatus(_ status: SelectionStatus) {
        if selectionStatus != status { selectionStatus = status }
    }
    @Published var text = "" {
        didSet {
            if text != oldValue {
                pasteAction = nil
                detectedSource = nil
                changedInput()
            }
        }
    }
    @Published var source: TranslationLanguage? {
        didSet { if source != oldValue { detectedSource = nil; changedInput() } }
    }
    // A nil preference selects automatic routing. Switching to a fixed target
    // leaves the configured pair and its fallback intact.
    @Published var preferredTarget: TranslationLanguage? {
        didSet { if preferredTarget != oldValue { saveLanguagePreferences() } }
    }
    @Published var fallbackLanguage: TranslationLanguage {
        didSet { if fallbackLanguage != oldValue { saveLanguagePreferences() } }
    }
    @Published private var pair: (first: TranslationLanguage, second: TranslationLanguage)
    @Published private var sessionTarget: TranslationLanguage?
    var automaticTarget: Bool { preferredTarget == nil }
    var firstLanguage: TranslationLanguage { pair.first }
    var secondLanguage: TranslationLanguage { pair.second }
    var usesAutomaticTarget: Bool { automaticTarget && sessionTarget == nil }
    var effectiveTarget: TranslationLanguage {
        if let sessionTarget { return sessionTarget }
        if let preferredTarget { return preferredTarget }
        guard let original = source ?? detectedSource else { return fallbackLanguage }
        if original == firstLanguage { return secondLanguage }
        if original == secondLanguage || original == fallbackLanguage { return firstLanguage }
        return fallbackLanguage
    }

    private func saveLanguagePreferences() {
        defaults.set(automaticTarget, forKey: Key.automaticTarget)
        defaults.set((preferredTarget ?? fallbackLanguage).rawValue, forKey: Key.target)
        defaults.set(fallbackLanguage.rawValue, forKey: Key.fallbackLanguage)
        resetTargetChoice()
    }

    func setFirstLanguage(_ language: TranslationLanguage) {
        guard language != firstLanguage else { return }
        setPair(language, language == secondLanguage ? firstLanguage : secondLanguage)
    }

    func setSecondLanguage(_ language: TranslationLanguage) {
        guard language != secondLanguage else { return }
        setPair(language == firstLanguage ? secondLanguage : firstLanguage, language)
    }

    private func setPair(_ first: TranslationLanguage, _ second: TranslationLanguage) {
        pair = (first, second)
        defaults.set([first.rawValue, second.rawValue], forKey: Key.pair)
        resetTargetChoice()
    }

    func chooseTarget(_ language: TranslationLanguage) {
        // A correction or swap in a popup or panel applies to that session.
        sessionTarget = language
        changedInput()
    }

    func resetTargetChoice() {
        sessionTarget = nil
        changedInput()
    }

    var enabled: Bool { optedIn && store.installed && !isRemoving }
    var unavailableReason: String? { requirements() }
    var isBusy: Bool { stage == .loading || stage == .translating }
    @Published private var blocked = false
    private var fullscreen = false
    @Published private var approval = false
    private var preferredPanel: Presentation = .island
    private var installing = false
    private var expiry: Task<Void, Never>?
    private var idleUnload: Task<Void, Never>?
    private var unloading: Task<Void, Never>?

    private struct Job {
        let id = UUID()
        let input: String
        let from: TranslationLanguage?
    }
    private var pending: Job?
    private var currentID: UUID?
    private var worker: Task<Void, Never>?
    private var workerID: UUID?

    init(store: ModelStore, engine: any TranslationEngine,
         defaults: UserDefaults = .standard, requirements: @escaping () -> String?,
         locked: @escaping @MainActor () -> Bool = isScreenLocked,
         detect: @escaping Detector = { TranslationLanguage.detect($0, preferring: $1) },
         sleep: @escaping Sleep = { try await Task.sleep(for: $0) },
         requestSelectionAccess: @escaping () -> Void = {
             guard !AXIsProcessTrusted() else { return }
             let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
             _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
         },
         copy: @escaping (String) -> Bool) {
        self.store = store
        self.engine = engine
        self.defaults = defaults
        self.requirements = requirements
        self.locked = locked
        self.detect = detect
        self.sleep = sleep
        self.copy = copy
        self.requestSelectionAccess = requestSelectionAccess
        autoTranslateSelection = defaults.bool(forKey: Key.autoTranslate)
        translateOnDoubleCopy = defaults.bool(forKey: Key.doubleCopy)
        excludedTranslationApps = defaults.stringArray(forKey: Key.excludedApps) ?? []
        // Earlier versions shared the same saved language between both modes.
        let saved = defaults.string(forKey: Key.target).flatMap(TranslationLanguage.init) ?? .preferred()
        preferredTarget = (defaults.object(forKey: Key.automaticTarget) as? Bool == false) ? saved : nil
        fallbackLanguage = defaults.string(forKey: Key.fallbackLanguage).flatMap(TranslationLanguage.init) ?? saved
        if let codes = defaults.stringArray(forKey: Key.pair), codes.count == 2,
           let first = TranslationLanguage(rawValue: codes[0]),
           let second = TranslationLanguage(rawValue: codes[1]), first != second {
            pair = (first, second)
        } else {
            pair = (.en, .ru)
        }
        optedIn = defaults.bool(forKey: Key.enabled)
        store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        store.$state.dropFirst().sink { [weak self] state in
            guard let self else { return }
            switch state {
            case .installed where installing:
                installing = false
                if defaults.object(forKey: Key.enabled) == nil { saveEnabled(true) }
                settingsNotice = nil
            case .failed, .notInstalled: installing = false
            default: break
            }
        }.store(in: &subscriptions)
    }

    func install() {
        guard !isRemoving, !installing, !store.installed, unavailableReason == nil else { return }
        installing = true
        settingsNotice = nil
        store.install()
    }

    func cancelInstall() {
        installing = false
        store.cancel()
    }

    private func saveEnabled(_ value: Bool) {
        optedIn = value
        defaults.set(value, forKey: Key.enabled)
    }

    func setEnabled(_ value: Bool) {
        guard !isRemoving, !value || (store.installed && unavailableReason == nil) else { return }
        saveEnabled(value)
        settingsNotice = nil
        if !value { close(); unload() }
    }

    func uninstall() {
        guard !isRemoving else { return }
        isRemoving = true
        close()
        cancelInstall()
        let barrier = unload()
        Task { [self] in
            await barrier.value
            await store.uninstall()
            if store.state == .notInstalled {
                optedIn = false
                autoTranslateSelection = false
                translateOnDoubleCopy = false
                excludedTranslationApps = []
                defaults.removeObject(forKey: Key.autoTranslate)
                defaults.removeObject(forKey: Key.doubleCopy)
                defaults.removeObject(forKey: Key.excludedApps)
                preferredTarget = nil
                fallbackLanguage = .preferred()
                pair = (.en, .ru)
                defaults.removeObject(forKey: Key.automaticTarget)
                defaults.removeObject(forKey: Key.pair)
                defaults.removeObject(forKey: Key.fallbackLanguage)
                defaults.removeObject(forKey: Key.enabled)
                defaults.removeObject(forKey: Key.target)
                settingsNotice = nil
            }
            isRemoving = false
        }
    }

    // Keep monitoring disconnected until explicitly enabled. A foreground
    // selection may never supersede a manual, Services or suspended session.
    var selectionMonitoringAllowed: AnyPublisher<Bool, Never> {
        let gestures = $autoTranslateSelection.combineLatest($translateOnDoubleCopy) { $0 || $1 }
        let ready = Publishers.CombineLatest4(gestures, $optedIn, store.$state, $isRemoving)
            .map { $0 && $1 && $2 == .installed && !$3 }
        return ready.combineLatest($blocked, $approval, $presentation)
            .map { $0 && !$1 && !$2 && ($3 == .closed || $3 == .selection) }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    func setAutoTranslateSelection(_ value: Bool) {
        guard autoTranslateSelection != value, !value || (enabled && unavailableReason == nil) else { return }
        autoTranslateSelection = value
        defaults.set(value, forKey: Key.autoTranslate)
        if value { requestSelectionAccess() }
        else if !selectionFromDoubleCopy { dismissSelection() }
    }

    func setTranslateOnDoubleCopy(_ value: Bool) {
        guard translateOnDoubleCopy != value, !value || (enabled && unavailableReason == nil) else { return }
        translateOnDoubleCopy = value
        defaults.set(value, forKey: Key.doubleCopy)
        if value { requestSelectionAccess() }
        else if selectionFromDoubleCopy { dismissSelection() }
    }

    func setTranslationAppExcluded(_ bundleID: String, excluded: Bool) {
        guard !bundleID.isEmpty, excludedTranslationApps.contains(bundleID) != excluded else { return }
        if excluded { excludedTranslationApps.append(bundleID) }
        else { excludedTranslationApps.removeAll { $0 == bundleID } }
        defaults.set(excludedTranslationApps, forKey: Key.excludedApps)
        dismissSelection()
    }

    func acceptsSelection(from bundleID: String, doubleCopy: Bool = false) -> Bool {
        (doubleCopy ? translateOnDoubleCopy : autoTranslateSelection) && enabled && !blocked && !approval &&
            (presentation == .closed || presentation == .selection) &&
            !bundleID.isEmpty && !excludedTranslationApps.contains(bundleID) &&
            unavailableReason == nil && !locked()
    }

    func receiveAutomaticSelection(_ input: String, bounds: CGRect, from bundleID: String,
                                   doubleCopy: Bool = false, paste: PasteAction? = nil) {
        guard acceptsSelection(from: bundleID, doubleCopy: doubleCopy), !bounds.isEmpty, !bounds.isInfinite, !bounds.isNull,
              input.prefix(4001).count <= 4000,
              !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        dismissSelection()
        preferredPanel = .selection
        sessionID = UUID()
        selectionBounds = bounds
        selectionFromDoubleCopy = doubleCopy
        text = input
        pasteAction = paste
        translate()
        presentation = .selection
    }

    func dismissSelection() {
        if presentation == .selection { close() }
    }

    func openSelectionInPanel() {
        guard presentation == .selection, enabled, !blocked, !locked() else { return }
        cancelPaste()
        pasteAction = nil
        refreshFullscreen()
        preferredPanel = fullscreen ? .separate : .island
        selectionBounds = nil
        presentation = preferredPanel
        touch()
    }

    func openManual() { begin(in: .island) }
    func openSeparate() {
        if presentation == .suspended, !approval, !blocked, !locked(), enabled {
            preferredPanel = .separate
            resume()
        } else {
            begin(in: .separate)
        }
    }

    func receiveSelection(_ read: () -> String?) {
        guard begin(in: .island, allowSeparate: true), let id = sessionID else { return }
        let value = read()
        // A pasteboard provider or permission sheet may run the event loop.
        // Never put its reply into a replacement session or a locked panel.
        guard sessionID == id else { return }
        guard !blocked, !locked() else { close(); return }
        guard let input = value else {
            stage = .failed("No readable text. Copy plain text or paste it here.")
            return
        }
        guard input.prefix(4001).count <= 4000 else { stage = .failed(Self.lengthError); return }
        text = input
        translate()
    }

    @discardableResult
    private func begin(in requestedPanel: Presentation, allowSeparate: Bool = false) -> Bool {
        guard !blocked, !locked() else { return false }
        refreshFullscreen()
        close()
        guard enabled, unavailableReason == nil else {
            settingsNotice = "Install or enable AI Translator, then invoke the command again. No selection was saved."
            showExtensions()
            return false
        }
        let panel = allowSeparate && fullscreen ? .separate : requestedPanel
        guard panel == .separate || !fullscreen else {
            settingsNotice = "The notch is hidden in full screen. Choose Translate in Separate Panel… from the Notchly menu."
            showExtensions()
            return false
        }
        settingsNotice = nil
        preferredPanel = panel
        sessionID = UUID()
        presentation = approval ? .suspended : panel
        touch()
        return true
    }

    private static let lengthError = "Shorten the text to 4,000 characters or fewer."
    func translate() {
        guard sessionID != nil, !blocked, !locked() else { return }
        guard enabled else {
            close()
            showExtensions()
            return
        }
        changedInput()
        guard text.prefix(4001).count <= 4000 else { stage = .failed(Self.lengthError); return }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            stage = .failed("Enter some text to translate.")
            return
        }
        let job = Job(input: text, from: source)
        currentID = job.id
        pending = job
        stage = .loading
        idleUnload?.cancel()
        runNext()
    }

    // NaturalLanguage may initialize a recognizer on first use. Never block
    // the Services caller or the panel's first render on this work.
    @concurrent private static func recognize(
        _ input: String, preferring languages: [TranslationLanguage], using detect: Detector
    ) async -> TranslationLanguage? {
        detect(input, languages)
    }

    // One native call at a time. While it unwinds, newer jobs overwrite the
    // pending slot instead of queueing another context or retaining more text.
    private func runNext() {
        guard worker == nil, unloading == nil, let job = pending else { return }
        pending = nil
        workerID = job.id
        let preferred = [firstLanguage, secondLanguage]
        worker = Task { [weak self, engine, store, detect] in
            defer { self?.finished(job.id) }
            do {
                try Task.checkCancellation()
                let from: TranslationLanguage
                if let explicit = job.from {
                    from = explicit
                } else {
                    let candidate = await Self.recognize(job.input, preferring: preferred, using: detect)
                    try Task.checkCancellation()
                    guard self?.currentID == job.id else { return }
                    guard let candidate else {
                        self?.stage = .failed("Choose the original language. Auto couldn’t identify it confidently.")
                        return
                    }
                    self?.detectedSource = candidate
                    from = candidate
                }
                // Route only after detection. Changing the pair or choosing a
                // destination invalidates this job just like editing the input.
                guard self?.currentID == job.id, let to = self?.effectiveTarget else { return }
                guard from != to else {
                    self?.stage = .failed("Already \(from.name). Choose another target language.")
                    return
                }
                let url = try await store.verifiedModelURL()
                try Task.checkCancellation()
                let request = TranslationRequest(id: job.id, text: job.input, source: from.rawValue,
                    target: to.rawValue, explicitSource: job.from != nil, modelURL: url)
                let output = try await engine.translate(request) { [weak owner = self] in
                    Task { @MainActor [weak self = owner] in
                        guard let self, self.currentID == job.id, self.stage == .loading else { return }
                        self.stage = .translating
                    }
                }
                try Task.checkCancellation()
                guard let self, currentID == job.id else { return }
                guard !blocked, !locked() else { close(); unload(); return }
                guard !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw TranslationFailure.empty
                }
                result = output
                stage = .result
            } catch {
                guard let self, currentID == job.id, !Task.isCancelled else { return }
                switch error {
                case TranslationFailure.inputTooLong:
                    stage = .failed("The text uses more than 3,000 input tokens. Shorten it and try again.")
                case TranslationFailure.incomplete: stage = .incomplete
                case TranslationFailure.empty: stage = .failed("The model returned no text. Try again.")
                default:
                    if !store.installed, presentation == .selection {
                        close()
                        unload()
                        return
                    }
                    stage = .failed(store.installed ? "Translation failed. Try again or check available memory."
                        : "The model couldn’t be verified. Open Settings → Extensions to repair it.")
                    unload()
                }
            }
        }
    }

    private func finished(_ id: UUID) {
        worker = nil
        workerID = nil
        if currentID == id { currentID = nil }
        if pending != nil { runNext() }
        else if unloading == nil {
            idleUnload?.cancel()
            idleUnload = Task { [weak self, sleep] in
                do { try await sleep(.seconds(60)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.releaseIdleModel()
            }
        }
    }

    private func cancelRequest() {
        currentID = nil
        pending = nil
        guard let workerID, let worker, !worker.isCancelled else { return }
        worker.cancel()
        Task { [engine] in await engine.cancel(workerID) }
    }

    func releaseIdleModel() {
        guard worker == nil, pending == nil else { return }
        unload()
    }

    @discardableResult
    private func unload() -> Task<Void, Never> {
        idleUnload?.cancel()
        if let unloading { return unloading }
        let task = Task { [weak self, engine, worker] in
            await worker?.value
            await engine.unload()
            self?.unloading = nil
            self?.runNext()
        }
        unloading = task
        return task
    }

    private func changedInput() {
        guard sessionID != nil else { return }
        cancelPaste()
        cancelRequest()
        result = ""
        stage = .editing
        copied = false
        copyError = nil
        touch()
    }

    func swapLanguages() {
        guard stage == .result, let original = source ?? detectedSource else { return }
        let translated = result
        source = effectiveTarget
        text = translated
        chooseTarget(original)
    }

    func copyInput(_ selectedText: String) -> Bool {
        guard sessionID != nil, presentation.visible, !blocked, !locked(), !selectedText.isEmpty else { return false }
        touch()
        return copy(selectedText)
    }

    func copyResult() {
        guard stage == .result, presentation.visible, !blocked, !locked() else { return }
        touch()
        if pasteError != nil { pasteError = nil }
        copied = copy(result)
        copyError = copied ? nil : "Couldn’t write to the clipboard. Try again."
    }

    func pasteResult() {
        guard canPaste, !isPasting, let pasteAction, let id = sessionID,
              enabled, !blocked, !approval, !locked() else { return }
        touch()
        copied = false
        copyError = nil
        pasteTask = Task { [weak self, result] in
            guard !Task.isCancelled, self?.sessionID == id else { return }
            let replaced = await pasteAction(result)
            guard let self, !Task.isCancelled, sessionID == id else { return }
            pasteTask = nil
            if replaced {
                close()
            } else {
                self.pasteAction = nil
                pasteError = "Couldn’t paste. Use Copy."
            }
        }
    }

    private func cancelPaste() {
        if let pasteTask {
            pasteTask.cancel()
            self.pasteTask = nil
        }
        if pasteError != nil { pasteError = nil }
    }

    func touch() {
        guard sessionID != nil else { return }
        expiry?.cancel()
        expiry = Task { [weak self, sleep] in
            do { try await sleep(.seconds(300)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.close()
        }
    }

    func setApproval(_ active: Bool) {
        approval = active
        if active {
            dismissSelection()
            if presentation.usesPanel { presentation = .suspended }
        }
    }

    func setFullscreenHidden(_ hidden: Bool) {
        fullscreen = hidden
        if hidden, presentation == .island { presentation = .suspended }
    }

    func resume() {
        guard presentation == .suspended, !approval, !blocked, !locked(), enabled,
              !fullscreen || preferredPanel == .separate else { return }
        presentation = preferredPanel
        touch()
    }

    func close() {
        expiry?.cancel()
        cancelPaste()
        pasteAction = nil
        cancelRequest()
        if presentation != .closed { presentation = .closed }
        sessionID = nil
        selectionBounds = nil
        selectionFromDoubleCopy = false
        text = ""
        source = nil
        detectedSource = nil
        sessionTarget = nil
        stage = .editing
        result = ""
        copyError = nil
        copied = false
    }

    func setBlocked(_ value: Bool) {
        guard value != blocked else { return }
        blocked = value
        if value { close(); unload() }
    }

    func shutdown() {
        setBlocked(true)
        store.shutdown()
    }
}

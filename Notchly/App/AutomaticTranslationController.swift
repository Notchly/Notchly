import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine

/// Passive monitors leave app shortcuts untouched. Only an explicit double
/// Copy gesture can request clipboard text, independently of highlight mode.
@MainActor
final class AutomaticTranslationController {
    private let manager: TranslationManager
    private let trigger: SelectionTranslationTrigger
    private let popup = SelectionTranslationPopup()
    private var subscriptions = Set<AnyCancellable>()
    private var activation: AnyCancellable?
    private var monitors = SelectionEventMonitors()
    private var gesture = SelectionGesture()
    private var dragPoints: [CGPoint] = []

    init(manager: TranslationManager, trigger: SelectionTranslationTrigger? = nil) {
        self.manager = manager
        self.trigger = trigger ?? SelectionTranslationTrigger(manager: manager)
    }

    func start() {
        guard ModelStore.nativeBuild, subscriptions.isEmpty else { return }
        manager.selectionMonitoringAllowed.sink { [weak self] allowed in
            guard let self else { return }
            if allowed { self.startMonitoring() }
            else { self.stopMonitoring() }
        }.store(in: &subscriptions)
        manager.retrySelectionMonitoring.sink { [weak self] in
            guard let self, self.activation != nil else { return }
            self.cancelSelection()
            self.monitors.remove()
            self.refreshPermission(reset: true)
        }.store(in: &subscriptions)
        manager.$excludedTranslationApps.combineLatest(manager.$translateOnDoubleCopy, manager.$autoTranslateSelection)
            .dropFirst()
            .sink { [weak self] _ in self?.resetGestures() }
            .store(in: &subscriptions)
        manager.$presentation.removeDuplicates().sink { [weak self] mode in
            guard let self else { return }
            if mode == .selection, let bounds = self.manager.selectionBounds {
                self.popup.show(manager: self.manager, bounds: bounds)
            } else {
                self.popup.dismiss(animated: mode == .closed && self.activation != nil)
            }
        }.store(in: &subscriptions)
    }

    func stop() {
        subscriptions.removeAll()
        stopMonitoring()
        manager.dismissSelection()
    }

    private func startMonitoring() {
        let center = NSWorkspace.shared.notificationCenter
        activation = center.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .merge(with: center.publisher(for: NSWorkspace.activeSpaceDidChangeNotification))
            .merge(with: NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification))
            .sink { [weak self] _ in
                guard let self else { return }
                self.resetGestures()
                self.popup.dismiss(animated: false)
                self.manager.dismissSelection()
                self.refreshPermission()
            }
        refreshPermission()
    }

    private func stopMonitoring() {
        activation = nil
        monitors.remove()
        resetGestures()
        popup.dismiss(animated: false)
        manager.reportSelectionStatus(.inactive)
    }

    private func refreshPermission(reset: Bool = false) {
        guard AXIsProcessTrusted() else {
            cancelSelection()
            monitors.remove()
            manager.reportSelectionStatus(.needsAccess)
            return
        }
        let previous = manager.selectionStatus
        let status = monitors.install { [weak self] event in
            self?.handle(event)
        } localClick: { [weak self] event in
            guard let self, !self.popup.contains(NSEvent.mouseLocation) else { return event }
            self.cancelSelection()
            return event
        }
        // Keep the most recent lookup outcome visible when returning to Settings.
        if reset || status != .ready || [.inactive, .needsAccess, .mouseUnavailable, .keyboardUnavailable].contains(previous) {
            manager.reportSelectionStatus(status)
        }
    }

    private func resetGestures() {
        gesture = SelectionGesture()
        dragPoints = []
        trigger.cancel()
    }

    private func cancelSelection() {
        resetGestures()
        manager.dismissSelection()
    }

    func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            cancelSelection()
            gesture.start = Self.location(of: event)
        case .leftMouseDragged:
            gesture.drag(to: Self.location(of: event))
        case .leftMouseUp:
            if let points = gesture.finish(at: Self.location(of: event), clicks: event.clickCount,
                                           extending: event.modifierFlags.contains(.shift)) {
                if manager.translateOnDoubleCopy { dragPoints = points }
                if manager.autoTranslateSelection { trigger.schedule(near: points) }
            }
        case .keyDown:
            if manager.translateOnDoubleCopy, Self.isCopyKey(event.keyCode, modifiers: event.modifierFlags) {
                guard !event.isARepeat else { return }
                gesture = SelectionGesture()
                manager.dismissSelection()
                trigger.copyPressed(at: event.timestamp, near: dragPoints)
                return
            }
            cancelSelection()
            if manager.autoTranslateSelection, Self.isSelectionKey(event.keyCode, modifiers: event.modifierFlags) {
                trigger.schedule()
            }
        default:
            cancelSelection()
        }
    }

    static func isCopyKey(_ keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        keyCode == ClipboardPaste.copyKeyCode &&
            modifiers.intersection([.command, .shift, .control, .option, .function]) == .command
    }

    // At a display edge the pointer itself can be outside the usable frame.
    // Keep an approximate anchor visible even over the Dock or menu bar.
    static func pointerLocation() -> CGPoint {
        var point = NSEvent.mouseLocation
        if let frame = NSScreen.screens.first(where: { $0.frame.contains(point) })?.visibleFrame {
            point.x = min(max(point.x, frame.minX), frame.maxX)
            point.y = min(max(point.y, frame.minY), frame.maxY)
        }
        return CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
    }

    // A queued down/up pair can arrive after the mouse has already moved.
    // The Quartz event contains the original coordinates in the same space as AX.
    private static func location(of event: NSEvent) -> CGPoint {
        if let position = event.cgEvent?.location { return position }
        let point = event.locationInWindow
        return CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
    }

    static func isSelectionKey(_ keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        let flags = modifiers.intersection([.command, .shift, .control, .option])
        if flags == .command && keyCode == kVK_ANSI_A { return true }
        guard flags.contains(.shift) else { return false }
        switch Int(keyCode) {
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
             kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown: return true
        default: return false
        }
    }
}

/// Register separately. A failed key monitor must not prevent mouse gestures
/// or be masked by a local monitor that succeeded.
@MainActor
struct SelectionEventMonitors {
    typealias Handler = (NSEvent) -> Void
    private var mouse: Any?
    private var keys: Any?
    private var local: Any?

    mutating func install(global: @escaping Handler, localClick: @escaping (NSEvent) -> NSEvent?,
                          addGlobal: (NSEvent.EventTypeMask, @escaping Handler) -> Any? = {
                              NSEvent.addGlobalMonitorForEvents(matching: $0, handler: $1)
                          }, addLocal: (NSEvent.EventTypeMask, @escaping (NSEvent) -> NSEvent?) -> Any? = {
                              NSEvent.addLocalMonitorForEvents(matching: $0, handler: $1)
                          }) -> TranslationManager.SelectionStatus {
        let outside: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        if mouse == nil { mouse = addGlobal([outside, .leftMouseUp, .leftMouseDragged], global) }
        if keys == nil { keys = addGlobal(.keyDown, global) }
        if local == nil { local = addLocal(outside, localClick) }
        if mouse == nil { return .mouseUnavailable }
        return keys == nil ? .keyboardUnavailable : .ready
    }

    mutating func remove() {
        [mouse, keys, local].compactMap { $0 }.forEach(NSEvent.removeMonitor)
        mouse = nil
        keys = nil
        local = nil
    }
}

struct SelectionGesture {
    var start: CGPoint?
    private var dragged = false

    mutating func drag(to point: CGPoint) {
        // Activating a window during a drag may have reset the mouse-down.
        if start == nil { start = point }
        dragged = true
    }

    mutating func finish(at end: CGPoint, clicks: Int, extending: Bool) -> [CGPoint]? {
        defer { self = SelectionGesture() }
        let origin = start ?? end
        guard dragged || clicks >= 2 || extending || hypot(end.x - origin.x, end.y - origin.y) >= 3 else { return nil }
        return [origin, end]
    }
}

/// A previous read may finish after a click, an app switch or a new selection.
/// Check cancellation, the exact source app and policy on both sides of AX.
@MainActor
final class SelectionTranslationTrigger {
    struct Source: Equatable {
        let pid: pid_t
        let bundleID: String
    }
    private let manager: TranslationManager
    private let source: @MainActor () -> Source?
    private let read: @Sendable (pid_t, [CGPoint]) async -> TranslationSelection?
    private let anchor: @MainActor (pid_t, [CGPoint]) async -> TranslationSelection.CopyAnchor?
    private let clipboard: @MainActor () -> NSPasteboard
    private let pointerLocation: @MainActor () -> CGPoint
    private var firstCopy: (app: Source, time: TimeInterval, change: Int)?
    private let delay: Duration
    private var pending: Task<Void, Never>?

    init(manager: TranslationManager, delay: Duration = .milliseconds(400),
         source: @escaping @MainActor () -> Source? = {
             guard let app = NSWorkspace.shared.frontmostApplication, app.isActive,
                   app.processIdentifier > 1, app.processIdentifier != getpid(),
                   let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                   !IsSecureEventInputEnabled(), AXIsProcessTrusted() else { return nil }
             return Source(pid: app.processIdentifier, bundleID: id)
         },
         read: @escaping @Sendable (pid_t, [CGPoint]) async -> TranslationSelection? = {
             await TranslationSelection.read(pid: $0, near: $1)
         },
         anchor: @escaping @MainActor (pid_t, [CGPoint]) async -> TranslationSelection.CopyAnchor? = {
             await TranslationSelection.copyAnchor(pid: $0, near: $1)
         },
         clipboard: @escaping @MainActor () -> NSPasteboard = { .general },
         pointerLocation: @escaping @MainActor () -> CGPoint = { AutomaticTranslationController.pointerLocation() }) {
        self.manager = manager
        self.delay = delay
        self.source = source
        self.read = read
        self.anchor = anchor
        self.clipboard = clipboard
        self.pointerLocation = pointerLocation
    }

    private func eligibleSource(doubleCopy: Bool) -> Source? {
        guard let app = source() else {
            if !AXIsProcessTrusted() { manager.reportSelectionStatus(.needsAccess) }
            else if IsSecureEventInputEnabled() { manager.reportSelectionStatus(.secure) }
            return nil
        }
        if manager.excludedTranslationApps.contains(app.bundleID) {
            manager.reportSelectionStatus(.excluded)
            return nil
        }
        return manager.acceptsSelection(from: app.bundleID, doubleCopy: doubleCopy) ? app : nil
    }

    func schedule(near points: [CGPoint] = []) {
        cancel()
        guard let app = eligibleSource(doubleCopy: false) else { return }
        pending = Task { [weak self, delay, source, read] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard !Task.isCancelled, source() == app,
                  self?.manager.acceptsSelection(from: app.bundleID) == true else { return }
            let selected = await read(app.pid, points)
            guard !Task.isCancelled, source() == app, let self,
                  manager.acceptsSelection(from: app.bundleID) else { return }
            guard let selected else {
                manager.reportSelectionStatus(.unavailableSelection)
                return
            }
            present(selected, from: app, doubleCopy: false)
        }
    }

    func copyPressed(at time: TimeInterval, near points: [CGPoint]) {
        let previous = firstCopy
        cancel()
        guard let app = eligibleSource(doubleCopy: true) else { return }
        let board = clipboard()
        guard let previous, previous.app == app, time > previous.time, time - previous.time <= 0.5 else {
            // Record only metadata. A single Copy never requests a pasteboard item.
            firstCopy = (app, time, board.changeCount)
            return
        }

        pending = Task { [weak self, anchor] in
            // A passive key monitor can run just before the app handles Copy.
            // Give slower pasteboard writers a short, bounded grace period.
            for _ in 0..<4 {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                guard self?.canFinishCopy(in: app) == true else { return }
                if board.changeCount != previous.change { break }
            }
            guard let self else { return }
            let change = board.changeCount
            guard change != previous.change else {
                manager.reportSelectionStatus(.unavailableCopy)
                return
            }
            let location = await anchor(app.pid, points)
            guard canFinishCopy(in: app) else { return }
            let bounds: CGRect
            var pasteTarget: TranslationSelection.PasteTarget?
            switch location {
            case .editable(let rect, let target):
                bounds = rect
                pasteTarget = target
            case .selection(let rect), .approximate(let rect): bounds = rect
            case .unavailable:
                let pointer = pointerLocation()
                bounds = CGRect(x: pointer.x - 1, y: pointer.y - 9, width: 2, height: 18)
            case nil:
                manager.reportSelectionStatus(.unavailableSelection)
                return
            }
            // Never mix the selected location with a later copy. Reading can
            // display a macOS permission sheet or invoke a delayed provider.
            guard board.changeCount == change,
                  let text = TranslationServiceProvider.clipboardText(from: board),
                  text.prefix(4001).count <= 4000, text.contains(where: \.isLetter) else {
                if canFinishCopy(in: app) { manager.reportSelectionStatus(.unavailableCopy) }
                return
            }
            guard canFinishCopy(in: app), board.changeCount == change else { return }
            present(TranslationSelection(text: text, bounds: bounds, pasteTarget: pasteTarget),
                    from: app, doubleCopy: true)
        }
    }

    private func present(_ selection: TranslationSelection, from app: Source, doubleCopy: Bool) {
        let text = selection.text
        var paste: TranslationManager.PasteAction?
        if let target = selection.pasteTarget, target.matchesLength(of: text) {
            // Keep the original field for this popup only. A matching clipboard
            // length is a hint, never permission to write without rechecking.
            paste = { [source] translation in
                guard source() == app else { return false }
                return await target.replace(text, with: translation)
            }
        }
        manager.reportSelectionStatus(.selected)
        manager.receiveAutomaticSelection(text, bounds: selection.bounds, from: app.bundleID,
                                          doubleCopy: doubleCopy, paste: paste)
    }

    private func canFinishCopy(in app: Source) -> Bool {
        !Task.isCancelled && source() == app && manager.acceptsSelection(from: app.bundleID, doubleCopy: true)
    }

    func cancel() {
        firstCopy = nil
        pending?.cancel()
        pending = nil
    }
}

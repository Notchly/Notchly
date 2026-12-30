import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

struct ClipboardPopupPlacement {
    private let bounds: CGRect
    private let anchor: CGRect
    private let opensAbove: Bool
    private let gap: CGFloat
    let availableHeight: CGFloat

    // AX starts at the top-left of the primary screen. AppKit starts at its
    // bottom-left, even when the editor is on a different display.
    static func anchor(focus: ClipboardCaret.Focus, screens: [CGRect], fallback: CGRect) -> CGRect {
        func visible(_ raw: CGRect?) -> CGRect? {
            guard let raw, let primary = screens.first, raw.minX.isFinite, raw.maxY.isFinite,
                  raw.size.width >= 0, raw.width.isFinite, raw.size.height > 0, raw.height.isFinite else { return nil }
            let rect = CGRect(x: raw.minX, y: primary.maxY - raw.maxY, width: raw.width, height: raw.height)
            // A caret can have zero width. Clip larger targets to the display
            // containing the most visible area, including windows spanning screens.
            if rect.width == 0 {
                let center = CGPoint(x: rect.midX, y: rect.midY)
                return screens.contains(where: { $0.contains(center) }) ? rect : nil
            }
            return screens.map { $0.intersection(rect) }.filter { !$0.isEmpty }.max {
                $0.width * $0.height < $1.width * $1.height
            }
        }

        let input = visible(focus.inputBounds)
        if let input, input.height <= ClipboardCaret.maximumFieldHeight { return input }
        if let caret = visible(focus.caretBounds) { return caret }

        // A missing AX target is common in web views. Leave space for a
        // bottom-aligned composer, even if the pointer is on another display.
        let area = input ?? visible(focus.windowBounds) ?? fallback
        return CGRect(x: area.midX, y: area.minY + min(200, area.height * 0.25), width: 0, height: 0)
    }

    init(near anchor: CGRect, visibleFrame: CGRect) {
        self.anchor = anchor
        bounds = visibleFrame.insetBy(dx: 8, dy: 8)
        gap = anchor.width > 0 ? 14 : 10
        let above = bounds.maxY - anchor.maxY - gap
        let below = anchor.minY - bounds.minY - gap
        // Choose a side for the largest possible history so adding a row
        // never moves the panel across the input.
        let fullHeight = ClipboardPopupLayout.height(count: ClipboardPopupLayout.maximumRows, hasMessage: true)
        opensAbove = above >= fullHeight || above >= below
        availableHeight = opensAbove ? above : below
    }

    func frame(count: Int, hasMessage: Bool) -> CGRect {
        let width = min(ClipboardPopupLayout.width, bounds.width)
        let height = min(bounds.height, ClipboardPopupLayout.height(
            count: count, hasMessage: hasMessage, available: availableHeight
        ))
        let x = min(max(bounds.minX, anchor.midX - width / 2), bounds.maxX - width)
        let y = opensAbove ? anchor.maxY + gap : anchor.minY - gap - height
        return CGRect(x: x, y: min(max(bounds.minY, y), bounds.maxY - height), width: width, height: height)
    }
}

@MainActor
final class ClipboardPopupController {
    private let history: ClipboardHistory
    private let lookup: (pid_t) async -> ClipboardCaret.Focus
    private let present: (NSPanel) -> Void
    private let pasteAction: (pid_t) -> (() -> Void)?
    private var request: Task<Void, Never>?
    private var panel: ClipboardPopupPanel?
    private var fadingPanel: ClipboardPopupPanel?
    private var observers = Set<AnyCancellable>()
    private var mouseMonitors: [Any] = []

    init(history: ClipboardHistory,
         lookup: @escaping (pid_t) async -> ClipboardCaret.Focus = { await ClipboardCaret.focus(for: $0) },
         pasteAction: ((pid_t) -> (() -> Void)?)? = nil,
         present: @escaping @MainActor (NSPanel) -> Void = { panel in
             panel.orderFrontRegardless()
             panel.makeKey()
         }) {
        self.history = history
        self.lookup = lookup
        self.pasteAction = pasteAction ?? history.pasteAction(for:)
        self.present = present
    }

    var isOpen: Bool { panel != nil || request != nil }

    func toggle() {
        guard panel == nil, request == nil else {
            dismiss(animated: true)
            return
        }
        finishFade()
        guard !isScreenLocked() else { return }
        history.cancelPaste()
        // Snapshot focus before the nonactivating panel takes keyboard input.
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        request = Task { [weak self, lookup] in
            let focus = await lookup(pid)
            guard !Task.isCancelled, let self else { return }
            self.request = nil
            guard (NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0) == pid,
                  !isScreenLocked() else { return }
            self.show(focus: focus, pid: pid)
        }
    }

    private func show(focus: ClipboardCaret.Focus, pid: pid_t) {
        let screens = NSScreen.screens
        guard let fallback = NSScreen.main ?? screens.first else { return }
        let anchor = ClipboardPopupPlacement.anchor(focus: focus, screens: screens.map(\.frame),
                                                    fallback: fallback.visibleFrame)
        let point = CGPoint(x: anchor.midX, y: anchor.midY)
        let screen = screens.first(where: { $0.frame.contains(point) }) ?? fallback
        history.capturePendingChange()
        let panel = ClipboardPopupPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        self.panel = panel
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.level = .popUpMenu
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        let selection = ClipboardSelection()
        selection.paste = focus.secure ? nil : pasteAction(pid)
        let close: () -> Void = { [weak self, weak panel] in
            guard let self, let panel, self.panel === panel else { return }
            self.dismiss(animated: true)
        }
        panel.onDismiss = close
        panel.handle = { [history] event in
            if event.keyCode == kVK_Escape { close(); return true }
            if FileShelf.pasteAction(event.charactersIgnoringModifiers, modifiers: event.modifierFlags,
                                     historyEnabled: true) == .history {
                if !event.isARepeat { history.captureNow(); selection.id = nil }
                return true
            }
            return selection.navigate(event, in: history, allowCommand: true, close: close)
        }
        let placement = ClipboardPopupPlacement(near: anchor, visibleFrame: screen.visibleFrame)
        let host = NSHostingView(rootView: ClipboardPopupView(
            history: history, selection: selection, availableHeight: placement.availableHeight, close: close
        ))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        // Glass can draw outside its own rounded backdrop. Clip the complete
        // host, leaving only the native window shadow outside the curve.
        host.wantsLayer = true
        host.layer?.cornerRadius = ClipboardPopupLayout.cornerRadius
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        let resize = { [weak panel, weak history] (animated: Bool) in
            guard let panel, let history else { return }
            let frame = placement.frame(count: history.entries.count, hasMessage: history.accessMessage != nil)
            panel.resize(to: frame, animated: animated)
        }
        resize(false)
        // @Published sends before the new value is stored. Laying out the host
        // inside that callback can render the previous history at the new size.
        history.$entries.map(\.count).removeDuplicates()
            .combineLatest(history.$accessMessage.map { $0 != nil }.removeDuplicates())
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { _ in resize(true) }
            .store(in: &observers)

        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animate { panel.alphaValue = 0 }
        present(panel)
        guard self.panel === panel else { return }
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
        guard panel.isVisible else { return }
        panel.invalidateShadow()
        let workspace = NSWorkspace.shared.notificationCenter
        for publisher in [
            workspace.publisher(for: NSWorkspace.didActivateApplicationNotification),
            workspace.publisher(for: NSWorkspace.activeSpaceDidChangeNotification),
            NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
        ] {
            publisher.receive(on: DispatchQueue.main).sink { _ in close() }.store(in: &observers)
        }
        // A click in the original app may leave it active and send no activation notification.
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { _ in close() }) {
            mouseMonitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak panel] event in
            if event.window !== panel { close() }
            return event
        }) {
            mouseMonitors.append(monitor)
        }
    }

    // Lock, shutdown and disabling history must hide even an in-flight fade.
    func dismiss(animated: Bool = false) {
        finishFade()
        request?.cancel()
        request = nil
        observers.removeAll()
        mouseMonitors.forEach(NSEvent.removeMonitor)
        mouseMonitors.removeAll()
        guard let panel else { return }
        self.panel = nil
        panel.onDismiss = nil
        panel.handle = nil
        panel.ignoresMouseEvents = true
        panel.stopResizing()
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, !isScreenLocked() else {
            panel.close()
            return
        }

        // Ordering out releases nonactivating panel focus before the pending
        // paste. Bring it back only as a non-key, click-through visual.
        if panel.isKeyWindow {
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        fadingPanel = panel
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.10
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self, weak panel] in
            guard let self, let panel else { return }
            Task { @MainActor in
                guard self.fadingPanel === panel else { return }
                self.finishFade()
            }
        }
    }

    private func finishFade() {
        fadingPanel?.close()
        fadingPanel = nil
    }
}

private final class ClipboardPopupPanel: NSPanel {
    var onDismiss: (() -> Void)?
    var handle: ((NSEvent) -> Bool)?
    private var resizeTarget: CGRect?
    override var canBecomeKey: Bool { !ignoresMouseEvents }
    override var canBecomeMain: Bool { false }

    func resize(to target: CGRect, animated: Bool) {
        // The current frame can still be the old size when a second change
        // reverses the first. Compare against the destination, not that frame.
        guard target != (resizeTarget ?? frame) else { return }
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            stopResizing()
            setFrame(target, display: false)
            contentView?.layoutSubtreeIfNeeded()
            invalidateShadow()
            return
        }
        resizeTarget = target
        NSAnimationContext.runAnimationGroup { context in
            context.duration = ShelfMotion.duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animator().setFrame(target, display: true)
        } completionHandler: { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                guard self.resizeTarget == target else { return }
                self.resizeTarget = nil
                self.invalidateShadow()
            }
        }
    }

    func stopResizing() {
        guard resizeTarget != nil else { return }
        resizeTarget = nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            animator().setFrame(frame, display: false)
        }
    }

    override func resignKey() {
        super.resignKey()
        onDismiss?()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handle?(event) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handle?(event) == true || super.performKeyEquivalent(with: event)
    }
}

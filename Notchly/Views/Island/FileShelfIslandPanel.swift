import SwiftUI

/// Only the visible shelf may take keyboard focus for local clipboard shortcuts.
final class FileShelfIslandPanel: NSPanel {
    private weak var pasteTarget: ShelfPasteTarget.TargetView?
    private weak var previousKeyWindow: NSWindow?
    private var shelfIsSelected = false

    override var canBecomeKey: Bool { shelfIsSelected && pasteTarget != nil }
    override var canBecomeMain: Bool { false }

    fileprivate func beginPasting(_ target: ShelfPasteTarget.TargetView) {
        pasteTarget = target
        guard shelfIsSelected, isVisible, !isKeyWindow else { return }
        previousKeyWindow = NSApp.keyWindow
        makeKey()
    }

    fileprivate func endPasting(_ target: ShelfPasteTarget.TargetView) {
        guard pasteTarget === target else { return }
        pasteTarget = nil
        returnKeyboardFocus()
    }

    private func returnKeyboardFocus() {
        defer { previousKeyWindow = nil }
        guard isVisible, isKeyWindow else { return }
        if let previousKeyWindow, previousKeyWindow.isVisible, previousKeyWindow.canBecomeKey {
            previousKeyWindow.makeKey()
        } else {
            // Return keyboard focus to the active app without activating Notchly.
            // AppKit releases nonactivating panel focus on order-out.
            let animation = animationBehavior
            animationBehavior = .none
            orderOut(nil)
            orderFrontRegardless()
            animationBehavior = animation
        }
    }

    // SwiftUI can reuse a fading shelf on a quick return, without another
    // viewDidMoveToWindow. Keep the target attached but gate focus on selection.
    func setShelfSelected(_ selected: Bool) {
        guard selected != shelfIsSelected else { return }
        shelfIsSelected = selected
        guard let pasteTarget else { return }
        if selected { beginPasting(pasteTarget) }
        else { returnKeyboardFocus() }
    }

    private func handleShelfKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, shelfIsSelected, isKeyWindow, isVisible,
              let target = pasteTarget, target.window === self, !target.isHiddenOrHasHiddenAncestor else {
            return false
        }
        return target.handle?(event) ?? false
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleShelfKey(event) || super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if !handleShelfKey(event) { super.sendEvent(event) }
    }
}

struct ShelfPasteTarget: NSViewRepresentable {
    let handle: (NSEvent) -> Bool

    func makeNSView(context: Context) -> TargetView {
        let view = TargetView()
        view.handle = handle
        return view
    }

    func updateNSView(_ view: TargetView, context: Context) {
        view.handle = handle
    }

    final class TargetView: NSView {
        var handle: ((NSEvent) -> Bool)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            (window as? FileShelfIslandPanel)?.beginPasting(self)
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow !== window { (window as? FileShelfIslandPanel)?.endPasting(self) }
            super.viewWillMove(toWindow: newWindow)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

import AppKit

/// Windows that temporarily give the menu bar app a Dock presence.
@MainActor
protocol MenuBarWindowController: AnyObject {
    var window: NSWindow? { get }
}

extension MenuBarWindowController {
    func presentWindow() {
        guard let window else { return }
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if window.isMiniaturized { window.deminiaturize(nil) }

        // Let the status menu finish tracking and the activation policy change
        // take effect. A close or minimize in the meantime must win.
        DispatchQueue.main.async { [weak self, weak window] in
            guard let window, self?.window === window,
                  !NSApp.isHidden, !window.isMiniaturized else { return }
            let target = window.attachedSheet ?? window
            target.makeKeyAndOrderFront(nil)
            NSApp.activate()
            if !NSApp.isActive { target.orderFrontRegardless() }
        }
    }

    func restoreAccessoryPolicy(afterClosing closingWindow: NSWindow?) {
        // What's New floats, but unlike the island and utility panels it still
        // needs normal app activation while open or minimized.
        let hasOtherWindow = NSApp.windows.contains { candidate in
            candidate !== closingWindow &&
                (candidate.level == .normal || candidate.delegate is MenuBarWindowController) &&
                (candidate.isVisible || candidate.isMiniaturized)
        }
        if !hasOtherWindow {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

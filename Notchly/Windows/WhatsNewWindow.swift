//
//  WhatsNewWindow.swift
//  Notchly
//
//  Created by n0xbyte on 19.07.2026.
//

import AppKit
import SwiftUI

@MainActor
final class WhatsNewWindow: NSObject, NSWindowDelegate {
    private enum DefaultsKey {
        static let lastPresentedVersion = "lastPresentedWhatsNewVersion"
        static let sparkleHasLaunchedBefore = "SUHasLaunchedBefore"
    }

    private let defaults: UserDefaults
    private let wasExistingInstallAtLaunch: Bool
    private var window: NSWindow?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.wasExistingInstallAtLaunch = defaults.bool(
            forKey: DefaultsKey.sparkleHasLaunchedBefore
        )
        super.init()
    }

    func showIfNeeded() {
        showIfNeeded(allowVersionMismatch: false)
    }

    private func showIfNeeded(allowVersionMismatch: Bool) {
        let release = WhatsNewRelease.current
        let installedVersion = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String

        guard allowVersionMismatch || installedVersion == release.version else {
            return
        }

        guard let lastPresentedVersion = defaults.string(
            forKey: DefaultsKey.lastPresentedVersion
        ) else {
            defaults.set(release.version, forKey: DefaultsKey.lastPresentedVersion)

            if wasExistingInstallAtLaunch {
                show()
            }

            return
        }

        guard release.version.compare(lastPresentedVersion, options: .numeric) == .orderedDescending else {
            return
        }

        defaults.set(release.version, forKey: DefaultsKey.lastPresentedVersion)
        show()
    }

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let initialSize = NSSize(width: 560, height: 600)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )

        let rootView = WhatsNewView(release: .current) { [weak window] in
            window?.performClose(nil)
        }

        window.delegate = self
        window.tabbingMode = .disallowed
        window.title = "What's New in Notchly"
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: rootView)
        window.setContentSize(initialSize)
        window.center()
        return window
    }

#if DEBUG
    func simulateUpdateForTesting() {
        defaults.set("0", forKey: DefaultsKey.lastPresentedVersion)
        showIfNeeded(allowVersionMismatch: true)
    }
#endif

    func windowWillClose(_ notification: Notification) {
        let closingWindow = notification.object as? NSWindow
        window = nil

        let hasOtherVisibleWindow = NSApp.windows.contains { candidate in
            candidate !== closingWindow && candidate.level == .normal &&
                (candidate.isVisible || candidate.isMiniaturized)
        }

        if !hasOtherVisibleWindow {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

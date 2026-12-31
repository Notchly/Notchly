//
//  WhatsNewWindow.swift
//  Notchly
//
//  Created by n0xbyte on 19.07.2026.
//

import AppKit
import SwiftUI

@MainActor
final class WhatsNewWindow: NSObject, NSWindowDelegate, MenuBarWindowController {
    private enum DefaultsKey {
        static let lastPresentedVersion = "lastPresentedWhatsNewVersion"
        static let sparkleHasLaunchedBefore = "SUHasLaunchedBefore"
    }

    private let defaults: UserDefaults
    private let wasExistingInstallAtLaunch: Bool
    private(set) var window: NSWindow?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.wasExistingInstallAtLaunch = defaults.bool(
            forKey: DefaultsKey.sparkleHasLaunchedBefore
        )
        super.init()
    }

    func showIfNeeded() {
        let installedVersion = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String
        if recordLaunch(installedVersion: installedVersion) { show() }
    }

    /// Record a fresh install silently and present the notes once per upgrade.
    func recordLaunch(installedVersion: String?) -> Bool {
        let version = WhatsNewRelease.current.version
        guard installedVersion == version else { return false }
        let previous = defaults.string(forKey: DefaultsKey.lastPresentedVersion)
        if let previous, version.compare(previous, options: .numeric) != .orderedDescending {
            return false
        }
        defaults.set(version, forKey: DefaultsKey.lastPresentedVersion)
        return previous != nil || wasExistingInstallAtLaunch
    }

    func show() {
        if window == nil { window = makeWindow() }
        presentWindow()
    }

    func makeWindow() -> NSWindow {
        let initialSize = NSSize(width: 604, height: 660)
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
        window.level = .floating
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications]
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
        if recordLaunch(installedVersion: WhatsNewRelease.current.version) { show() }
    }
#endif

    func windowWillClose(_ notification: Notification) {
        window = nil
        restoreAccessoryPolicy(afterClosing: notification.object as? NSWindow)
    }
}

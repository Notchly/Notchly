//
//  SettingsWindow.swift
//  Notchly
//
//  Created by n0xbyte on 16.03.2026.
//

import SwiftUI
import AppKit

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let settingsManager: SettingsManager
    private let codexHookIntegrationManager: CodexHookIntegrationManager
    private let claudeHookIntegrationManager: ClaudeHookIntegrationManager
    private let cursorHookIntegrationManager: CursorHookIntegrationManager
    private let lockScreenIdentityManager: LockScreenIdentityManager

    init(
        settingsManager: SettingsManager,
        codexHookIntegrationManager: CodexHookIntegrationManager,
        claudeHookIntegrationManager: ClaudeHookIntegrationManager,
        cursorHookIntegrationManager: CursorHookIntegrationManager,
        lockScreenIdentityManager: LockScreenIdentityManager
    ) {
        self.settingsManager = settingsManager
        self.codexHookIntegrationManager = codexHookIntegrationManager
        self.claudeHookIntegrationManager = claudeHookIntegrationManager
        self.cursorHookIntegrationManager = cursorHookIntegrationManager
        self.lockScreenIdentityManager = lockScreenIdentityManager
        super.init()
    }

    func show() {
        settingsManager.refreshLaunchAtLoginStatus()

        let window = window ?? makeWindow()
        self.window = window
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let initialSize = NSSize(width: 860, height: 680)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        let rootView = SettingsView(
            settingsManager: settingsManager,
            codexHookIntegrationManager: codexHookIntegrationManager,
            claudeHookIntegrationManager: claudeHookIntegrationManager,
            cursorHookIntegrationManager: cursorHookIntegrationManager,
            lockScreenIdentityManager: lockScreenIdentityManager,
            onTitleChange: { [weak window] title in window?.title = title }
        )
        window.toolbarStyle = .unified
        window.tabbingMode = .disallowed
        window.delegate = self
        window.title = "Settings"
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: rootView)
        // Attaching the hosting controller sizes the window to the form's minimum.
        window.setContentSize(initialSize)
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        let closingWindow = notification.object as? NSWindow
        let hasOtherWindow = NSApp.windows.contains { candidate in
            candidate !== closingWindow && candidate.level == .normal &&
                (candidate.isVisible || candidate.isMiniaturized)
        }
        if !hasOtherWindow {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

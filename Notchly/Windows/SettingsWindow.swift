//
//  SettingsWindow.swift
//  Notchly
//
//  Created by n0xbyte on 16.03.2026.
//

import SwiftUI
import AppKit

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate, MenuBarWindowController {
    private(set) var window: NSWindow?
    private let settingsManager: SettingsManager
    private let codexHookIntegrationManager: CodexHookIntegrationManager
    private let claudeHookIntegrationManager: ClaudeHookIntegrationManager
    private let cursorHookIntegrationManager: CursorHookIntegrationManager
    private let lockScreenIdentityManager: LockScreenIdentityManager
    private let translationManager: TranslationManager
    private var navigation = SettingsNavigation()

    init(
        settingsManager: SettingsManager,
        codexHookIntegrationManager: CodexHookIntegrationManager,
        claudeHookIntegrationManager: ClaudeHookIntegrationManager,
        cursorHookIntegrationManager: CursorHookIntegrationManager,
        lockScreenIdentityManager: LockScreenIdentityManager,
        translationManager: TranslationManager
    ) {
        self.settingsManager = settingsManager
        self.codexHookIntegrationManager = codexHookIntegrationManager
        self.claudeHookIntegrationManager = claudeHookIntegrationManager
        self.cursorHookIntegrationManager = cursorHookIntegrationManager
        self.lockScreenIdentityManager = lockScreenIdentityManager
        self.translationManager = translationManager
        super.init()
    }

    func showExtensions() {
        navigation.searchText = ""
        navigation.section = .extensions
        show()
    }

    func show() {
        settingsManager.refreshLaunchAtLoginStatus()

        if window == nil { window = makeWindow() }
        presentWindow()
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
            translationManager: translationManager,
            navigation: navigation,
            onTitleChange: { [weak window] title in window?.title = title }
        )
        window.toolbarStyle = .unified
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .canJoinAllApplications]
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
        navigation = SettingsNavigation()
        restoreAccessoryPolicy(afterClosing: notification.object as? NSWindow)
    }
}

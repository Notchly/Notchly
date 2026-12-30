//
//  SkyLightOverlayController.swift
//  Notchly
//
//  Created by n0xbyte on 03.05.2026.
//

import AppKit
import Carbon.HIToolbox
import Combine
import Darwin
import SwiftUI
import SkyLightWindow

private final class ManagedSpaceFullscreenDetector {
    private typealias CopyManagedDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

    private let frameworkHandle: UnsafeMutableRawPointer?
    private let copyManagedDisplaySpaces: CopyManagedDisplaySpaces?

    init() {
        let handle = dlopen(
            "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight",
            RTLD_NOW
        )
        frameworkHandle = handle

        if let handle,
           let symbol = dlsym(handle, "SLSCopyManagedDisplaySpaces") {
            copyManagedDisplaySpaces = unsafeBitCast(
                symbol,
                to: CopyManagedDisplaySpaces.self
            )
        } else {
            copyManagedDisplaySpaces = nil
        }
    }

    deinit {
        if let frameworkHandle {
            dlclose(frameworkHandle)
        }
    }

    func isFullscreen(on displayID: CGDirectDisplayID, connection: Int32) -> Bool? {
        guard let copyManagedDisplaySpaces,
              let displayUUID = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
              let displayIdentifier = CFUUIDCreateString(nil, displayUUID) as String?,
              let managedDisplays = copyManagedDisplaySpaces(connection)?
                .takeRetainedValue() as? [[String: Any]],
              let managedDisplay = managedDisplays.first(where: {
                  ($0["Display Identifier"] as? String) == displayIdentifier
              }),
              let currentSpace = managedDisplay["Current Space"] as? [String: Any],
              let spaceType = currentSpace["type"] as? NSNumber else {
            return nil
        }

        return spaceType.intValue == 4
    }
}

@MainActor
final class SkyLightOverlayController {
    private let environment: AppEnvironment
    private let translationPanel = TranslationPanelController()
    private lazy var automaticTranslation = AutomaticTranslationController(manager: environment.translationManager)
    private lazy var clipboardPopup = ClipboardPopupController(history: environment.fileShelf.history)
    private lazy var clipboardShortcut = ClipboardShortcut { [weak self] in
        guard let self, self.environment.lockScreenOverlayModel.state == .music,
              !self.environment.translationManager.presentation.usesPanel,
              self.environment.settingsManager.clipboardHistoryEnabled else { return }
        self.clipboardPopup.toggle()
    }
    private var clipboardObserver: AnyCancellable?
    private var keyObservers = Set<AnyCancellable>()
    private var canShowMediaStatus = false
    private lazy var keyControls = IslandKeyControls(
        hold: PasteHold(
            destination: { [weak self] in self?.pasteDestination() },
            open: { [weak self] in self?.clipboardPopup.toggle() }
        ),
        apply: { [weak self] key, step in self?.applyMediaKey(key, step: step) ?? false },
        statusChanged: { [weak self] status in
            guard let settings = self?.environment.settingsManager, settings.mediaKeyStatus != status else { return }
            settings.mediaKeyStatus = status
        }
    )
    private lazy var codexIndicator = CodexIndicatorController(settings: environment.settingsManager) { [weak self] in
        guard let self, let frame = self.islandWindowController?.window?.frame else { return nil }
        return (CGPoint(x: frame.midX, y: frame.maxY), self.currentClosedHeight)
    }
    private let managedSpaceFullscreenDetector = ManagedSpaceFullscreenDetector()
    private var islandWindowController: NSWindowController?
    private var lockScreenWindowController: NSWindowController?
    private var screenChangeObserver: NSObjectProtocol?
    private var screenWakeObserver: NSObjectProtocol?
    private var screenRefreshTask: Task<Void, Never>?
    private var lockScreenWindowCloseTask: Task<Void, Never>?
    private var fullscreenRefreshTask: Task<Void, Never>?
    private var fullscreenPollingTask: Task<Void, Never>?
    private var currentScreenID: CGDirectDisplayID?
    private var currentScreen: NSScreen?
    private var unlockedScreenFrames: [CGDirectDisplayID: NSRect] = [:]
    private var currentClosedHeight = IslandHeightResolver.fallbackHeight
    private var displayTargetCancellable: AnyCancellable?
    private var hideWhenFullscreenCancellable: AnyCancellable?
    private var lockStateCancellable: AnyCancellable?
    private var musicContentCancellable: AnyCancellable?
    private var workspaceActivationObserver: NSObjectProtocol?
    private var activeSpaceObserver: NSObjectProtocol?
    private var isIslandHiddenForFullscreen = false

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    func show() {
        codexIndicator.start(agents: environment.agentEventManager, lock: environment.lockScreenOverlayModel)
        installScreenObserver()
        installSettingsObserver()
        updateOverlayScreen(force: true)
        installTranslationObservers()
        automaticTranslation.start()
    }

    private func installTranslationObservers() {
        let manager = environment.translationManager
        manager.refreshFullscreen = { [weak self] in self?.evaluateFullscreenVisibility() }
        environment.agentEventManager.$currentEvent
            .map { $0?.kind == .accessRequest }
            .removeDuplicates()
            .sink { [weak manager] in manager?.setApproval($0) }
            .store(in: &keyObservers)
        manager.$presentation
            .map { $0 == .selection ? .closed : $0 }
            .removeDuplicates()
            .sink { [weak self] mode in
                guard let self else { return }
                self.environment.dynamicManager.translationPresentation = mode
                if mode.usesPanel {
                    self.clipboardPopup.dismiss()
                    (self.islandWindowController?.window as? FileShelfIslandPanel)?.setShelfSelected(false)
                }
                if mode == .island { self.islandWindowController?.window?.orderOut(nil) }
                if let screen = self.currentScreen ?? self.targetScreen() {
                    self.placeTranslation(mode, on: screen)
                    if mode != .island { self.showIslandWindow(on: screen) }
                } else {
                    self.translationPanel.dismiss()
                }
            }.store(in: &keyObservers)
    }

    private func placeTranslation(_ mode: TranslationManager.Presentation, on screen: NSScreen) {
        translationPanel.present(mode, manager: environment.translationManager, on: screen,
            islandFrame: islandWindowFrame(for: screen, size: islandWindowSize))
    }

    func stop() {
        automaticTranslation.stop()
        translationPanel.dismiss()
        codexIndicator.stop()
        keyObservers.removeAll()
        keyControls.stop()
        canShowMediaStatus = false
        clipboardObserver = nil
        updateClipboardShortcut(enabled: false)
        environment.fileShelf.history.setMonitoring(false, locked: false)
        screenRefreshTask?.cancel()
        screenRefreshTask = nil
        lockScreenWindowCloseTask?.cancel()
        lockScreenWindowCloseTask = nil
        fullscreenRefreshTask?.cancel()
        fullscreenRefreshTask = nil
        fullscreenPollingTask?.cancel()
        fullscreenPollingTask = nil
        displayTargetCancellable?.cancel()
        displayTargetCancellable = nil
        hideWhenFullscreenCancellable?.cancel()
        hideWhenFullscreenCancellable = nil
        lockStateCancellable?.cancel()
        lockStateCancellable = nil
        musicContentCancellable?.cancel()
        musicContentCancellable = nil
        isIslandHiddenForFullscreen = false

        if let screenChangeObserver {
            NotificationCenter.default.removeObserver(screenChangeObserver)
            self.screenChangeObserver = nil
        }
        if let screenWakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(screenWakeObserver)
            self.screenWakeObserver = nil
        }

        if let workspaceActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceActivationObserver)
            self.workspaceActivationObserver = nil
        }

        if let activeSpaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activeSpaceObserver)
            self.activeSpaceObserver = nil
        }

        islandWindowController?.close()
        islandWindowController = nil
        lockScreenWindowController?.close()
        lockScreenWindowController = nil
        environment.lockScreenOverlayModel.isArtworkExpanded = false
        environment.lockScreenWallpaperManager.hide()
        currentScreenID = nil
        currentScreen = nil
        unlockedScreenFrames.removeAll()
        currentClosedHeight = IslandHeightResolver.fallbackHeight
    }

    private func installScreenObserver() {
        guard screenChangeObserver == nil else { return }

        screenChangeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleOverlayScreenRefresh()
            }
        }

        screenWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard self?.environment.lockScreenOverlayModel.state == .locked else { return }
                self?.scheduleOverlayScreenRefresh()
            }
        }
    }

    private func installSettingsObserver() {
        guard displayTargetCancellable == nil else { return }

        let settings = environment.settingsManager
        installKeyObservers(settings)
        clipboardObserver = settings.$clipboardHistoryEnabled
            .combineLatest(environment.lockScreenOverlayModel.$state)
            .sink { [weak self] enabled, state in
                guard let self else { return }
                self.environment.fileShelf.history.setMonitoring(enabled, locked: state == .locked)
                self.updateClipboardShortcut(enabled: enabled && state == .music)
            }
        displayTargetCancellable = settings.$displayTarget
            .combineLatest(settings.$pinnedDisplayID, settings.$displayPosition)
            .removeDuplicates { $0 == $1 }
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateOverlayScreen()
                }
            }

        hideWhenFullscreenCancellable = environment.settingsManager.$hideNotchWhenFullscreen
            .removeDuplicates()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateFullscreenMonitoring()
                }
            }

        lockStateCancellable = environment.lockScreenOverlayModel.$state
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateOverlayWindows()
                    self?.updateFullscreenMonitoring()
                }
            }

        // SwiftUI updates the player in place. Only its availability changes
        // whether the panel should intercept clicks on the lock screen.
        musicContentCancellable = environment.musicManager.nowPlayingAvailability
            .combineLatest(environment.settingsManager.$showMusic)
            .map { $0 && $1 }
            .removeDuplicates()
            .sink { [weak self] isInteractive in
                guard let self, self.environment.lockScreenOverlayModel.state == .locked else { return }
                self.lockScreenWindowController?.window?.ignoresMouseEvents = !isInteractive
            }
    }

    private func scheduleOverlayScreenRefresh() {
        screenRefreshTask?.cancel()

        screenRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                self?.screenRefreshTask = nil
                self?.updateOverlayScreen()
            }
        }
    }

    private func updateOverlayScreen(force: Bool = false) {
        codexIndicator.refresh()
        environment.lockScreenWallpaperManager.recoverWhenIdle()
        guard let screen = targetScreen() else { return }

        defer {
            let mode = environment.dynamicManager.translationPresentation
            if mode.visible { placeTranslation(mode, on: screen) }
        }
        let screenID = displayID(for: screen)
        let didChangeDisplay = currentScreenID != screenID

        if environment.lockScreenOverlayModel.state == .music,
           let screenID {
            unlockedScreenFrames[screenID] = screen.frame
        }

        if !force, islandWindowController != nil, !didChangeDisplay {
            currentScreen = screen
            updateIslandWindowFrame(on: screen)

            if environment.lockScreenOverlayModel.state == .locked,
               let lockScreenWindow = lockScreenWindowController?.window {
                updateLockScreenBackdrop()
                let nextFrame = lockScreenWindowFrame(for: screen)
                if !framesMatchOnBackingGrid(
                    lockScreenWindow.frame,
                    nextFrame,
                    scale: screen.backingScaleFactor
                ) {
                    if let host = lockScreenWindow.contentViewController as? NSHostingController<LockScreenOverlayRootView> {
                        host.rootView = lockScreenPlayer(on: screen)
                    }
                    lockScreenWindow.setFrame(nextFrame, display: true)
                }
            }

            return
        }

        islandWindowController?.close()
        islandWindowController = nil
        lockScreenWindowController?.close()
        lockScreenWindowController = nil
        lockScreenWindowCloseTask?.cancel()
        lockScreenWindowCloseTask = nil

        currentScreen = screen
        currentScreenID = screenID
        currentClosedHeight = IslandHeightResolver.closedHeight(for: screen)
        updateOverlayWindows()
        updateFullscreenMonitoring()
    }

    private func updateOverlayWindows() {
        guard let screen = currentScreen ?? targetScreen() else { return }
        currentScreen = screen

        switch environment.lockScreenOverlayModel.state {
        case .locked:
            lockScreenWindowCloseTask?.cancel()
            lockScreenWindowCloseTask = nil
            setIslandHiddenForFullscreen(false, on: screen)
            showIslandWindow(on: screen)
            updateLockScreenBackdrop()
            showLockScreenWindow(on: screen)
            lockScreenWindowController?.window?.ignoresMouseEvents =
                !settingsManagerAllowsLockScreenPlayer

        case .music:
            environment.lockScreenWallpaperManager.hide()
            lockScreenWindowController?.window?.ignoresMouseEvents = true
            if lockScreenWindowController == nil {
                environment.lockScreenOverlayModel.isArtworkExpanded = false
                showIslandWindow(on: screen)
            } else {
                showIslandWindow(on: screen)
                scheduleLockScreenWindowCloseAfterUnlock()
            }
        }
    }

    private func showIslandWindow(on screen: NSScreen) {
        if islandWindowController == nil {
            islandWindowController = makeIslandWindowController(on: screen)
        }

        updateIslandWindowFrame(on: screen)
        if isIslandHiddenForFullscreen || environment.dynamicManager.translationPresentation == .island {
            islandWindowController?.window?.orderOut(nil)
        } else {
            islandWindowController?.window?.orderFrontRegardless()
        }
    }

    private func updateLockScreenBackdrop() {
        environment.lockScreenWallpaperManager.show(
            model: environment.lockScreenOverlayModel,
            musicManager: environment.musicManager,
            settingsManager: environment.settingsManager
        )
    }

    private func lockScreenPlayer(on screen: NSScreen) -> LockScreenOverlayRootView {
        LockScreenOverlayRootView(
            model: environment.lockScreenOverlayModel,
            settingsManager: environment.settingsManager,
            musicManager: environment.musicManager,
            layout: LockScreenPlayerLayout(screenSize: screen.frame.size)
        )
    }

    private func showLockScreenWindow(on screen: NSScreen) {
        guard lockScreenWindowController == nil else { return }

        environment.lockScreenOverlayModel.isArtworkExpanded = false

        let isInteractive = settingsManagerAllowsLockScreenPlayer
        let windowFrame = lockScreenWindowFrame(for: screen)

        let window = NSPanel(
            contentRect: windowFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.hidesOnDeactivate = false
        window.isMovable = false
        window.level = .init(rawValue: Int(Int32.max - 2))
        window.collectionBehavior = [
            .fullScreenAuxiliary,
            .stationary,
            .canJoinAllSpaces,
            .ignoresCycle,
        ]
        window.canBecomeVisibleWithoutLogin = true
        window.ignoresMouseEvents = !isInteractive
        window.contentViewController = NSHostingController(rootView: lockScreenPlayer(on: screen))
        configureTransparentLockScreenWindow(window)
        configureOverlayWindow(window)
        SkyLightOperator.shared.delegateWindow(window)
        window.setFrame(windowFrame, display: true)

        lockScreenWindowController = NSWindowController(window: window)
        window.orderFrontRegardless()
        window.setFrame(windowFrame, display: true)
    }

    private var settingsManagerAllowsLockScreenPlayer: Bool {
        environment.settingsManager.showMusic && environment.musicManager.hasNowPlayingContent
    }

    private func configureTransparentLockScreenWindow(_ window: NSWindow?) {
        guard let window else { return }

        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.contentView?.wantsLayer = true
        window.contentView?.layer?.backgroundColor = NSColor.clear.cgColor
    }

    private func scheduleLockScreenWindowCloseAfterUnlock() {
        lockScreenWindowCloseTask?.cancel()

        lockScreenWindowCloseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(
                LockScreenTransitionTiming.windowCloseDelayMilliseconds
            ))
            guard !Task.isCancelled else { return }
            guard let self,
                  self.environment.lockScreenOverlayModel.state == .music,
                  let screen = self.screenForCurrentDisplay() else {
                return
            }

            self.currentScreen = screen
            self.environment.lockScreenOverlayModel.isArtworkExpanded = false
            self.lockScreenWindowController?.close()
            self.lockScreenWindowController = nil
            self.showIslandWindow(on: screen)
            self.updateFullscreenMonitoring()
            self.lockScreenWindowCloseTask = nil
        }
    }

    private func updateFullscreenMonitoring() {
        let shouldMonitor = environment.settingsManager.hideNotchWhenFullscreen &&
            environment.lockScreenOverlayModel.state == .music

        guard shouldMonitor else {
            fullscreenRefreshTask?.cancel()
            fullscreenRefreshTask = nil
            fullscreenPollingTask?.cancel()
            fullscreenPollingTask = nil
            uninstallFullscreenObservers()

            if let screen = currentScreen ?? targetScreen() {
                setIslandHiddenForFullscreen(false, on: screen)
            }
            return
        }

        installFullscreenObserversIfNeeded()
        startFullscreenPollingIfNeeded()
        scheduleFullscreenVisibilityRefresh()
    }

    private func evaluateFullscreenVisibility() {
        guard environment.settingsManager.hideNotchWhenFullscreen,
              environment.lockScreenOverlayModel.state == .music,
              let screen = currentScreen ?? targetScreen() else {
            return
        }

        setIslandHiddenForFullscreen(isFullscreenWindowVisible(on: screen), on: screen)
    }

    private func installFullscreenObserversIfNeeded() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter

        if workspaceActivationObserver == nil {
            workspaceActivationObserver = workspaceCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scheduleFullscreenVisibilityRefresh()
                }
            }
        }

        if activeSpaceObserver == nil {
            activeSpaceObserver = workspaceCenter.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scheduleFullscreenVisibilityRefresh()
                }
            }
        }
    }

    private func uninstallFullscreenObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter

        if let workspaceActivationObserver {
            workspaceCenter.removeObserver(workspaceActivationObserver)
            self.workspaceActivationObserver = nil
        }

        if let activeSpaceObserver {
            workspaceCenter.removeObserver(activeSpaceObserver)
            self.activeSpaceObserver = nil
        }
    }

    private func scheduleFullscreenVisibilityRefresh() {
        fullscreenRefreshTask?.cancel()

        // Workspace events provide the fast path for native fullscreen transitions.
        fullscreenRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }

            self?.evaluateFullscreenVisibility()
            self?.fullscreenRefreshTask = nil
        }
    }

    private func startFullscreenPollingIfNeeded() {
        guard fullscreenPollingTask == nil else { return }

        // HTML5 video can enter fullscreen without activating another app or Space.
        // A low-frequency fallback is the only permission-free way to catch it.
        fullscreenPollingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self else { return }
                self.evaluateFullscreenVisibility()
            }
        }
    }

    private func installKeyObservers(_ settings: SettingsManager) {
        settings.$islandMediaKeys.removeDuplicates()
            .sink { ManualSystemControlMonitor.shared.islandOnly = $0 }
            .store(in: &keyObservers)

        DistributedNotificationCenter.default().publisher(for: Notification.Name(
            kTISNotifySelectedKeyboardInputSourceChanged as String
        ))
        .receive(on: DispatchQueue.main)
        .sink { _ in ClipboardPaste.refreshLayout() }
        .store(in: &keyObservers)
        ClipboardPaste.refreshLayout()

        let hold = settings.$clipboardHistoryEnabled
            .combineLatest(settings.$holdToShowClipboard, environment.translationManager.$presentation)
            .map { $0 && $1 && !$2.usesPanel }
            .removeDuplicates()
        let media = settings.$islandMediaKeys.combineLatest(settings.$showSoundStatus, settings.$showBrightnessStatus)
            .map { $0 && ($1 || $2) }
        // Check trust again when the user returns from Accessibility settings.
        let active = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didDeactivateApplicationNotification)
                .filter { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == "com.apple.systempreferences" })
            .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidWakeNotification))
            .map { _ in () }
            .merge(with: settings.retryKeyControls)
            .prepend(())
        hold.combineLatest(media, environment.lockScreenOverlayModel.$state, active)
            .sink { [weak self] hold, media, state, _ in
                self?.keyControls.configure(paste: hold && state == .music, mediaKeys: media && state == .music)
            }
            .store(in: &keyObservers)
    }

    private func pasteDestination() -> pid_t? {
        guard environment.lockScreenOverlayModel.state == .music,
              environment.settingsManager.clipboardHistoryEnabled, environment.settingsManager.holdToShowClipboard,
              !environment.translationManager.presentation.usesPanel,
              !clipboardPopup.isOpen, !(NSApp.keyWindow is FileShelfIslandPanel),
              let app = NSWorkspace.shared.frontmostApplication, app.isActive, app.processIdentifier != getpid(),
              !IsSecureEventInputEnabled(), ClipboardPaste.available, !isScreenLocked() else { return nil }
        return app.processIdentifier
    }

    private func applyMediaKey(_ key: Int, step: Float) -> Bool {
        let settings = environment.settingsManager
        guard settings.islandMediaKeys, environment.lockScreenOverlayModel.state == .music,
              canShowMediaStatus, !isIslandHiddenForFullscreen, islandWindowController?.window?.isVisible == true,
              !isScreenLocked() else { return false }
        switch key {
        case 0, 1, 7: return settings.showSoundStatus && environment.musicManager.handleVolumeKey(key, step: step)
        case 2, 3: return settings.showBrightnessStatus && environment.brightnessManager.handleBrightnessKey(key, step: step)
        default: return false
        }
    }

    private func updateClipboardShortcut(enabled: Bool) {
        let shelf = environment.fileShelf
        if enabled {
            shelf.historyShortcutAvailable = clipboardShortcut.register()
        } else {
            clipboardPopup.dismiss()
            clipboardShortcut.unregister()
            shelf.historyShortcutAvailable = false
        }
    }

    private func setIslandHiddenForFullscreen(_ hidden: Bool, on screen: NSScreen) {
        guard isIslandHiddenForFullscreen != hidden else { return }

        isIslandHiddenForFullscreen = hidden
        environment.translationManager.setFullscreenHidden(hidden)
        codexIndicator.hiddenForFullscreen = hidden

        if hidden {
            islandWindowController?.window?.orderOut(nil)
        } else if environment.lockScreenOverlayModel.state == .music {
            showIslandWindow(on: screen)
        }
    }

    private func isFullscreenWindowVisible(on screen: NSScreen) -> Bool {
        guard let displayID = displayID(for: screen) else {
            return false
        }

        if managedSpaceFullscreenDetector.isFullscreen(
            on: displayID,
            connection: SkyLightOperator.shared.connection
        ) == true {
            return true
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let screenBounds = CGDisplayBounds(displayID).standardized
        let edgeTolerance: CGFloat = 4
        let windowInfoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]]

        return windowInfoList?.contains { info in
            guard let ownerPID = windowOwnerPID(in: info),
                  ownerPID != ownPID,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  (numericValue(info[kCGWindowAlpha as String]) ?? 1) > 0.01,
                  let bounds = windowBounds(in: info) else {
                return false
            }

            let windowBounds = bounds.standardized
            return windowBounds.minX <= screenBounds.minX + edgeTolerance &&
                windowBounds.maxX >= screenBounds.maxX - edgeTolerance &&
                windowBounds.minY <= screenBounds.minY + edgeTolerance &&
                windowBounds.maxY >= screenBounds.maxY - edgeTolerance
        } ?? false
    }

    private func windowOwnerPID(in info: [String: Any]) -> pid_t? {
        if let pid = info[kCGWindowOwnerPID as String] as? pid_t {
            return pid
        }

        if let pid = info[kCGWindowOwnerPID as String] as? Int {
            return pid_t(pid)
        }

        return nil
    }

    private func windowBounds(in info: [String: Any]) -> CGRect? {
        guard let boundsInfo = info[kCGWindowBounds as String] as? [String: Any] else {
            return nil
        }

        let x = numericValue(boundsInfo["X"]) ?? 0
        let y = numericValue(boundsInfo["Y"]) ?? 0
        guard let width = numericValue(boundsInfo["Width"]),
              let height = numericValue(boundsInfo["Height"]) else {
            return nil
        }

        return CGRect(x: x, y: y, width: width, height: height)
    }

    private func numericValue(_ value: Any?) -> CGFloat? {
        switch value {
        case let value as CGFloat:
            return value
        case let value as Double:
            return CGFloat(value)
        case let value as Float:
            return CGFloat(value)
        case let value as Int:
            return CGFloat(value)
        case let value as NSNumber:
            return CGFloat(truncating: value)
        default:
            return nil
        }
    }

    private func makeIslandWindowController(on screen: NSScreen) -> NSWindowController {
        let size = islandWindowSize
        let window = FileShelfIslandPanel(
            contentRect: islandWindowFrame(for: screen, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.isMovable = false
        window.level = .init(rawValue: Int(Int32.max - 3))
        window.collectionBehavior = [
            .fullScreenAuxiliary,
            .stationary,
            .canJoinAllSpaces,
            .ignoresCycle,
        ]
        window.canBecomeVisibleWithoutLogin = true
        configureOverlayWindow(window)

        let view = ContentView(
            batteryManager: environment.batteryManager,
            settingsManager: environment.settingsManager,
            dynamicManager: environment.dynamicManager,
            musicManager: environment.musicManager,
            focusManager: environment.focusManager,
            timerManager: environment.timerManager,
            agendaManager: environment.agendaManager,
            fileShelf: environment.fileShelf,
            brightnessManager: environment.brightnessManager,
            networkStatusManager: environment.networkStatusManager,
            agentEventManager: environment.agentEventManager,
            codexIndicator: codexIndicator,
            lockScreenOverlayModel: environment.lockScreenOverlayModel,
            animationsEnabled: true,
            resumeTranslation: { [weak self] in self?.environment.translationManager.resume() },
            onShelfSelectionChange: { [weak window] in window?.setShelfSelected($0) },
            onMediaAvailabilityChange: { [weak self] in self?.canShowMediaStatus = $0 },
            onClosedHeightChange: { [weak self] height in
                guard self?.environment.lockScreenOverlayModel.state == .music else { return }
                self?.currentClosedHeight = height
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

        window.contentViewController = NSHostingController(rootView: view)
        SkyLightOperator.shared.delegateWindow(window)

        return NSWindowController(window: window)
    }

    private func updateIslandWindowFrame(on screen: NSScreen) {
        guard let window = islandWindowController?.window else { return }

        let nextFrame = islandWindowFrame(for: screen, size: islandWindowSize)
        guard !framesMatchOnBackingGrid(
            window.frame,
            nextFrame,
            scale: screen.backingScaleFactor
        ) else {
            return
        }

        window.setFrame(nextFrame, display: true)
    }

    private var islandWindowSize: CGSize {
        CGSize(width: 456, height: 280)
    }

    private func lockScreenWindowFrame(for screen: NSScreen) -> NSRect {
        let layout = LockScreenPlayerLayout(screenSize: screen.frame.size)
        let frame = NSRect(
            x: screen.frame.midX - layout.panelSize.width / 2,
            y: screen.frame.maxY - layout.topInset - layout.panelSize.height,
            width: layout.panelSize.width,
            height: layout.panelSize.height
        )
        return alignedToBackingPixelGrid(frame, scale: screen.backingScaleFactor)
    }

    private func stableUnlockedFrame(for screen: NSScreen) -> NSRect {
        guard let screenID = displayID(for: screen) else { return screen.frame }
        return unlockedScreenFrames[screenID] ?? screen.frame
    }

    private func islandWindowFrame(for screen: NSScreen, size: CGSize) -> NSRect {
        let positioningFrame = stableUnlockedFrame(for: screen)
        let center = DisplayPlacement.centerX(
            in: positioningFrame, panelWidth: size.width,
            hasCutout: screen.safeAreaInsets.top > 0,
            position: environment.settingsManager.displayPosition
        )
        let frame = NSRect(
            x: center - size.width / 2,
            y: positioningFrame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        return alignedToBackingPixelGrid(frame, scale: screen.backingScaleFactor)
    }

    private func alignedToBackingPixel(_ value: CGFloat, scale: CGFloat) -> CGFloat {
        (value * scale).rounded() / scale
    }

    private func alignedToBackingPixelGrid(_ frame: NSRect, scale: CGFloat) -> NSRect {
        let scale = max(scale, 1)
        let minX = alignedToBackingPixel(frame.minX, scale: scale)
        let maxX = alignedToBackingPixel(frame.maxX, scale: scale)
        let minY = alignedToBackingPixel(frame.minY, scale: scale)
        let maxY = alignedToBackingPixel(frame.maxY, scale: scale)

        return NSRect(
            x: minX,
            y: minY,
            width: maxX - minX,
            height: maxY - minY
        )
    }

    private func framesMatchOnBackingGrid(
        _ lhs: NSRect,
        _ rhs: NSRect,
        scale: CGFloat
    ) -> Bool {
        alignedToBackingPixelGrid(lhs, scale: scale) ==
            alignedToBackingPixelGrid(rhs, scale: scale)
    }

    private func screenForCurrentDisplay() -> NSScreen? {
        if let currentScreenID,
           let matchingScreen = NSScreen.screens.first(where: {
               displayID(for: $0) == currentScreenID
           }) {
            return matchingScreen
        }

        return targetScreen()
    }

    private func configureOverlayWindow(_ window: NSWindow?) {
        guard let window else { return }
        window.acceptsMouseMovedEvents = false
    }

    private func targetScreen() -> NSScreen? {
        let screens = NSScreen.screens

        guard !screens.isEmpty else { return nil }

        let pinned = environment.settingsManager.pinnedDisplayID
        if !pinned.isEmpty, let match = screens.first(where: { DisplayPlacement.identifier(for: $0) == pinned }) {
            return match
        }
        switch environment.settingsManager.displayTarget {
        case .main:
            return NSScreen.main
                ?? screens.first

        case .builtIn:
            return builtInScreen(in: screens)
                ?? primaryNotchedScreen(in: screens)
                ?? NSScreen.main
                ?? screens.first
        }
    }

    private func primaryNotchedScreen(in screens: [NSScreen]) -> NSScreen? {
        return screens
            .max { lhs, rhs in
                lhs.safeAreaInsets.top < rhs.safeAreaInsets.top
            }
            .flatMap { $0.safeAreaInsets.top > 0 ? $0 : nil }
    }

    private func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }

        return CGDirectDisplayID(number.uint32Value)
    }

    private func builtInScreen(in screens: [NSScreen]) -> NSScreen? {
        screens.first { screen in
            guard let displayID = displayID(for: screen) else { return false }
            return CGDisplayIsBuiltin(displayID) != 0
        }
    }
}

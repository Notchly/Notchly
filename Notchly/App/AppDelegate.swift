//
//  AppDelegate.swift
//  Notchly
//
//  Created by n0xbyte on 16.03.2026.
//

import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let environment = AppEnvironment()
    private var startupTask: Task<Void, Never>?
    private var networkSetting: AnyCancellable?
    private var grokBotSetting: AnyCancellable?
    private lazy var grokBotMonitor = GrokBotNotificationMonitor { [weak self] in
        guard let self, self.environment.lockScreenOverlayModel.state == .music else { return }
        self.environment.agentEventManager.receiveGrokBotNotification()
    }
    private var isPrimaryInstance: Bool?

    private lazy var translationService = TranslationServiceProvider(manager: environment.translationManager)
    private lazy var translationLifecycle = TranslationLifecycle(manager: environment.translationManager)

    private lazy var menuController = AppMenuController(
        settingsWindow: environment.settingsWindow,
        whatsNewWindow: environment.whatsNewWindow,
        updaterController: environment.updaterController,
        agentEventManager: environment.agentEventManager,
        translationManager: environment.translationManager
    )

    private lazy var lockScreenController = LockScreenStateController(
        model: environment.lockScreenOverlayModel,
        onLocked: { [weak self] in
            self?.translationLifecycle.setLocked(true)
            ShelfQuickLook.close()
        },
        onUnlocked: { [weak self, environment] in
            self?.translationLifecycle.setLocked(false)
            environment.lockScreenWallpaperManager.hide()
        }
    )

    private lazy var overlayController = SkyLightOverlayController(
        environment: environment
    )

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard validateSingleRunningInstance() else { return }
        environment.lockScreenWallpaperManager.recoverSynchronously()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard validateSingleRunningInstance() else { return }

        NSApp.setActivationPolicy(.accessory)

        menuController.install()
        environment.agentEventManager.start()
        grokBotSetting = environment.settingsManager.$showGrokBotNotifications
            .removeDuplicates()
            .sink { [weak self] enabled in
                if enabled { self?.grokBotMonitor.start() } else { self?.grokBotMonitor.stop() }
            }
        environment.musicManager.start()
        let network = environment.networkStatusManager
        networkSetting = environment.settingsManager.$showNetworkStatus
            .removeDuplicates()
            .sink { enabled in
                if enabled { network.start() } else { network.stop() }
            }
        overlayController.show()
        translationLifecycle.start()
        lockScreenController.start()
        NSApp.servicesProvider = translationService
        environment.lockScreenIdentityManager.start(
            observing: environment.lockScreenOverlayModel
        )

        startupTask?.cancel()
        startupTask = Task { @MainActor [weak self] in
            guard let self else { return }

            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self.environment.focusManager.start()

            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self.environment.brightnessManager.start()
            self.environment.whatsNewWindow.showIfNeeded()
            self.startupTask = nil
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard isPrimaryInstance == true else { return }
        startupTask?.cancel()
        startupTask = nil
        ShelfQuickLook.close()
        environment.musicManager.stop()
        grokBotSetting = nil
        grokBotMonitor.stop()
        environment.agentEventManager.stop()
        environment.focusManager.stop()
        environment.brightnessManager.stop()
        networkSetting = nil
        environment.networkStatusManager.stop()
        environment.lockScreenIdentityManager.stop()
        NSApp.servicesProvider = nil
        translationLifecycle.stop()
        lockScreenController.stop()
        overlayController.stop()
    }

    @discardableResult
    private func validateSingleRunningInstance() -> Bool {
        if let isPrimaryInstance { return isPrimaryInstance }
        isPrimaryInstance = true

        guard let bundleIdentifier = Bundle.main.bundleIdentifier else {
            return true
        }

        let currentProcessIdentifier = ProcessInfo.processInfo.processIdentifier
        let otherInstances = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .filter { $0.processIdentifier != currentProcessIdentifier }

        guard let existingInstance = otherInstances.first else {
            return true
        }

        isPrimaryInstance = false
        existingInstance.activate(options: [.activateAllWindows])
        NSApp.terminate(nil)
        return false
    }
}

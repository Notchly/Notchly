//
//  AppEnvironment.swift
//  Notchly
//
//  Created by n0xbyte on 03.05.2026.
//

import AppKit
import Metal
import Foundation
import Combine
import CoreGraphics
import Darwin
import IOKit
import IOKit.graphics
import ObjectiveC.runtime
import Sparkle

@_silgen_name("CGDisplayIOServicePort")
private func CGDisplayIOServicePort(_ display: CGDirectDisplayID) -> io_service_t

private typealias DisplayServicesGetBrightnessFunction =
    @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
private typealias DisplayServicesSetBrightnessFunction =
    @convention(c) (CGDirectDisplayID, Float) -> Int32

@MainActor
final class AppEnvironment {
    private let updaterUserDriverDelegate = SparkleUserDriverDelegate()

    lazy var musicManager = MusicManager(settingsManager: settingsManager)
    let settingsManager = SettingsManager()
    let focusManager = FocusManager()
    let timerManager = FocusTimerManager()
    let agendaManager = AgendaManager()
    let fileShelf = FileShelf()
    let brightnessManager = BrightnessManager()
    let networkStatusManager = NetworkStatusManager()
    lazy var agentEventManager = AgentEventManager(settingsManager: settingsManager)
    let codexHookIntegrationManager = CodexHookIntegrationManager()
    let claudeHookIntegrationManager = ClaudeHookIntegrationManager()
    let cursorHookIntegrationManager = CursorHookIntegrationManager()
    let lockScreenOverlayModel = LockScreenOverlayModel()
    let lockScreenWallpaperManager = LockScreenWallpaperManager()
    let lockScreenIdentityManager = LockScreenIdentityManager()
    let whatsNewWindow = WhatsNewWindow()

    lazy var updaterController = SPUStandardUpdaterController(
        startingUpdater: false,
        updaterDelegate: nil,
        userDriverDelegate: updaterUserDriverDelegate
    )

    lazy var batteryManager = BatteryManager()

    lazy var dynamicManager = DynamicManager(
        batteryManager: batteryManager,
        musicManager: musicManager,
        settingsManager: settingsManager,
        agentEventManager: agentEventManager
    )

    // Evaluated only when the card is opened or translation is requested.
    private static let translationRequirement: String? = {
        guard LlamaEngine.isAvailable else { return "Requires a native Apple Silicon build of Notchly." }
        return MTLCreateSystemDefaultDevice() == nil ? "Requires a Metal-capable GPU." : nil
    }()

    lazy var extensions: BuiltInExtensions = {
        let manager = TranslationManager(
            store: ModelStore(), engine: LlamaEngine(),
            requirements: { AppEnvironment.translationRequirement },
            copy: { [weak self] value in
                guard TranslationServiceProvider.write(value) else { return false }
                self?.fileShelf.history.ignoreCurrentCopy()
                return true
            }
        )
        manager.showExtensions = { [weak self] in self?.settingsWindow.showExtensions() }
        return BuiltInExtensions(translator: manager)
    }()
    var translationManager: TranslationManager { extensions.translator }

    lazy var settingsWindow = SettingsWindow(
        settingsManager: settingsManager,
        codexHookIntegrationManager: codexHookIntegrationManager,
        claudeHookIntegrationManager: claudeHookIntegrationManager,
        cursorHookIntegrationManager: cursorHookIntegrationManager,
        lockScreenIdentityManager: lockScreenIdentityManager,
        translationManager: translationManager
    )
}

private final class SparkleUserDriverDelegate: NSObject, SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool {
        true
    }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        true
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        guard handleShowingUpdate, !state.userInitiated else { return }

        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - Brightness Manager

@MainActor
final class BrightnessManager: ObservableObject {
    @Published private(set) var brightnessEventID = 0
    @Published private(set) var brightnessLevel: Double = 0

    private var manualInputObserver: NSObjectProtocol?
    private var refreshTask: Task<Void, Never>?
    private var lastPublishedLevel: Double?
    private var handledBrightnessInputGeneration = 0
    private var cachedDisplayIDs: [CGDirectDisplayID] = []
    private var displayListRefreshTime: TimeInterval = 0
    private static let displayServices = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
        RTLD_LAZY
    )
    private let displayServicesGetBrightness = BrightnessManager.displayServices
        .flatMap { dlsym($0, "DisplayServicesGetBrightness") }
        .map { unsafeBitCast($0, to: DisplayServicesGetBrightnessFunction.self) }
    private let displayServicesSetBrightness = BrightnessManager.displayServices
        .flatMap { dlsym($0, "DisplayServicesSetBrightness") }
        .map { unsafeBitCast($0, to: DisplayServicesSetBrightnessFunction.self) }

    func start() {
        guard manualInputObserver == nil else { return }

        ManualSystemControlMonitor.shared.start()

        let initialLevel = readBrightness() ?? 0
        if brightnessLevel != initialLevel {
            brightnessLevel = initialLevel
        }
        lastPublishedLevel = initialLevel

        manualInputObserver = NotificationCenter.default.addObserver(
            forName: .notchlyManualBrightnessInput,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleManualBrightnessRefresh()
            }
        }
    }

    func stop() {
        if let manualInputObserver {
            NotificationCenter.default.removeObserver(manualInputObserver)
            self.manualInputObserver = nil
        }
        refreshTask?.cancel()
        refreshTask = nil
    }

    func handleBrightnessKey(_ key: Int, step: Float) -> Bool {
        // Leave external, sleeping and unsupported displays to macOS.
        guard key == 2 || key == 3, step > 0, step <= 1,
              let displayServicesSetBrightness,
              let displayID = activeDisplayIDs().first(where: {
                  CGDisplayIsBuiltin($0) != 0 && CGDisplayIsActive($0) != 0 && CGDisplayIsAsleep($0) == 0
              }),
              let current = readDisplayServicesBrightness(for: displayID) else { return false }

        let next = min(max(Float(current) + (key == 2 ? step : -step), 0), 1)
        guard displayServicesSetBrightness(displayID, next) == 0 else { return false }

        // Intercepted presses do not reach the passive monitor. Show feedback even at the limits.
        refreshTask?.cancel()
        refreshTask = nil
        if brightnessLevel != Double(next) { brightnessLevel = Double(next) }
        lastPublishedLevel = brightnessLevel
        brightnessEventID += 1
        return true
    }

    private func scheduleManualBrightnessRefresh() {
        guard refreshTask == nil else { return }

        refreshTask = Task { @MainActor [weak self] in
            // The display service applies a media-key change just after the NSEvent.
            try? await Task.sleep(for: .milliseconds(35))
            guard !Task.isCancelled, let self else { return }
            if let nextLevel = self.readBrightness() {
                self.handleBrightnessLevel(nextLevel)
            }

            // One cheap follow-up catches slower external displays without polling forever.
            try? await Task.sleep(for: .milliseconds(110))
            guard !Task.isCancelled else { return }
            if let nextLevel = self.readBrightness() {
                self.handleBrightnessLevel(nextLevel)
            }
            self.refreshTask = nil
        }
    }

    private func handleBrightnessLevel(_ nextLevel: Double) {
        guard let lastPublishedLevel else {
            brightnessLevel = nextLevel
            self.lastPublishedLevel = nextLevel
            return
        }

        let delta = abs(nextLevel - lastPublishedLevel)
        guard delta >= 0.005 else { return }

        brightnessLevel = nextLevel
        self.lastPublishedLevel = nextLevel

        guard delta >= 0.01,
              let inputGeneration = ManualSystemControlMonitor.shared.recentBrightnessInput(
                after: handledBrightnessInputGeneration
              ) else { return }

        handledBrightnessInputGeneration = inputGeneration
        brightnessEventID += 1
    }

    private func readBrightness() -> Double? {
        for displayID in activeDisplayIDs() {
            if let brightness = readBrightness(for: displayID) {
                return brightness
            }
        }

        return nil
    }

    private func activeDisplayIDs() -> [CGDirectDisplayID] {
        let now = Date.timeIntervalSinceReferenceDate
        if !cachedDisplayIDs.isEmpty,
           now - displayListRefreshTime < 5 {
            return cachedDisplayIDs
        }

        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success,
              displayCount > 0 else {
            cachedDisplayIDs = [CGMainDisplayID()]
            displayListRefreshTime = now
            return cachedDisplayIDs
        }

        var displayIDs = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displayIDs, &displayCount) == .success else {
            cachedDisplayIDs = [CGMainDisplayID()]
            displayListRefreshTime = now
            return cachedDisplayIDs
        }

        let validDisplayIDs = displayIDs
            .prefix(Int(displayCount))
            .filter { $0 != 0 }

        cachedDisplayIDs = Array(validDisplayIDs)
        displayListRefreshTime = now
        return cachedDisplayIDs
    }

    private func readBrightness(for displayID: CGDirectDisplayID) -> Double? {
        if let brightness = readDisplayServicesBrightness(for: displayID) {
            return brightness
        }

        return readIOKitBrightness(for: displayID)
    }

    private func readDisplayServicesBrightness(for displayID: CGDirectDisplayID) -> Double? {
        guard let displayServicesGetBrightness else { return nil }

        var value: Float = 0
        let result = displayServicesGetBrightness(displayID, &value)
        guard result == 0, value.isFinite else { return nil }

        return clampedBrightness(value)
    }

    private func readIOKitBrightness(for displayID: CGDirectDisplayID) -> Double? {
        let service = CGDisplayIOServicePort(displayID)
        guard service != 0 else { return nil }

        var value: Float = 0
        let result = IODisplayGetFloatParameter(
            service,
            0,
            kIODisplayBrightnessKey as CFString,
            &value
        )

        guard result == kIOReturnSuccess, value.isFinite else { return nil }
        return clampedBrightness(value)
    }

    private func clampedBrightness(_ value: Float) -> Double {
        min(max(Double(value), 0), 1)
    }
}

// MARK: - Focus Manager

@MainActor
final class FocusManager: ObservableObject {
    @Published private(set) var focusEventID = 0
    @Published private(set) var focusEventIsActive = false

    // Generic "settings changed" notifications contain no new Focus state.
    // Replaying the last service value after those events can undo a newer toggle.
    private let distributedFocusNotifications = [
        "_NSDoNotDisturbEnabledNotification": true,
        "_NSDoNotDisturbDisabledNotification": false
    ]
    private var distributedObservers: [FocusDistributedNotificationRelay] = []

    private var dndStateService: AnyObject?
    private var dndStateListener: DNDStateUpdateListener?
    private var dndStateServiceClass: AnyClass?

    private var isRunning = false
    private var isFocusActive = false
    private var lastPublishedEvent: (isActive: Bool, timestamp: TimeInterval)?

    func start() {
        guard !isRunning else { return }

        isRunning = true

        installDNDStateServiceListener()
        installDistributedNotificationObservers()
    }

    func stop() {
        isRunning = false

        removeDNDStateServiceListener()

        let distributedCenter = DistributedNotificationCenter.default()
        distributedObservers.forEach { distributedCenter.removeObserver($0) }
        distributedObservers.removeAll()
    }

    // MARK: - Notification observers

    private func installDistributedNotificationObservers() {
        let center = DistributedNotificationCenter.default()

        distributedObservers = distributedFocusNotifications.map { name, active in
            let relay = FocusDistributedNotificationRelay { [weak self] in
                Task { @MainActor [weak self] in
                    self?.setFocusState(active, forcePublish: true)
                }
            }

            center.addObserver(
                relay,
                selector: #selector(FocusDistributedNotificationRelay.receive(_:)),
                name: NSNotification.Name(name),
                object: nil,
                suspensionBehavior: .deliverImmediately
            )

            return relay
        }
    }

    private func setFocusState(_ isActive: Bool, forcePublish: Bool = false) {
        guard isRunning, forcePublish || isFocusActive != isActive else { return }
        isFocusActive = isActive
        let now = ProcessInfo.processInfo.systemUptime
        if let lastPublishedEvent,
           lastPublishedEvent.isActive == isActive,
           now - lastPublishedEvent.timestamp < 0.35 {
            return
        }

        lastPublishedEvent = (isActive, now)
        focusEventIsActive = isActive
        focusEventID += 1
    }

    // MARK: - DND private API

    private var dndClientIdentifier: String {
        Bundle.main.bundleIdentifier ?? "xyz.notchly.Notchly"
    }

    private func installDNDStateServiceListener() {
        guard dndStateService == nil else { return }

        guard dlopen(
            "/System/Library/PrivateFrameworks/DoNotDisturb.framework/DoNotDisturb",
            RTLD_NOW
        ) != nil else { return }

        guard let serviceClass = NSClassFromString("DNDStateService") else { return }

        guard let service = makeDNDStateService(serviceClass: serviceClass) else { return }

        let listener = DNDStateUpdateListener(
            clientIdentifier: dndClientIdentifier
        ) { [weak self] isActive in
            Task { @MainActor [weak self] in
                self?.setFocusState(isActive)
            }
        }

        var error: NSError?
        let added = addDNDStateListener(
            listener,
            to: service,
            serviceClass: serviceClass,
            error: &error
        )

        guard added else { return }

        dndStateService = service
        dndStateListener = listener
        dndStateServiceClass = serviceClass
    }

    private func removeDNDStateServiceListener() {
        if let service = dndStateService,
           let listener = dndStateListener,
           let serviceClass = dndStateServiceClass {
            var error: NSError?

            _ = removeDNDStateListener(
                listener,
                from: service,
                serviceClass: serviceClass,
                error: &error
            )
        }

        dndStateService = nil
        dndStateListener = nil
        dndStateServiceClass = nil
    }

    private func makeDNDStateService(serviceClass: AnyClass) -> AnyObject? {
        let selector = NSSelectorFromString("_initWithClientIdentifier:")

        guard let instance = class_createInstance(serviceClass, 0) as AnyObject? else {
            return nil
        }

        guard let method = class_getInstanceMethod(serviceClass, selector) else {
            return nil
        }

        typealias InitFunction = @convention(c) (
            AnyObject,
            Selector,
            NSString
        ) -> AnyObject?

        let initialize = unsafeBitCast(method_getImplementation(method), to: InitFunction.self)

        return initialize(instance, selector, dndClientIdentifier as NSString)
    }

    private func addDNDStateListener(
        _ listener: DNDStateUpdateListener,
        to service: AnyObject,
        serviceClass: AnyClass,
        error: AutoreleasingUnsafeMutablePointer<NSError?>?
    ) -> Bool {
        let selector = NSSelectorFromString("addStateUpdateListener:error:")

        guard let method = class_getInstanceMethod(serviceClass, selector) else {
            return false
        }

        typealias AddFunction = @convention(c) (
            AnyObject,
            Selector,
            AnyObject,
            AutoreleasingUnsafeMutablePointer<NSError?>?
        ) -> Bool

        let add = unsafeBitCast(method_getImplementation(method), to: AddFunction.self)

        return add(service, selector, listener, error)
    }

    private func removeDNDStateListener(
        _ listener: DNDStateUpdateListener,
        from service: AnyObject,
        serviceClass: AnyClass,
        error: AutoreleasingUnsafeMutablePointer<NSError?>?
    ) -> Bool {
        let selector = NSSelectorFromString("removeStateUpdateListener:error:")

        guard let method = class_getInstanceMethod(serviceClass, selector) else {
            return false
        }

        typealias RemoveFunction = @convention(c) (
            AnyObject,
            Selector,
            AnyObject,
            AutoreleasingUnsafeMutablePointer<NSError?>?
        ) -> Bool

        let remove = unsafeBitCast(method_getImplementation(method), to: RemoveFunction.self)

        return remove(service, selector, listener, error)
    }

}

nonisolated private final class FocusDistributedNotificationRelay: NSObject {
    private let handler: @Sendable () -> Void

    init(handler: @escaping @Sendable () -> Void) {
        self.handler = handler
        super.init()
    }

    @objc func receive(_ notification: Notification) {
        handler()
    }
}

// MARK: - DND State Update Listener

// The system service can call this delegate on a background queue.
nonisolated private final class DNDStateUpdateListener: NSObject {
    private let identifier: String
    private let onUpdate: @Sendable (Bool) -> Void

    init(clientIdentifier: String, onUpdate: @escaping @Sendable (Bool) -> Void) {
        self.identifier = clientIdentifier
        self.onUpdate = onUpdate
        super.init()
    }

    @objc var clientIdentifier: String {
        identifier
    }

    @objc(remoteService:didReceiveDoNotDisturbStateUpdate:)
    func remoteService(
        _ service: AnyObject,
        didReceiveDoNotDisturbStateUpdate update: AnyObject
    ) {
        handleUpdate(update)
    }

    @objc(stateService:didReceiveDoNotDisturbStateUpdate:)
    func stateService(
        _ service: AnyObject,
        didReceiveDoNotDisturbStateUpdate update: AnyObject
    ) {
        handleUpdate(update)
    }

    @objc(remoteService:didReceiveStateUpdate:)
    func remoteService(
        _ service: AnyObject,
        didReceiveStateUpdate update: AnyObject
    ) {
        handleUpdate(update)
    }

    private func handleUpdate(_ update: AnyObject) {
        autoreleasepool {
            if let updateObject = update as? NSObject,
               let state = updateObject.safeObjectValue(forKey: "state"),
               let isActive = Self.isFocusActive(in: state) {
                onUpdate(isActive)
                return
            }

            if let isActive = Self.isFocusActive(in: update) {
                onUpdate(isActive)
            }
        }
    }

    static func isFocusActive(in state: AnyObject) -> Bool? {
        guard let object = state as? NSObject else {
            return nil
        }

        let boolKeys = [
            "isActive",
            "active",
            "enabled",
            "isEnabled"
        ]

        for key in boolKeys {
            if let boolValue = (object.safeObjectValue(forKey: key) as? NSNumber)?.boolValue {
                return boolValue
            }
        }

        let objectKeys = [
            "activeModeIdentifier",
            "activeMode",
            "modeIdentifier",
            "currentMode"
        ]

        for key in objectKeys {
            guard let value = object.safeObjectValue(forKey: key) else {
                continue
            }

            if let stringValue = value as? String {
                return !stringValue.isEmpty
            }

            return true
        }

        return nil
    }
}

// MARK: - Objective-C Runtime Access

private extension NSObject {
    nonisolated func safeObjectValue(forKey key: String) -> AnyObject? {
        ObjCRuntimeSafety.value(forKey: key, from: self) as AnyObject?
    }
}

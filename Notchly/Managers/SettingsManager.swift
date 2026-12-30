//
//  SettingsManager.swift
//  Notchly
//
//  Created by n0xbyte on 16.03.2026.
//

import Foundation
import Combine
import ServiceManagement

enum DisplayTarget: String, CaseIterable {
    case main
    case builtIn

    var title: String {
        switch self {
        case .main:
            return "Main display"
        case .builtIn:
            return "Built in display"
        }
    }

    var subtitle: String {
        switch self {
        case .main:
            return "Follow the active main screen."
        case .builtIn:
            return "Prefer the MacBook display."
        }
    }

    var symbolName: String {
        switch self {
        case .main:
            return "display"
        case .builtIn:
            return "laptopcomputer"
        }
    }
}

enum StatusDisplayStyle: String, CaseIterable, Identifiable {
    case line
    case percent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .line:
            return "Line"
        case .percent:
            return "Percent"
        }
    }
}

@MainActor
final class SettingsManager: ObservableObject {
    private enum Defaults {
        static let showBattery = true
        static let showMusic = true
        static let islandWidth = 318.0
        static let displayTarget = DisplayTarget.builtIn
        static let lowBatteryThreshold = 20
        static let musicPreviewDuration = 2.0
        static let enableSpotifyAppleScriptControl = false
        static let enableAppleMusicAppleScriptControl = false
        static let launchAtLogin = false
        static let enableLockSound = true
        static let hideNotchWhenFullscreen = false
        static let showFocusAnimations = true
        static let focusAnimationDuration = 2.0
        static let hideFocusLabel = false
        static let showBrightnessStatus = true
        static let showBrightnessLine = true
        static let brightnessLineWidth = 36.0
        static let showBrightnessPercent = false
        static let showSoundStatus = true
        static let showSoundLine = true
        static let soundLineWidth = 36.0
        static let showSoundPercent = false
        static let showNetworkStatus = true
        static let clipboardHistoryEnabled = false
        static let holdToShowClipboard = true
        static let islandMediaKeys = true
        static let showManualCodexApprovals = false
        static let showGrokBotNotifications = false
        static let enableCodexApprovalAlertSound = false
        static let enableCodexCompletedAlertSound = false
        static let codexCompletedAlertDuration = 2.2
    }

    @Published var showBattery: Bool {
        didSet { UserDefaults.standard.set(showBattery, forKey: "showBattery") }
    }

    @Published var showMusic: Bool {
        didSet { UserDefaults.standard.set(showMusic, forKey: "showMusic") }
    }

    @Published var islandWidth: Double {
        didSet { UserDefaults.standard.set(islandWidth, forKey: "islandWidth") }
    }

    @Published var displayTarget: DisplayTarget {
        didSet { UserDefaults.standard.set(displayTarget.rawValue, forKey: "displayTarget") }
    }

    @Published var pinnedDisplayID: String {
        didSet { UserDefaults.standard.set(pinnedDisplayID, forKey: "pinnedDisplayID") }
    }

    @Published var displayPosition: Double {
        didSet { UserDefaults.standard.set(displayPosition, forKey: "displayPosition") }
    }

    @Published var showTrackOnUnobstructedDisplays: Bool {
        didSet {
            UserDefaults.standard.set(showTrackOnUnobstructedDisplays, forKey: "showTrackOnUnobstructedDisplays")
        }
    }

    @Published var lowBatteryThreshold: Int {
        didSet { UserDefaults.standard.set(lowBatteryThreshold, forKey: "lowBatteryThreshold") }
    }
    
    @Published var musicPreviewDuration: Double {
        didSet { UserDefaults.standard.set(musicPreviewDuration, forKey: "musicPreviewDuration") }
    }

    @Published var enableSpotifyAppleScriptControl: Bool {
        didSet { UserDefaults.standard.set(enableSpotifyAppleScriptControl, forKey: "enableSpotifyAppleScriptControl") }
    }

    @Published var enableAppleMusicAppleScriptControl: Bool {
        didSet { UserDefaults.standard.set(enableAppleMusicAppleScriptControl, forKey: "enableAppleMusicAppleScriptControl") }
    }

    @Published private(set) var launchAtLogin: Bool

    @Published var enableLockSound: Bool {
        didSet { UserDefaults.standard.set(enableLockSound, forKey: "enableLockSound") }
    }

    @Published var hideNotchWhenFullscreen: Bool {
        didSet { UserDefaults.standard.set(hideNotchWhenFullscreen, forKey: "hideNotchWhenFullscreen") }
    }

    @Published var showFocusAnimations: Bool {
        didSet { UserDefaults.standard.set(showFocusAnimations, forKey: "showFocusAnimations") }
    }

    @Published var focusAnimationDuration: Double {
        didSet { UserDefaults.standard.set(focusAnimationDuration, forKey: "focusAnimationDuration") }
    }

    @Published var hideFocusLabel: Bool {
        didSet { UserDefaults.standard.set(hideFocusLabel, forKey: "hideFocusLabel") }
    }

    @Published var showBrightnessStatus: Bool {
        didSet { UserDefaults.standard.set(showBrightnessStatus, forKey: "showBrightnessStatus") }
    }

    @Published var showBrightnessLine: Bool {
        didSet { UserDefaults.standard.set(showBrightnessLine, forKey: "showBrightnessLine") }
    }

    @Published var brightnessLineWidth: Double {
        didSet { UserDefaults.standard.set(brightnessLineWidth, forKey: "brightnessLineWidth") }
    }

    @Published var showBrightnessPercent: Bool {
        didSet { UserDefaults.standard.set(showBrightnessPercent, forKey: "showBrightnessPercent") }
    }

    @Published var showSoundStatus: Bool {
        didSet { UserDefaults.standard.set(showSoundStatus, forKey: "showSoundStatus") }
    }

    @Published var showSoundLine: Bool {
        didSet { UserDefaults.standard.set(showSoundLine, forKey: "showSoundLine") }
    }

    @Published var soundLineWidth: Double {
        didSet { UserDefaults.standard.set(soundLineWidth, forKey: "soundLineWidth") }
    }

    @Published var showSoundPercent: Bool {
        didSet { UserDefaults.standard.set(showSoundPercent, forKey: "showSoundPercent") }
    }

    @Published var showNetworkStatus: Bool {
        didSet { UserDefaults.standard.set(showNetworkStatus, forKey: "showNetworkStatus") }
    }

    var brightnessDisplayStyle: StatusDisplayStyle {
        get { showBrightnessLine ? .line : .percent }
        set {
            switch newValue {
            case .line:
                showBrightnessLine = true
                showBrightnessPercent = false
            case .percent:
                showBrightnessLine = false
                showBrightnessPercent = true
            }
        }
    }

    var soundDisplayStyle: StatusDisplayStyle {
        get { showSoundLine ? .line : .percent }
        set {
            switch newValue {
            case .line:
                showSoundLine = true
                showSoundPercent = false
            case .percent:
                showSoundLine = false
                showSoundPercent = true
            }
        }
    }

    @Published var clipboardHistoryEnabled: Bool {
        didSet { UserDefaults.standard.set(clipboardHistoryEnabled, forKey: "clipboardHistoryEnabled") }
    }

    @Published var holdToShowClipboard: Bool {
        didSet { UserDefaults.standard.set(holdToShowClipboard, forKey: "holdToShowClipboard") }
    }

    @Published var islandMediaKeys: Bool {
        didSet { UserDefaults.standard.set(islandMediaKeys, forKey: "islandMediaKeys") }
    }

    // Runtime state only. The saved switch says what the user wants, not
    // whether this copy of Notchly has permission to install a filter.
    enum MediaKeyStatus: Equatable {
        case inactive, needsAccessibility, unavailable, active

        init(requested: Bool, trusted: Bool, filterEnabled: Bool) {
            if !requested { self = .inactive }
            else if !trusted { self = .needsAccessibility }
            else { self = filterEnabled ? .active : .unavailable }
        }
    }
    @Published var mediaKeyStatus: MediaKeyStatus = .inactive
    let retryKeyControls = PassthroughSubject<Void, Never>()

    @Published var codexIndicatorPosition: CodexIndicatorPosition? {
        didSet {
            let key = "codexIndicatorPosition"
            if let position = codexIndicatorPosition, let data = try? JSONEncoder().encode(position) {
                UserDefaults.standard.set(data, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    @Published var showManualCodexApprovals: Bool {
        didSet { UserDefaults.standard.set(showManualCodexApprovals, forKey: "showManualCodexApprovals") }
    }

    @Published var showGrokBotNotifications: Bool {
        didSet { UserDefaults.standard.set(showGrokBotNotifications, forKey: "showGrokBotNotifications") }
    }

    @Published var enableCodexApprovalAlertSound: Bool {
        didSet { UserDefaults.standard.set(enableCodexApprovalAlertSound, forKey: "enableCodexApprovalAlertSound") }
    }

    @Published var enableCodexCompletedAlertSound: Bool {
        didSet { UserDefaults.standard.set(enableCodexCompletedAlertSound, forKey: "enableCodexCompletedAlertSound") }
    }

    @Published var codexCompletedAlertDuration: Double {
        didSet { UserDefaults.standard.set(codexCompletedAlertDuration, forKey: "codexCompletedAlertDuration") }
    }

    init() {
        // Old preferences and manually edited defaults can fall outside slider
        // ranges. Non-finite values trap when converted to Int or Duration.
        func value(_ key: String, in range: ClosedRange<Double>, fallback: Double) -> Double {
            guard let saved = UserDefaults.standard.object(forKey: key) as? Double,
                  saved.isFinite else { return fallback }
            return min(max(saved, range.lowerBound), range.upperBound)
        }
        self.showBattery = UserDefaults.standard.object(forKey: "showBattery") as? Bool ?? Defaults.showBattery
        self.showMusic = UserDefaults.standard.object(forKey: "showMusic") as? Bool ?? Defaults.showMusic
        self.islandWidth = value("islandWidth", in: 280...360, fallback: Defaults.islandWidth)
        self.displayTarget = Self.loadDisplayTarget()
        self.pinnedDisplayID = UserDefaults.standard.string(forKey: "pinnedDisplayID") ?? ""
        self.displayPosition = value("displayPosition", in: -1...1, fallback: 0)
        self.showTrackOnUnobstructedDisplays = UserDefaults.standard.object(
            forKey: "showTrackOnUnobstructedDisplays"
        ) as? Bool ?? true
        let threshold = UserDefaults.standard.object(forKey: "lowBatteryThreshold") as? Int ?? Defaults.lowBatteryThreshold
        self.lowBatteryThreshold = min(max(threshold, 5), 50)
        self.musicPreviewDuration = value("musicPreviewDuration", in: 1...3, fallback: Defaults.musicPreviewDuration)
        self.enableSpotifyAppleScriptControl = UserDefaults.standard.object(forKey: "enableSpotifyAppleScriptControl") as? Bool ?? Defaults.enableSpotifyAppleScriptControl
        self.enableAppleMusicAppleScriptControl = UserDefaults.standard.object(forKey: "enableAppleMusicAppleScriptControl") as? Bool ?? Defaults.enableAppleMusicAppleScriptControl

        self.launchAtLogin = SMAppService.mainApp.status == .enabled
        self.enableLockSound = UserDefaults.standard.object(forKey: "enableLockSound") as? Bool ?? Defaults.enableLockSound
        self.hideNotchWhenFullscreen = UserDefaults.standard.object(forKey: "hideNotchWhenFullscreen") as? Bool ?? Defaults.hideNotchWhenFullscreen
        self.showFocusAnimations = UserDefaults.standard.object(forKey: "showFocusAnimations") as? Bool ?? Defaults.showFocusAnimations
        self.focusAnimationDuration = value("focusAnimationDuration", in: 0.8...4, fallback: Defaults.focusAnimationDuration)
        self.hideFocusLabel = UserDefaults.standard.object(forKey: "hideFocusLabel") as? Bool ?? Defaults.hideFocusLabel
        self.showBrightnessStatus = UserDefaults.standard.object(forKey: "showBrightnessStatus") as? Bool ?? Defaults.showBrightnessStatus
        self.showBrightnessLine = UserDefaults.standard.object(forKey: "showBrightnessLine") as? Bool ?? Defaults.showBrightnessLine
        self.brightnessLineWidth = value("brightnessLineWidth", in: 20...40, fallback: Defaults.brightnessLineWidth)
        self.showBrightnessPercent = UserDefaults.standard.object(forKey: "showBrightnessPercent") as? Bool ?? Defaults.showBrightnessPercent
        self.showSoundStatus = UserDefaults.standard.object(forKey: "showSoundStatus") as? Bool ?? Defaults.showSoundStatus
        self.showSoundLine = UserDefaults.standard.object(forKey: "showSoundLine") as? Bool ?? Defaults.showSoundLine
        self.soundLineWidth = value("soundLineWidth", in: 20...40, fallback: Defaults.soundLineWidth)
        self.showSoundPercent = UserDefaults.standard.object(forKey: "showSoundPercent") as? Bool ?? Defaults.showSoundPercent
        self.showNetworkStatus = UserDefaults.standard.object(forKey: "showNetworkStatus") as? Bool ?? Defaults.showNetworkStatus
        self.clipboardHistoryEnabled = UserDefaults.standard.object(forKey: "clipboardHistoryEnabled") as? Bool
            ?? Defaults.clipboardHistoryEnabled
        self.holdToShowClipboard = UserDefaults.standard.object(forKey: "holdToShowClipboard") as? Bool
            ?? Defaults.holdToShowClipboard
        self.islandMediaKeys = UserDefaults.standard.object(forKey: "islandMediaKeys") as? Bool
            ?? Defaults.islandMediaKeys
        self.codexIndicatorPosition = UserDefaults.standard.data(forKey: "codexIndicatorPosition")
            .flatMap { try? JSONDecoder().decode(CodexIndicatorPosition.self, from: $0) }
        self.showManualCodexApprovals = UserDefaults.standard.object(forKey: "showManualCodexApprovals") as? Bool
            ?? Defaults.showManualCodexApprovals
        self.showGrokBotNotifications = UserDefaults.standard.object(forKey: "showGrokBotNotifications") as? Bool
            ?? Defaults.showGrokBotNotifications
        let legacyCodexAlertSound = UserDefaults.standard.object(forKey: "enableCodexAlertSound") as? Bool
        self.enableCodexApprovalAlertSound = UserDefaults.standard.object(forKey: "enableCodexApprovalAlertSound") as? Bool ?? legacyCodexAlertSound ?? Defaults.enableCodexApprovalAlertSound
        self.enableCodexCompletedAlertSound = UserDefaults.standard.object(forKey: "enableCodexCompletedAlertSound") as? Bool ?? legacyCodexAlertSound ?? Defaults.enableCodexCompletedAlertSound
        self.codexCompletedAlertDuration = value("codexCompletedAlertDuration", in: 1.5...6, fallback: Defaults.codexCompletedAlertDuration)

        normalizeStatusDisplayModes()
    }

    func refreshLaunchAtLoginStatus() {
        let enabled = SMAppService.mainApp.status == .enabled
        if enabled != launchAtLogin { launchAtLogin = enabled }
    }

    func resetGeneralSettings() {
        islandWidth = Defaults.islandWidth
        displayTarget = Defaults.displayTarget
        pinnedDisplayID = ""
        displayPosition = 0
        showTrackOnUnobstructedDisplays = true
        setLaunchAtLogin(Defaults.launchAtLogin)
        enableLockSound = Defaults.enableLockSound
        hideNotchWhenFullscreen = Defaults.hideNotchWhenFullscreen
        showNetworkStatus = Defaults.showNetworkStatus
        clipboardHistoryEnabled = Defaults.clipboardHistoryEnabled
        holdToShowClipboard = Defaults.holdToShowClipboard
        islandMediaKeys = Defaults.islandMediaKeys
    }

    func resetFocusSettings() {
        showFocusAnimations = Defaults.showFocusAnimations
        focusAnimationDuration = Defaults.focusAnimationDuration
        hideFocusLabel = Defaults.hideFocusLabel
    }

    func resetBatterySettings() {
        showBattery = Defaults.showBattery
        lowBatteryThreshold = Defaults.lowBatteryThreshold
    }

    func resetBrightnessSettings() {
        showBrightnessStatus = Defaults.showBrightnessStatus
        showBrightnessLine = Defaults.showBrightnessLine
        brightnessLineWidth = Defaults.brightnessLineWidth
        showBrightnessPercent = Defaults.showBrightnessPercent
    }

    func resetSoundSettings() {
        showSoundStatus = Defaults.showSoundStatus
        showSoundLine = Defaults.showSoundLine
        soundLineWidth = Defaults.soundLineWidth
        showSoundPercent = Defaults.showSoundPercent
    }

    func resetMusicSettings() {
        showMusic = Defaults.showMusic
        musicPreviewDuration = Defaults.musicPreviewDuration
        enableSpotifyAppleScriptControl = Defaults.enableSpotifyAppleScriptControl
        enableAppleMusicAppleScriptControl = Defaults.enableAppleMusicAppleScriptControl
    }

    func resetCodexSettings() {
        codexIndicatorPosition = nil
        showManualCodexApprovals = Defaults.showManualCodexApprovals
        showGrokBotNotifications = Defaults.showGrokBotNotifications
        enableCodexApprovalAlertSound = Defaults.enableCodexApprovalAlertSound
        enableCodexCompletedAlertSound = Defaults.enableCodexCompletedAlertSound
        codexCompletedAlertDuration = Defaults.codexCompletedAlertDuration
    }

    private func normalizeStatusDisplayModes() {
        if showBrightnessLine == showBrightnessPercent {
            showBrightnessLine = Defaults.showBrightnessLine
            showBrightnessPercent = Defaults.showBrightnessPercent
        }

        if showSoundLine == showSoundPercent {
            showSoundLine = Defaults.showSoundLine
            showSoundPercent = Defaults.showSoundPercent
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard enabled != launchAtLogin else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("[Settings] Could not update login item: %@", error.localizedDescription)
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
        UserDefaults.standard.set(launchAtLogin, forKey: "launchAtLogin")
    }

    private static func loadDisplayTarget() -> DisplayTarget {
        if let rawValue = UserDefaults.standard.string(forKey: "displayTarget"),
           let displayTarget = DisplayTarget(rawValue: rawValue) {
            return displayTarget
        }

        if let legacyPrimaryOnly = UserDefaults.standard.object(forKey: "showOnPrimaryDisplayOnly") as? Bool {
            return legacyPrimaryOnly ? .builtIn : .main
        }

        return Defaults.displayTarget
    }
}

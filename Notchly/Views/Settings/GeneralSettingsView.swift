//
//  GeneralSettingsView.swift
//  Notchly
//
//  Created by n0xbyte on 01.04.2026.
//

import SwiftUI
import Combine
import ApplicationServices

struct GeneralSettingsView: View {
    @ObservedObject var settingsManager: SettingsManager
    @ObservedObject var lockScreenIdentityManager: LockScreenIdentityManager
    @State private var hasAccessibility = AXIsProcessTrusted()
    @State private var retryFailed = false

    private var mediaKeyDescription: String {
        guard settingsManager.islandMediaKeys else {
            return "Use the island for supported volume, mute and brightness keys."
        }
        switch settingsManager.mediaKeyStatus {
        case .inactive:
            return "Enable Sound or Brightness for the keys you want to control."
        case .needsAccessibility:
            return "macOS is showing its sliders. Allow Accessibility for this copy of Notchly to use the island."
        case .unavailable:
            return retryFailed
                ? "The filter still couldn’t start. Check Accessibility and relaunch Notchly."
                : "The keyboard filter couldn’t start. macOS is handling the keys."
        case .active:
            return "Keyboard filter active. macOS handles unsupported controls and keys while the island is hidden."
        }
    }

    var body: some View {
        Form {
            Section("Display") {
                DisplayTargetPicker(settings: settingsManager)
                SettingsSliderRow(
                    title: "Island Width",
                    subtitle: "Set the base width of the island.",
                    value: $settingsManager.islandWidth,
                    range: 280...360,
                    step: 2,
                    displayValue: "\(Int(settingsManager.islandWidth)) px"
                )
                SettingsToggleRow(
                    title: "Hide in Full Screen",
                    subtitle: "Hide the island when the active app is in full screen.",
                    isOn: $settingsManager.hideNotchWhenFullscreen
                )
            }

            Section("Displays Without a Notch") {
                Toggle(
                    "Show track title and artist while closed",
                    isOn: $settingsManager.showTrackOnUnobstructedDisplays
                )
                LabeledContent("Position") {
                    Slider(value: horizontalPosition, in: -1...1) {
                        Text("Horizontal position")
                    } minimumValueLabel: {
                        Image(systemName: "align.horizontal.left")
                    } maximumValueLabel: {
                        Image(systemName: "align.horizontal.right")
                    }
                    .labelsHidden()
                    .frame(minWidth: 140, maxWidth: 260)
                    Button("Center") { settingsManager.displayPosition = 0 }
                        .disabled(abs(settingsManager.displayPosition) < 0.001)
                }
            }

            Section("System") {
                SettingsToggleRow(
                    title: "Launch at Login",
                    subtitle: "Open Notchly automatically when you sign in.",
                    isOn: Binding(
                        get: { settingsManager.launchAtLogin },
                        set: settingsManager.setLaunchAtLogin
                    )
                )
                SettingsToggleRow(
                    title: "Network Status",
                    subtitle: "Show Wi-Fi, Personal Hotspot, and internet availability changes.",
                    isOn: $settingsManager.showNetworkStatus
                )
            }

            Section("Lock Screen") {
                LockScreenProfileSettingsRow(manager: lockScreenIdentityManager)
                SoundPreviewRow(
                    title: "Unlock Sound",
                    subtitle: "Play a subtle sound when your Mac unlocks.",
                    isEnabled: $settingsManager.enableLockSound
                ) {
                    UnlockSoundPlayer.shared.play(bypassThrottle: true)
                }
            }

            keyboardSection
        }
        .formStyle(.grouped)
        .onAppear {
            hasAccessibility = AXIsProcessTrusted()
            settingsManager.retryKeyControls.send()
            lockScreenIdentityManager.refreshAuthorizationState()
        }
        .onChange(of: settingsManager.mediaKeyStatus) { _, _ in
            retryFailed = false
            hasAccessibility = AXIsProcessTrusted()
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification
        )) { _ in
            hasAccessibility = AXIsProcessTrusted()
            settingsManager.refreshLaunchAtLoginStatus()
            lockScreenIdentityManager.refreshAuthorizationState()
        }
    }

    // Keep fine positioning without drawing a hundred tick marks in the form.
    private var horizontalPosition: Binding<Double> {
        Binding(
            get: { settingsManager.displayPosition },
            set: { settingsManager.displayPosition = ($0 / 0.02).rounded() * 0.02 }
        )
    }

    private var keyboardSection: some View {
        Section("Keyboard & Clipboard") {
            SettingsToggleRow(
                title: "Clipboard History",
                subtitle: "Keep up to 10 copies while unlocked. Press ⌃⌥V, then click or press Return to paste.",
                isOn: $settingsManager.clipboardHistoryEnabled
            )
            if settingsManager.clipboardHistoryEnabled {
                SettingsToggleRow(
                    title: "Hold ⌘V for History",
                    subtitle: "Hold for 0.35 seconds to choose an item. A quick tap pastes on release.",
                    isOn: $settingsManager.holdToShowClipboard
                )
            }

            SettingsToggleRow(
                title: "Island-Only Volume and Brightness",
                subtitle: mediaKeyDescription,
                isOn: $settingsManager.islandMediaKeys
            )
            if settingsManager.islandMediaKeys && settingsManager.mediaKeyStatus == .unavailable {
                Button("Retry") {
                    settingsManager.retryKeyControls.send()
                    retryFailed = settingsManager.mediaKeyStatus == .unavailable
                }
            }
            if !hasAccessibility && (settingsManager.clipboardHistoryEnabled || settingsManager.islandMediaKeys) {
                VStack(alignment: .leading, spacing: 8) {
                    if settingsManager.clipboardHistoryEnabled {
                        Text("Accessibility also enables direct paste and holding ⌘V.")
                    }
                    Text("If you have multiple copies, add the running app in Privacy & Security → Accessibility.")
                    HStack {
                        Button("Show Running App in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                        }
                        Spacer()
                        Button("Allow Access") {
                            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                            hasAccessibility = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
                            settingsManager.retryKeyControls.send()
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct LockScreenProfileSettingsRow: View {
    @ObservedObject var manager: LockScreenIdentityManager

    var body: some View {
        LabeledContent {
            if manager.authorizationState == .enabled {
                Label("Enabled", systemImage: "checkmark.circle")
            } else {
                Button(actionTitle) {
                    manager.requestAuthorizationFromSettings()
                }
                .disabled(manager.authorizationState == .unavailable)
            }
        } label: {
            Text("Hide Lock Screen Profile")
            Text(description)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var description: String {
        switch manager.authorizationState {
        case .enabled:
            return "Your photo and name are hidden while expanded artwork is visible."
        case .needsApproval:
            return "Allow Notchly in Login Items to hide your profile during expanded artwork."
        case .disabled:
            return "Enable the background helper used only while expanded artwork is visible."
        case .unavailable:
            return "Move Notchly to Applications before enabling the Lock Screen helper."
        }
    }

    private var actionTitle: String {
        manager.authorizationState == .needsApproval
            ? "Open Settings"
            : "Enable"
    }
}

private struct DisplayTargetPicker: View {
    @ObservedObject var settings: SettingsManager
    @State private var displays = NSScreen.screens

    private var choices: [(id: String, name: String)] {
        displays.enumerated().compactMap { index, screen in
            guard let id = DisplayPlacement.identifier(for: screen) else { return nil }
            return (id, "\(index + 1) · \(screen.localizedName)")
        }
    }

    var body: some View {
        Picker("Preferred Display", selection: $settings.pinnedDisplayID) {
            Text("Automatic").tag("")
            if !settings.pinnedDisplayID.isEmpty && !choices.contains(where: { $0.id == settings.pinnedDisplayID }) {
                Text("Disconnected").tag(settings.pinnedDisplayID)
            }
            ForEach(choices, id: \.id) { choice in
                Text(choice.name).tag(choice.id)
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didChangeScreenParametersNotification
        )) { _ in
            displays = NSScreen.screens
        }

        Picker(selection: $settings.displayTarget) {
            ForEach(DisplayTarget.allCases, id: \.self) { target in
                Label(target.title, systemImage: target.symbolName).tag(target)
            }
        } label: {
            Text(settings.pinnedDisplayID.isEmpty ? "Automatic Selection" : "Fallback Display")
            Text(settings.pinnedDisplayID.isEmpty
                 ? settings.displayTarget.subtitle
                 : "Used when your preferred display is disconnected.")
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

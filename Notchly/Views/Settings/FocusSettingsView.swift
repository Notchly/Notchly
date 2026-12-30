//
//  FocusSettingsView.swift
//  Notchly
//
//  Created by n0xbyte on 23.05.2026.
//

import SwiftUI

struct FocusSettingsView: View {
    @ObservedObject var settingsManager: SettingsManager

    var body: some View {
        Form {
            SettingsToggleRow(
                title: "Focus",
                subtitle: "Show an animation in the island when Focus turns on or off.",
                isOn: $settingsManager.showFocusAnimations
            )

            SettingsSliderRow(
                title: "Animation Duration",
                subtitle: "How long the Focus status stays visible.",
                value: $settingsManager.focusAnimationDuration,
                range: 0.8...4,
                step: 0.2,
                displayValue: String(format: "%.1f s", settingsManager.focusAnimationDuration)
            )
            .disabled(!settingsManager.showFocusAnimations)

            SettingsToggleRow(
                title: "Hide Label",
                subtitle: "Hide the On/Off label on the right side of the island.",
                isOn: $settingsManager.hideFocusLabel
            )
            .disabled(!settingsManager.showFocusAnimations)
        }
        .formStyle(.grouped)
    }
}

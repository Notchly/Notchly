//
//  BrightnessSettingsView.swift
//  Notchly
//
//  Created by n0xbyte on 23.05.2026.
//

import SwiftUI

struct BrightnessSettingsView: View {
    @ObservedObject var settingsManager: SettingsManager

    var body: some View {
        Form {
            SettingsToggleRow(
                title: "Brightness",
                subtitle: "Show the brightness level in the island when you adjust your display.",
                isOn: $settingsManager.showBrightnessStatus
            )

            SettingsDisplayStylePicker(selection: $settingsManager.brightnessDisplayStyle)
                .disabled(!settingsManager.showBrightnessStatus)

            SettingsSliderRow(
                title: "Line Width",
                subtitle: "Adjust the width of the brightness indicator.",
                value: $settingsManager.brightnessLineWidth,
                range: 20...40,
                step: 2,
                displayValue: "\(Int(settingsManager.brightnessLineWidth)) px"
            )
            .disabled(!settingsManager.showBrightnessStatus || settingsManager.brightnessDisplayStyle != .line)
        }
        .formStyle(.grouped)
    }
}

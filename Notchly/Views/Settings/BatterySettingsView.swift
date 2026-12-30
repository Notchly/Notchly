//
//  BatterySettingsView.swift
//  Notchly
//
//  Created by n0xbyte on 01.04.2026.
//

import SwiftUI

struct BatterySettingsView: View {
    @ObservedObject var settingsManager: SettingsManager

    var body: some View {
        Form {
            SettingsToggleRow(
                title: "Show Battery Island",
                subtitle: "Display battery and charging updates around the notch.",
                isOn: $settingsManager.showBattery
            )

            SettingsSliderRow(
                title: "Low Battery Threshold",
                subtitle: "Choose when the low battery indicator appears.",
                value: Binding(
                    get: { Double(settingsManager.lowBatteryThreshold) },
                    set: { settingsManager.lowBatteryThreshold = Int($0) }
                ),
                range: 5...50,
                step: 5,
                displayValue: "\(settingsManager.lowBatteryThreshold)%"
            )
            .disabled(!settingsManager.showBattery)
        }
        .formStyle(.grouped)
    }
}

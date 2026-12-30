//
//  SoundSettingsView.swift
//  Notchly
//
//  Created by n0xbyte on 26.05.2026.
//

import SwiftUI

struct SoundSettingsView: View {
    @ObservedObject var settingsManager: SettingsManager

    var body: some View {
        Form {
            SettingsToggleRow(
                title: "Sound",
                subtitle: "Show the volume level in the island when you adjust the sound.",
                isOn: $settingsManager.showSoundStatus
            )

            SettingsDisplayStylePicker(selection: $settingsManager.soundDisplayStyle)
                .disabled(!settingsManager.showSoundStatus)

            SettingsSliderRow(
                title: "Line Width",
                subtitle: "Adjust the width of the volume indicator.",
                value: $settingsManager.soundLineWidth,
                range: 20...40,
                step: 2,
                displayValue: "\(Int(settingsManager.soundLineWidth)) px"
            )
            .disabled(!settingsManager.showSoundStatus || settingsManager.soundDisplayStyle != .line)
        }
        .formStyle(.grouped)
    }
}

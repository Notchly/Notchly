//
//  MusicSettingsView.swift
//  Notchly
//
//  Created by n0xbyte on 01.04.2026.
//

import SwiftUI

struct MusicSettingsView: View {
    @ObservedObject var settingsManager: SettingsManager

    var body: some View {
        Form {
            Section {
                SettingsToggleRow(
                    title: "Show Music",
                    subtitle: "Show the currently playing track around the notch and allow music previews.",
                    isOn: $settingsManager.showMusic
                )

                SettingsSliderRow(
                    title: "Preview Duration",
                    subtitle: "How long the preview stays visible after a track change.",
                    value: $settingsManager.musicPreviewDuration,
                    range: 1...3,
                    step: 0.5,
                    displayValue: String(format: "%.1f s", settingsManager.musicPreviewDuration)
                )
                .disabled(!settingsManager.showMusic)
            }

            Section {
                SettingsToggleRow(
                    title: "Spotify Playback Control",
                    subtitle: "Control playback and shuffle in Spotify and read the current track’s cover URL.",
                    isOn: $settingsManager.enableSpotifyAppleScriptControl
                )
                SettingsToggleRow(
                    title: "Apple Music Playback Control",
                    subtitle: "Control playback and shuffle directly in Apple Music.",
                    isOn: $settingsManager.enableAppleMusicAppleScriptControl
                )
            } header: {
                Text("Playback")
            } footer: {
                Text("""
                    Notchly can fetch Spotify covers using the track ID. Direct access to Spotify or Apple Music \
                    may require Automation permission.
                    """)
            }
            .disabled(!settingsManager.showMusic)

            SpotifyLibrarySettings()
        }
        .formStyle(.grouped)
    }
}

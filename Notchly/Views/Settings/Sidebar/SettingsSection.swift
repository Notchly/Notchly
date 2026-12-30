//
//  SettingsSection.swift
//  Notchly
//
//  Created by n0xbyte on 29.04.2026.
//

import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case general = "General"
    case focus = "Focus"
    case brightness = "Brightness"
    case sound = "Sound"
    case battery = "Battery"
    case music = "Now Playing"
    case codex = "AI Agents"
    case extensions = "Extensions"
    case about = "About"

    var id: Self { self }

    fileprivate var iconName: String {
        switch self {
        case .general: "gear"
        case .focus: "moon.fill"
        case .brightness: "sun.max.fill"
        case .sound: "speaker.wave.3.fill"
        case .battery: "battery.100percent"
        case .music: "music.note"
        case .codex: "sparkles"
        case .extensions: "puzzlepiece.extension.fill"
        case .about: "info.circle"
        }
    }

    fileprivate var iconColor: Color {
        switch self {
        case .general: .gray
        case .focus: .indigo
        case .brightness, .about: .blue
        case .sound: .pink
        case .battery: .green
        case .music: .red
        case .codex: .mint
        case .extensions: .purple
        }
    }

    var searchTerms: String {
        switch self {
        case .general:
            """
            Displays, island width, position, track title and artist, launch at login, startup, system behavior,
            lock screen profile, unlock sound, full screen, network status, clipboard history, paste,
            island-only volume and brightness, keyboard, media keys, Accessibility.
            """
        case .focus:
            "Focus status animations, duration, hide label."
        case .brightness:
            "Brightness status and indicator layout, display style, line width, percent."
        case .sound:
            "Volume, mute, sound status and indicator layout, display style, line width, percent."
        case .battery:
            "Battery indicators, charging feedback, low battery threshold."
        case .music:
            "Spotify Likes, Apple Music, playback controls, music previews, preview duration, Automation."
        case .codex:
            "Codex, Claude Code, Cursor, agent hooks, Grok Bot notifications, manual approvals, sounds, alert timing."
        case .extensions:
            """
            AI Translator, translate selected text, auto-translate selection, auto translate, automatic translation,
            translate clipboard, translate with double ⌘C, double copy, command C twice, excluded apps,
            Accessibility, offline translation, translate into, target language, automatic, language pair,
            fallback language, translation languages, \(TranslationLanguage.allCases.map(\.name).joined(separator: ", ")),
            Services, Hy-MT3, download model.
            """
        case .about:
            "Version, links, website, contact, feedback and app information."
        }
    }
}

struct SettingsSectionIcon: View {
    let section: SettingsSection
    @Environment(\.colorScheme) private var colorScheme

    private var symbolSize: CGFloat {
        switch section {
        case .general: 16
        case .sound, .battery: 15
        case .focus: 12
        default: 14
        }
    }

    var body: some View {
        let dark = colorScheme == .dark
        let tile = RoundedRectangle(cornerRadius: 5.5, style: .continuous)
        let colors = dark ? [Color(white: 0.13), Color(white: 0.055)] : [.white, Color(white: 0.94)]
        Image(systemName: section.iconName)
            .resizable()
            .scaledToFit()
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(section.iconColor)
            .frame(width: symbolSize, height: symbolSize)
            .frame(width: 20, height: 20)
            .background {
                tile.fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                    .overlay {
                        tile.strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(dark ? 0.14 : 0.9), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.5
                        )
                    }
                    .shadow(color: .black.opacity(dark ? 0.32 : 0.16), radius: 1, y: 1)
            }
            .accessibilityHidden(true)
    }
}

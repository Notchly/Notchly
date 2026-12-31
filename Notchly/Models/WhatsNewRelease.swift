//
//  WhatsNewRelease.swift
//  Notchly
//
//  Created by n0xbyte on 19.07.2026.
//

import Foundation

struct WhatsNewRelease {
    struct Section {
        let title: String
        let features: [Feature]
    }

    struct Feature {
        let symbolName: String
        let title: String
        let description: String
    }

    let version: String
    let sections: [Section]

    static let current = WhatsNewRelease(
        version: "2.0.0",
        sections: [
            Section(title: "Everyday tools", features: [
                Feature(
                    symbolName: "character.bubble",
                    title: "Offline translation in 17 languages",
                    description: """
                    On Apple silicon, install AI Translator in Settings → Extensions. Choose a target language or a \
                    two-way language pair. Turn on auto-translation for selections or the double ⌘C shortcut. Expand \
                    the result or replace just the selected text in supported apps.
                    """
                ),
                Feature(
                    symbolName: "tray",
                    title: "File shelf",
                    description: """
                    Drop files or folders onto the notch, or press ⌃V in the shelf to add copied files. Preview with \
                    Quick Look, sort by name or date added, then drag files into another app.
                    """
                ),
                Feature(
                    symbolName: "clipboard",
                    title: "Clipboard history",
                    description: """
                    Turn on history to keep your last 10 copies in memory. Press ⌃⌥V to see them beside the active \
                    text field. With Accessibility access, you can also hold ⌘V and press Return to paste an item.
                    """
                ),
                Feature(
                    symbolName: "timer",
                    title: "Timer and Pomodoro",
                    description: """
                    Start a countdown or alternate focus sessions with short and long breaks. Your timer survives a \
                    restart.
                    """
                ),
                Feature(
                    symbolName: "calendar",
                    title: "Upcoming meetings",
                    description: """
                    Connect your calendar to see today’s and tomorrow’s events. Join Zoom, Meet, Teams and Webex \
                    calls right from the notch.
                    """
                )
            ]),
            Section(title: "Music and displays", features: [
                Feature(
                    symbolName: "music.note",
                    title: "Now Playing and Spotify Likes",
                    description: """
                    Skip tracks with smoother artwork changes. Notchly looks for the album cover during Spotify \
                    videos. Set up Spotify Likes in Settings → Now Playing to save songs with the heart button.
                    """
                ),
                Feature(
                    symbolName: "lock.rectangle",
                    title: "Lock Screen artwork",
                    description: """
                    Click the cover to expand it behind the clock. Click again or unlock your Mac to restore your \
                    wallpaper.
                    """
                ),
                Feature(
                    symbolName: "speaker.wave.2",
                    title: "Volume and brightness in the island",
                    description: """
                    Enable Island-Only Volume and Brightness in General settings to replace the macOS sliders for \
                    supported keys. Hold ⌥⇧ for finer adjustments.
                    """
                ),
                Feature(
                    symbolName: "display.2",
                    title: "Choose your display",
                    description: """
                    Pick a preferred display and a fallback. On screens without a notch, reposition the island and \
                    show the song and artist while it’s closed.
                    """
                ),
                Feature(
                    symbolName: "switch.2",
                    title: "Searchable Settings and smoother navigation",
                    description: """
                    Search for a setting by name. Switch tools from the new toolbar, move between tabs and collapse \
                    the island with smoother transitions.
                    """
                )
            ]),
            Section(title: "AI agents", features: [
                Feature(
                    symbolName: "terminal",
                    title: "Agent dashboard",
                    description: """
                    Track active and recent Codex, Claude Code and Cursor tasks, see time spent and jump back to \
                    work. Reinstall existing Claude Code and Cursor hooks in Settings → AI Agents for live tracking.
                    """
                ),
                Feature(
                    symbolName: "clock",
                    title: "A detachable Codex timer",
                    description: """
                    Hover over the Codex icon to see elapsed time. Drag it out to float on any display or back to \
                    dock it. Approval alerts stay silent unless you enable Manual Codex Approvals.
                    """
                ),
                Feature(
                    symbolName: "bell.badge",
                    title: "Grok Bot notifications",
                    description: """
                    Turn on Grok Bot alerts to see when a banner arrives without revealing the message. Click the \
                    alert to open Grok Bot.
                    """
                )
            ])
        ]
    )
}

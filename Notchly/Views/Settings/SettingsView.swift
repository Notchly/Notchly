//
//  SettingsView.swift
//  Notchly
//
//  Created by n0xbyte on 16.03.2026.
//

import SwiftUI

@MainActor @Observable
final class SettingsNavigation {
    var section: SettingsSection = .general
    var searchText = ""
}

struct SettingsView: View {
    @ObservedObject var settingsManager: SettingsManager
    @ObservedObject var codexHookIntegrationManager: CodexHookIntegrationManager
    @ObservedObject var claudeHookIntegrationManager: ClaudeHookIntegrationManager
    @ObservedObject var cursorHookIntegrationManager: CursorHookIntegrationManager
    @ObservedObject var lockScreenIdentityManager: LockScreenIdentityManager
    let translationManager: TranslationManager
    @Bindable var navigation: SettingsNavigation
    var onTitleChange: (String) -> Void = { _ in }

    var body: some View {
        NavigationSplitView {
            List(selection: selection) {
                if visibleSections.contains(.general) {
                    sidebarRow(.general)
                }
                sidebarGroup("Notifications", sections: [.focus, .brightness, .sound, .battery])
                sidebarGroup("Live Activities", sections: [.music, .codex])
                sidebarGroup("Notchly", sections: [.extensions, .about])
            }
            .listStyle(.sidebar)
            .searchable(text: $navigation.searchText, placement: .sidebar, prompt: "Search")
            .navigationSplitViewColumnWidth(min: 170, ideal: 210, max: 260)
        } detail: {
            if visibleSections.isEmpty {
                ContentUnavailableView.search(text: navigation.searchText)
                    .navigationTitle("Settings")
            } else {
                selectedContent
                    .navigationTitle(navigation.section.rawValue)
                    .toolbar {
                        ToolbarItemGroup(placement: .navigation) {
                            Button("Previous Section", systemImage: "chevron.left") {
                                moveSelection(by: -1)
                            }
                            .help("Previous Section")
                            .keyboardShortcut("[")
                            .disabled(visibleSections.count < 2)

                            Button("Next Section", systemImage: "chevron.right") {
                                moveSelection(by: 1)
                            }
                            .help("Next Section")
                            .keyboardShortcut("]")
                            .disabled(visibleSections.count < 2)
                        }
                        if navigation.section != .about && navigation.section != .extensions {
                            ToolbarItem(placement: .primaryAction) {
                                Button("Reset", action: resetSelectedSection)
                                    .help("Restore default \(navigation.section.rawValue) settings")
                            }
                        }
                    }
            }
        }
        .frame(minWidth: 680, minHeight: 460)
        // AppKit-hosted windows don't mirror SwiftUI's navigation title.
        .onChange(of: visibleSections.isEmpty ? "Settings" : navigation.section.rawValue, initial: true) { _, title in
            onTitleChange(title)
        }
        .onChange(of: searchQuery) { _, query in
            let matches = visibleSections
            guard !query.isEmpty, let first = matches.first else { return }
            if let titleMatch = matches.first(where: { $0.rawValue.localizedStandardContains(query) }) {
                navigation.section = titleMatch
            } else if !matches.contains(navigation.section) {
                navigation.section = first
            }
        }
    }

    private var searchQuery: String {
        navigation.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var visibleSections: [SettingsSection] {
        let query = searchQuery
        return SettingsSection.allCases.filter { section in
            query.isEmpty || section.rawValue.localizedStandardContains(query)
                || section.searchTerms.localizedStandardContains(query)
        }
    }

    private var selection: Binding<SettingsSection?> {
        Binding(
            get: { navigation.section },
            set: { if let section = $0 { navigation.section = section } }
        )
    }

    @ViewBuilder
    private func sidebarGroup(_ title: String, sections: [SettingsSection]) -> some View {
        let matches = sections.filter(visibleSections.contains)
        if !matches.isEmpty {
            Section(title) {
                ForEach(matches) { section in
                    sidebarRow(section)
                }
            }
        }
    }

    private func sidebarRow(_ section: SettingsSection) -> some View {
        Label {
            Text(section.rawValue)
        } icon: {
            SettingsSectionIcon(section: section)
        }
        .tag(section)
    }

    @ViewBuilder
    private var selectedContent: some View {
        switch navigation.section {
        case .general:
            GeneralSettingsView(
                settingsManager: settingsManager,
                lockScreenIdentityManager: lockScreenIdentityManager
            )
        case .focus:
            FocusSettingsView(settingsManager: settingsManager)
        case .brightness:
            BrightnessSettingsView(settingsManager: settingsManager)
        case .sound:
            SoundSettingsView(settingsManager: settingsManager)
        case .battery:
            BatterySettingsView(settingsManager: settingsManager)
        case .music:
            MusicSettingsView(settingsManager: settingsManager)
        case .codex:
            CodexSettingsView(
                settingsManager: settingsManager,
                codexHookIntegrationManager: codexHookIntegrationManager,
                claudeHookIntegrationManager: claudeHookIntegrationManager,
                cursorHookIntegrationManager: cursorHookIntegrationManager
            )
        case .extensions:
            ExtensionsSettingsView(manager: translationManager)
        case .about:
            AboutSettingsView()
        }
    }

    private func moveSelection(by offset: Int) {
        let sections = visibleSections
        guard let index = sections.firstIndex(of: navigation.section) else {
            if let first = sections.first { navigation.section = first }
            return
        }
        navigation.section = sections[(index + offset + sections.count) % sections.count]
    }

    private func resetSelectedSection() {
        guard visibleSections.contains(navigation.section) else { return }
        switch navigation.section {
        case .about, .extensions:
            break
        case .general:
            settingsManager.resetGeneralSettings()
        case .focus:
            settingsManager.resetFocusSettings()
        case .brightness:
            settingsManager.resetBrightnessSettings()
        case .sound:
            settingsManager.resetSoundSettings()
        case .battery:
            settingsManager.resetBatterySettings()
        case .music:
            settingsManager.resetMusicSettings()
        case .codex:
            settingsManager.resetCodexSettings()
        }
    }
}

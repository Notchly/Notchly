//
//  SettingsView.swift
//  Notchly
//
//  Created by n0xbyte on 16.03.2026.
//

import SwiftUI

struct SettingsView: View {
    @ObservedObject var settingsManager: SettingsManager
    @ObservedObject var codexHookIntegrationManager: CodexHookIntegrationManager
    @ObservedObject var claudeHookIntegrationManager: ClaudeHookIntegrationManager
    @ObservedObject var cursorHookIntegrationManager: CursorHookIntegrationManager
    @ObservedObject var lockScreenIdentityManager: LockScreenIdentityManager
    var onTitleChange: (String) -> Void = { _ in }
    @State private var selectedSection: SettingsSection = .general
    @State private var searchText = ""

    var body: some View {
        NavigationSplitView {
            List(selection: selection) {
                if visibleSections.contains(.general) {
                    sidebarRow(.general)
                }
                sidebarGroup("Notifications", sections: [.focus, .brightness, .sound, .battery])
                sidebarGroup("Live Activities", sections: [.music, .codex])
                sidebarGroup("Notchly", sections: [.about])
            }
            .listStyle(.sidebar)
            .searchable(text: $searchText, placement: .sidebar, prompt: "Search")
            .navigationSplitViewColumnWidth(min: 170, ideal: 210, max: 260)
        } detail: {
            if visibleSections.isEmpty {
                ContentUnavailableView.search(text: searchText)
                    .navigationTitle("Settings")
            } else {
                selectedContent
                    .navigationTitle(selectedSection.rawValue)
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
                        if selectedSection != .about {
                            ToolbarItem(placement: .primaryAction) {
                                Button("Reset", action: resetSelectedSection)
                                    .help("Restore default \(selectedSection.rawValue) settings")
                            }
                        }
                    }
            }
        }
        .frame(minWidth: 680, minHeight: 460)
        // AppKit-hosted windows don't mirror SwiftUI's navigation title.
        .onChange(of: visibleSections.isEmpty ? "Settings" : selectedSection.rawValue, initial: true) { _, title in
            onTitleChange(title)
        }
        .onChange(of: searchQuery) { _, query in
            let matches = visibleSections
            guard !query.isEmpty, let first = matches.first else { return }
            if let titleMatch = matches.first(where: { $0.rawValue.localizedStandardContains(query) }) {
                selectedSection = titleMatch
            } else if !matches.contains(selectedSection) {
                selectedSection = first
            }
        }
    }

    private var searchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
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
            get: { selectedSection },
            set: { if let section = $0 { selectedSection = section } }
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
        switch selectedSection {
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
        case .about:
            AboutSettingsView()
        }
    }

    private func moveSelection(by offset: Int) {
        let sections = visibleSections
        guard let index = sections.firstIndex(of: selectedSection) else {
            if let first = sections.first { selectedSection = first }
            return
        }
        selectedSection = sections[(index + offset + sections.count) % sections.count]
    }

    private func resetSelectedSection() {
        guard visibleSections.contains(selectedSection) else { return }
        switch selectedSection {
        case .about:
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

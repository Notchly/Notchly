//
//  DynamicManager.swift
//  Notchly
//
//  Created by n0xbyte on 16.03.2026.
//

import Foundation
import Combine

@MainActor
final class DynamicManager: ObservableObject {
    @Published var translationPresentation: TranslationManager.Presentation = .closed
    @Published var currentModule: IslandModule = .none

    let batteryManager: BatteryManager
    let musicManager: MusicManager
    let settingsManager: SettingsManager
    let agentEventManager: AgentEventManager

    private var cancellables = Set<AnyCancellable>()

    init(
        batteryManager: BatteryManager,
        musicManager: MusicManager,
        settingsManager: SettingsManager,
        agentEventManager: AgentEventManager
    ) {
        self.batteryManager = batteryManager
        self.musicManager = musicManager
        self.settingsManager = settingsManager
        self.agentEventManager = agentEventManager

        bind()
        updateCurrentModule()
    }

    private func bind() {
        musicManager.nowPlayingAvailability
            .combineLatest(musicManager.$isResolvingNowPlaying)
            .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.updateCurrentModule() }
            .store(in: &cancellables)

        // @Published sends before the stored property changes. Read the managers
        // on the next main queue turn so an alert or setting takes effect immediately.
        batteryManager.$battery.map { $0 != nil }.removeDuplicates()
            .combineLatest(
                settingsManager.$showBattery,
                settingsManager.$showMusic,
                agentEventManager.$currentEvent.map { $0 != nil }.removeDuplicates()
            )
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateCurrentModule() }
            .store(in: &cancellables)
    }

    func updateCurrentModule() {
        let newModule: IslandModule

        if agentEventManager.currentEvent != nil {
            newModule = .agent
        } else if settingsManager.showMusic && musicManager.hasNowPlayingContent {
            newModule = .music
        } else if settingsManager.showMusic && musicManager.isResolvingNowPlaying {
            newModule = .none
        } else if settingsManager.showBattery && batteryManager.isBatteryAvailable {
            newModule = .battery
        } else {
            newModule = .none
        }

        guard newModule != currentModule else { return }
        currentModule = newModule
    }
}

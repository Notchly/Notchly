//
//  ContentView.swift
//  Notchly
//
//  Created by n0xbyte on 16.03.2026.
//

import SwiftUI
import AppKit

struct ContentView: View {
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @ObservedObject var batteryManager: BatteryManager
    @ObservedObject var settingsManager: SettingsManager
    @ObservedObject var dynamicManager: DynamicManager
    @ObservedObject var musicManager: MusicManager
    @ObservedObject var focusManager: FocusManager
    let timerManager: FocusTimerManager
    let agendaManager: AgendaManager
    @ObservedObject var fileShelf: FileShelf
    @ObservedObject var brightnessManager: BrightnessManager
    @ObservedObject var networkStatusManager: NetworkStatusManager
    @ObservedObject var agentEventManager: AgentEventManager
    let codexIndicator: CodexIndicatorController
    @ObservedObject var lockScreenOverlayModel: LockScreenOverlayModel
    let animationsEnabled: Bool
    let resumeTranslation: () -> Void
    let onShelfSelectionChange: (Bool) -> Void
    let onMediaAvailabilityChange: (Bool) -> Void
    let onClosedHeightChange: (CGFloat) -> Void

    @State var status: IslandStatus = .closed
    @State var tool: IslandTool = .home
    @State var previousTool: IslandTool = .home
    @State var toolMediaStatus: IslandStatus?
    @State var shelfShowsHistory = false
    @State var progressID = UUID()
    @State var isDropTarget = false
    @State var showChargingPop = false
    @State var isHovered = false
    @State var hasFinishedInitialAppear = false
    @State var autoExpandMusicTask: Task<Void, Never>?
    @State var focusStatusTask: Task<Void, Never>?
    @State var lastMusicAutoOpenKey: String = ""
    @State var stagedMusicAutoOpenKey: String = ""
    @State var lastMusicPauseDate: Date?
    @State var previewAutoCloseKey: String = ""
    @State var focusReturnStatus: IslandStatus = .closed
    @State var focusCollapseShowsMusic = true
    @State var focusStatusIsActive = false
    @State var hidesFocusStatusContentDuringReturn = false
    @State var pendingFocusEventIsActive = false
    @State var pendingFocusEventTimestamp: TimeInterval?
    @State var brightnessStatusTask: Task<Void, Never>?
    @State var brightnessReturnStatus: IslandStatus = .closed
    @State var brightnessCollapseShowsMusic = true
    @State var hidesBrightnessStatusContentDuringReturn = false
    @State var pendingBrightnessEventTimestamp: TimeInterval?
    @State var lastBrightnessStatusEventTime: TimeInterval = 0
    @State var volumeStatusTask: Task<Void, Never>?
    @State var volumeReturnStatus: IslandStatus = .closed
    @State var volumeCollapseShowsMusic = true
    @State var hidesVolumeStatusContentDuringReturn = false
    @State var pendingVolumeEventTimestamp: TimeInterval?
    @State var lastVolumeStatusEventTime: TimeInterval = 0
    @State var networkStatusTask: Task<Void, Never>?
    @State var pendingNetworkEventTimestamp: TimeInterval?
    @State var networkWaitsForMusicCollapse = false
    @State var skipIndicatorTask: Task<Void, Never>?
    @State var isPointerInsideIsland = false
    @State var playPauseBounce = false
    @State var skipIndicator: String?
    @State var showMusicVolumeControl = false
    @State var agentPresentation: AgentPresentation?
    @State var agentDismissTask: Task<Void, Never>?
    @State var agentPresentationTask: Task<Void, Never>?
    @State var showsStandaloneAgentContent = false
    @State var isStandaloneAgentClosing = false
    @State var idleNotchSizeSuppressed = false
    @State var musicStartUsesIdleWidth = false
    @State var musicStartWidthTask: Task<Void, Never>?
    @State var musicEndKeepsFullWidth = false
    @State var musicEndWidthTask: Task<Void, Never>?
    @State var currentScreen: NSScreen?
    @State var resolvedClosedHeight: CGFloat = 36
    @State var presentsLockIsland = false
    @State var lockIslandWidth: CGFloat = 280
    @State var showsOpenedLockIcon = false
    @State var lockIslandTransitionTask: Task<Void, Never>?
    
    private func updateClosedHeight(for screen: NSScreen?) {
        guard lockScreenOverlayModel.state == .music else { return }

        let nextHeight = IslandHeightResolver.closedHeight(for: screen)
        if resolvedClosedHeight != nextHeight {
            resolvedClosedHeight = nextHeight
        }
        onClosedHeightChange(nextHeight)
    }

    var body: some View {
        islandViewWithScreenReader
    }

    private var islandRootView: some View {
        ZStack(alignment: .top) {
            Color.clear
                .allowsHitTesting(false)

            if presentsLockIsland {
                LockScreenIslandView(
                    islandWidth: lockIslandWidth,
                    height: closedHeight,
                    showOpenedLock: showsOpenedLockIcon
                )
                .allowsHitTesting(false)
                .zIndex(10)
            } else {
                if dynamicManager.translationPresentation == .suspended {
                    Button(action: resumeTranslation) {
                        Image(systemName: "character.bubble.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(.black, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Resume translation")
                    .accessibilityLabel("Resume translation")
                    .disabled(agentEventManager.currentEvent?.kind == .accessRequest)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, 2)
                    .zIndex(11)
                }
                interactiveIsland
                    .overlay(alignment: .bottom) {
                        if status == .closed, activeAgentEvent == nil, !showChargingPop {
                            TimerIndicator(manager: timerManager)
                                .onTapGesture { selectTool(.timer) }
                                .fixedSize()
                                .offset(y: 30)
                                .transition(compactTransition)
                        }
                    }
                    .zIndex(10)
                    .scaleEffect(hoverScale, anchor: .top)
                    .onHover { hovering in
                        handleHover(hovering)
                    }
                    .animation(.easeInOut(duration: 0.22), value: settingsManager.showBattery)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var islandViewWithCoreHandlers: some View {
        islandRootView
        .onChange(of: dynamicManager.translationPresentation) { _, presentation in
            if presentation == .island {
                autoExpandMusicTask?.cancel()
                isPointerInsideIsland = false
                isHovered = false
            }
        }
        .onChange(of: status == .opened && selectedTool == .shelf && !presentsLockIsland
                  && !dynamicManager.translationPresentation.visible, initial: true) { _, selected in
            onShelfSelectionChange(selected)
        }
        .onReceive(codexIndicator.dashboardRequests) { selectTool(.agents) }
        .onAppear {
            handleAppear()
        }
        .onDisappear {
            handleDisappear()
        }
        .task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            hasFinishedInitialAppear = true
        }
        .task(id: status) {
            await dismissChargingPop()
        }
        .onChange(of: batteryManager.isCharging) { _, newValue in
            handleChargingChange(newValue)
        }
        .onChange(of: currentMusicAutoOpenKey) { _, _ in
            handleMusicAutoExpand(isPlaying: musicManager.isPlaying)
            playPendingFocusEventIfReady()
            playPendingBrightnessEventIfReady()
            playPendingVolumeEventIfReady()
            playPendingNetworkEventIfReady()
        }
        .onChange(of: dynamicManager.currentModule) { _, module in
            if module != .battery && status == .popping {
                showChargingPop = false
                status = .closed
            }
            playPendingFocusEventIfReady()
            playPendingBrightnessEventIfReady()
            playPendingVolumeEventIfReady()
            playPendingNetworkEventIfReady()
        }
        .onChange(of: musicManager.isPlaying) { _, isPlaying in
            handleMusicPlaybackChange(isPlaying: isPlaying)
            playPendingFocusEventIfReady()
            playPendingBrightnessEventIfReady()
            playPendingVolumeEventIfReady()
            playPendingNetworkEventIfReady()
        }
        .onChange(of: musicManager.hasNowPlayingContent) { _, hasNowPlayingContent in
            handleNowPlayingContentChange(hasNowPlayingContent)
        }
        .onChange(of: animationsEnabled) { _, _ in
            playPendingFocusEventIfReady()
            playPendingBrightnessEventIfReady()
            playPendingVolumeEventIfReady()
            playPendingNetworkEventIfReady()
        }
        .onChange(of: lockScreenOverlayModel.state) { _, state in
            handleLockScreenStateChange(state)
        }
        .onChange(of: status) { oldValue, newValue in
            if newValue == .closed { tool = .home }
            if oldValue == .popping { showChargingPop = false }
            playPendingNetworkEventIfReady()
            guard newValue != .opened else { return }
            guard showMusicVolumeControl else { return }
            showMusicVolumeControl = false
        }
    }

    private var islandViewWithNotificationHandlers: some View {
        islandViewWithCoreHandlers
        .onChange(of: (isBrowsingTools || !isAgentAlertBlockingOtherEvents) && !presentsLockIsland, initial: true) { _, available in
            onMediaAvailabilityChange(available)
        }
        .onChange(of: focusManager.focusEventID) { _, eventID in
            guard eventID > 0 else { return }
            handleFocusEvent(isActive: focusManager.focusEventIsActive)
        }
        .onChange(of: brightnessManager.brightnessEventID) { _, eventID in
            guard eventID > 0 else { return }
            if isBrowsingTools, settingsManager.showBrightnessStatus {
                toolMediaStatus = .brightnessPreview
                return
            }
            handleBrightnessEvent()
        }
        .onChange(of: musicManager.outputVolumeEventID) { _, eventID in
            guard eventID > 0 else { return }
            if isBrowsingTools, settingsManager.showSoundStatus {
                toolMediaStatus = .volumePreview
                return
            }
            handleVolumeEvent()
        }
        .onChange(of: agentEventManager.eventID) { _, eventID in
            guard eventID > 0 else { return }
            handleAgentEventChange(agentEventManager.currentEvent)
        }
        .onChange(of: networkStatusManager.eventID) { _, eventID in
            guard eventID > 0, let event = networkStatusManager.currentEvent else { return }
            handleNetworkStatusEvent(event)
        }
        .onChange(of: settingsManager.showFocusAnimations) { _, isEnabled in
            guard !isEnabled else { return }
            hideFocusStatusPreview()
        }
        .onChange(of: settingsManager.showBrightnessStatus) { _, isEnabled in
            guard !isEnabled else { return }
            hideBrightnessStatusPreview()
        }
        .onChange(of: settingsManager.showSoundStatus) { _, isEnabled in
            guard !isEnabled else { return }
            hideVolumeStatusPreview()
        }
        .onChange(of: settingsManager.showNetworkStatus) { _, isEnabled in
            guard !isEnabled else { return }
            hideNetworkStatusPreview()
        }
        .onChange(of: settingsManager.showBattery) { _, isEnabled in
            handleBatteryVisibilityChange(isEnabled)
        }
        .onChange(of: settingsManager.showMusic) { _, isEnabled in
            handleMusicVisibilityChange(isEnabled)
        }
    }

    private var islandViewWithAnimations: some View {
        islandViewWithNotificationHandlers
        .animation(status == .closed ? closeAnimation : animation, value: status)
        .animation(.easeInOut(duration: 0.18), value: focusStatusIsActive)
        .animation(isBrowsingTools ? tabMotion.animation : animation, value: showMusicVolumeControl)
        .animation(.easeInOut(duration: 0.22), value: batteryManager.batteryLevel)
        // The nonactivating island stays interactive while another app has focus.
        .environment(\.appearsActive, true)
        .preferredColorScheme(.dark)
    }

    private var islandViewWithScreenReader: some View {
        islandViewWithAnimations
        .background(
            WindowScreenReader { screen in
                guard currentScreen !== screen else { return }
                currentScreen = screen
                updateClosedHeight(for: screen)
            }
        )
    }
}

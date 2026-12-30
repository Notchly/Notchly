import SwiftUI
import UniformTypeIdentifiers

extension ContentView {
    var hasBatteryPanel: Bool {
        settingsManager.showBattery && batteryManager.isBatteryAvailable
    }

    var selectedTool: IslandTool {
        tool == .home && !hasPlayableMusic && !hasBatteryPanel ? .timer : tool
    }

    var isBrowsingTools: Bool { status == .opened && selectedTool != .home }

    var tabMotion: IslandTabMotion {
        IslandTabMotion(enabled: animationsEnabled && !reduceMotion)
    }

    private var shelfLayout: FileShelfLayout {
        FileShelfLayout(count: fileShelf.files.count, hasMessage: fileShelf.message != nil)
    }

    private var shelfMotion: ShelfMotion {
        ShelfMotion(enabled: animationsEnabled && !reduceMotion)
    }

    var toolContentHeight: CGFloat {
        selectedTool == .shelf && !shelfShowsHistory ? shelfLayout.height : IslandLayout.toolContentHeight
    }

    // Keep the shelf and other tools mounted, including keyboard focus.
    func toolMediaIndicator(_ preview: IslandStatus) -> some View {
        Group {
            if preview == .volumePreview { volumeIndicator }
            else { brightnessIndicator }
        }
        .allowsHitTesting(false)
        .task(id: [musicManager.outputVolumeEventID, brightnessManager.brightnessEventID]) {
            do { try await Task.sleep(for: .seconds(1.4)) } catch { return }
            withAnimation(.easeOut(duration: 0.18)) { toolMediaStatus = nil }
        }
    }

    func selectTool(_ selection: IslandTool) {
        guard lockScreenOverlayModel.state == .music else { return }
        if selection == .agents {
            // A floating indicator remains clickable during an alert. Cancel the
            // old dismissal so it cannot close the newly opened dashboard.
            resetAgentPresentation()
        } else if !isBrowsingTools && isAgentAlertBlockingOtherEvents {
            return
        }
        let switching = status == .opened && selectedTool != selection
        autoExpandMusicTask?.cancel()
        withAnimation(tabMotion.animation) {
            if switching { previousTool = selectedTool }
            if selection == .shelf { shelfShowsHistory = false }
            showMusicVolumeControl = false
            tool = selection
            status = .opened
        }
        scheduleAutoClose(after: 3)
    }

    var toolsContent: some View {
        Group {
            switch selectedTool {
            case .timer: TimerPanel(manager: timerManager, motion: tabMotion)
            case .agenda: AgendaPanel(manager: agendaManager)
            case .agents: AgentDashboardPanel(manager: agentEventManager)
            case .shelf:
                FileShelfPanel(
                    shelf: fileShelf, history: fileShelf.history,
                    historyEnabled: $settingsManager.clipboardHistoryEnabled, showsHistory: $shelfShowsHistory,
                    motion: shelfMotion,
                    interacted: { scheduleAutoClose(after: 10) }, close: closeIfOpened
                )
            case .home: EmptyView()
            }
        }
        .frame(width: 360, height: toolContentHeight, alignment: .top)
        .foregroundStyle(.primary)
        .offset(y: 38)
    }

    var interactiveIsland: some View {
        activeModuleView
            .overlay(alignment: .bottom) {
                if status == .opened {
                    IslandToolBar(
                        selectedTool: selectedTool, hasPlayableMusic: hasPlayableMusic,
                        hasBatteryPanel: hasBatteryPanel, hasAgentEvent: activeAgentEvent != nil,
                        selectTool: selectTool, closeIfOpened: closeIfOpened
                    )
                    .transition(reduceMotion || !animationsEnabled ? .opacity : IslandMotion.toolbar)
                }
            }
            .overlay {
                if isDropTarget {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.accentColor.opacity(0.16))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 2))
                        .allowsHitTesting(false)
                }
            }
            // The silhouette, rows and bottom toolbar share the same transaction.
            // Keep the animation independent of opening or closing the island.
            // A paste can change both page and row count. Prefer tab timing in that case.
            .animation(tabMotion.animation, value: shelfShowsHistory)
            .animation(shelfMotion.animation, value: shelfLayout)
            .onDrop(of: [UTType.fileURL], isTargeted: $isDropTarget) { providers in
                guard lockScreenOverlayModel.state == .music, fileShelf.receive(providers) else { return false }
                if status == .closed || status == .musicPreview || status == .opened {
                    selectTool(.shelf)
                }
                return true
            }
            .onChange(of: isBrowsingTools) { wasBrowsing, browsing in
                if !browsing { toolMediaStatus = nil }
                if wasBrowsing && !browsing, let event = agentEventManager.currentEvent,
                   agentPresentation == nil {
                    handleAgentEventChange(event)
                }
            }
            .onChange(of: needsPlaybackProgress, initial: true) { _, visible in
                musicManager.observeProgress(progressID, visible: visible)
            }
            .onDisappear { musicManager.observeProgress(progressID, visible: false) }
    }

    private var needsPlaybackProgress: Bool {
        status == .opened && hasPlayableMusic && selectedTool == .home
    }
}

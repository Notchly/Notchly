//
//  ContentView+Computed.swift
//  Notchly
//
//  Created by n0xbyte on 25.03.2026.
//

import SwiftUI
import AppKit

extension ContentView {
    var hasPlayableMusic: Bool {
        settingsManager.showMusic && musicManager.hasNowPlayingContent
    }

    var layout: IslandLayout {
        IslandLayout(
            status: status,
            isMusicModule: hasPlayableMusic,
            showChargingPop: showChargingPop,
            isMusicVolumeControlExpanded: showMusicVolumeControl,
            closedHeight: closedHeight,
            islandWidth: effectiveIslandWidth,
            allowsCompactBaseWidth: musicStartUsesIdleWidth,
            idleWidthOverride: configuredIdleIslandWidth
        )
    }

    var showsCodexActivity: Bool {
        status == .closed && activeAgentEvent == nil && !showChargingPop &&
            settingsManager.codexIndicatorPosition == nil && agentEventManager.codexSessions.count > 0
    }

    var compactPanelSize: CGSize {
        let size = usesIdleNotchSize ? idleNotchSize : layout.closedSize
        guard showsCodexActivity else { return size }
        let cameraWidth = (currentScreen?.safeAreaInsets.top ?? 0) > 0 ? configuredIdleIslandWidth : 0
        return layout.sizeWithActivity(size, cutoutWidth: cameraWidth)
    }

    var compactContentSize: CGSize {
        var size = compactPanelSize
        if showsCodexActivity { size.width -= IslandLayout.activityInset }
        return size
    }

    @ViewBuilder
    var activeModuleView: some View {
        if !isBrowsingTools && !hasPlayableMusic && activeAgentEvent != nil {
            agentContainer
        } else {
            // All interactive tabs share one top-anchored silhouette. The outgoing
            // controls cannot hold the background open or draw past its lower edge.
            let size = isBrowsingTools ? IslandLayout.toolsSize(contentHeight: toolContentHeight)
                                       : status == .closed ? compactPanelSize : layout.islandSize
            let radius = isBrowsingTools ? IslandLayout.toolsRadius : layout.cornerRadius
            IslandContainerView(
                size: size, cornerRadius: radius, spacing: layout.spacing,
                shadowOpacity: status == .opened || status == .popping ? 0.2 : 0
            ) {
                ZStack(alignment: .top) {
                    if hasPlayableMusic || usesStatusOverlay {
                        musicContent
                            .padding(.leading, showsCodexActivity ? IslandLayout.activityInset : 0)
                    } else if hasBatteryPanel && !isBrowsingTools &&
                                (status == .opened || dynamicManager.currentModule == .battery ||
                                 dynamicManager.currentModule == .agent) {
                        batteryContent
                            .padding(.leading, showsCodexActivity ? IslandLayout.activityInset : 0)
                    } else if status != .opened {
                        RoundedRectangle(cornerRadius: radius)
                            .strokeBorder(.white.opacity(isHovered ? 0.09 : 0.04), lineWidth: 1)
                            .overlay {
                                IslandClickCatcher { selectTool(.timer) }
                                    .padding(.leading, showsCodexActivity ? IslandLayout.activityInset : 0)
                            }
                    }
                    if status == .opened {
                        IslandTabContent(previous: previousTool, selected: selectedTool, motion: tabMotion, size: size) {
                            if isBrowsingTools {
                                toolsContent
                            } else if hasPlayableMusic {
                                expandedMusicContent
                            } else {
                                expandedBatteryContent
                            }
                        }
                        .transition(expandedTransition)
                        .zIndex(3)
                        if isBrowsingTools, let toolMediaStatus {
                            toolMediaIndicator(toolMediaStatus)
                                .zIndex(4)
                        }
                    }
                }
                .frame(width: size.width, height: size.height, alignment: .top)
                .overlay(alignment: .leading) {
                    if showsCodexActivity, let start = agentEventManager.codexSessions.oldestStart {
                        CodexRunningView(start: start, count: agentEventManager.codexSessions.count,
                                         controller: codexIndicator)
                            .padding(.leading, 6)
                            .transition(compactTransition)
                    }
                }
                .clipShape(.rect(bottomLeadingRadius: radius, bottomTrailingRadius: radius))
            }
            .animation(closeAnimation, value: showsCodexActivity)
        }
    }

    var closeAnimation: Animation? {
        guard animationsEnabled, !reduceMotion else { return nil }
        return IslandMotion.collapse
    }

    var expandedTransition: AnyTransition {
        guard animationsEnabled, !reduceMotion else { return .opacity }
        return IslandMotion.expanded
    }

    var compactTransition: AnyTransition {
        guard animationsEnabled, !reduceMotion else { return .opacity }
        return IslandMotion.compact
    }

    private var usesStatusOverlay: Bool {
        switch status {
        case .focusCollapse, .focusPreview, .brightnessCollapse, .brightnessPreview,
             .volumeCollapse, .volumePreview, .networkIdle, .networkClosed, .networkPreview:
            return true
        default:
            return false
        }
    }

    var activeAgentEvent: AgentEvent? {
        agentPresentation?.event ?? agentEventManager.currentEvent
    }

    var isAgentAlertBlockingOtherEvents: Bool {
        activeAgentEvent != nil
    }

    var closedHeight: CGFloat {
        resolvedClosedHeight
    }

    var configuredBaseIslandWidth: CGFloat {
        min(max(CGFloat(settingsManager.islandWidth), 280), 360)
    }

    var configuredIdleIslandWidth: CGFloat {
        IslandWidthResolver.idleWidth(
            for: currentScreen,
            configuredIslandWidth: configuredBaseIslandWidth
        )
    }

    var effectiveIslandWidth: CGFloat {
        guard musicStartUsesIdleWidth,
              status == .closed else {
            return CGFloat(settingsManager.islandWidth)
        }

        return configuredIdleIslandWidth + (isHovered ? 8 : 0)
    }

    var usesIdleNotchSize: Bool {
        guard status == .closed else { return false }
        guard !idleNotchSizeSuppressed else { return false }
        if activeAgentEvent != nil {
            return canUseCompactAgentClosedSize
        }
        guard !showChargingPop else { return false }
        guard !musicEndKeepsFullWidth else { return false }
        guard !musicStartUsesIdleWidth else { return true }
        guard !(settingsManager.showMusic && musicManager.hasNowPlayingContent) else { return false }

        switch dynamicManager.currentModule {
        case .none:
            return true
        case .agent:
            return agentEventManager.currentEvent == nil
        case .battery, .music:
            return false
        }
    }

    var canUseCompactAgentClosedSize: Bool {
        guard status == .closed else { return false }
        guard !idleNotchSizeSuppressed else { return false }
        guard !showChargingPop else { return false }
        guard !musicEndKeepsFullWidth else { return false }
        guard !musicStartUsesIdleWidth else { return false }
        guard !(settingsManager.showMusic && musicManager.hasNowPlayingContent) else { return false }

        switch dynamicManager.currentModule {
        case .none, .agent:
            return true
        case .battery, .music:
            return false
        }
    }

    var idleNotchSize: CGSize {
        usesIdleNotchSize && isHovered ? layout.idleHoverSize : layout.idleSize
    }

    var hoverScale: CGFloat {
        if usesIdleNotchSize {
            return 1.0
        }

        guard isHovered else { return 1.0 }

        switch status {
        case .closed:
            return 1.02
        case .popping:
            return 1.02
        case .opened:
            return 1.012
        case .musicPreview:
            return 1.01
        case .focusCollapse:
            return 1.0
        case .focusPreview:
            return 1.01
        case .brightnessCollapse:
            return 1.0
        case .brightnessPreview:
            return 1.01
        case .volumeCollapse:
            return 1.0
        case .volumePreview:
            return 1.01
        case .networkIdle:
            return 1.0
        case .networkClosed:
            return 1.0
        case .networkPreview:
            return 1.01
        case .agentCollapse:
            return 1.0
        case .agentPreview:
            return 1.01
        }
    }

    var hoverOffsetY: CGFloat {
        return isHovered ? 3 : 0
    }

    var currentMusicAutoOpenKey: String {
        [
            musicManager.trackTitle,
            musicManager.artistName,
            musicManager.albumTitle,
            musicManager.sourceName
        ].joined(separator: "|")
    }

    var artworkTransitionKey: String {
        musicManager.wallpaperArtworkIdentity
    }

    var musicProgress: CGFloat {
        guard musicManager.durationMs > 0 else { return 0 }
        return CGFloat(min(max(musicManager.playbackPosition / musicManager.durationMs, 0), 1))
    }

    var isLivestream: Bool {
        musicManager.durationMs <= 0
    }

    var combinedPreviewText: String {
        let title = musicManager.trackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = musicManager.artistName.trimmingCharacters(in: .whitespacesAndNewlines)

        if !title.isEmpty && !artist.isEmpty {
            return "\(title) — \(artist)"
        } else if !title.isEmpty {
            return title
        } else if !artist.isEmpty {
            return artist
        } else {
            return "Now Playing"
        }
    }

    var closedIconColor: Color {
        if batteryManager.isCharging { return .green }
        if batteryManager.batteryLevel <= settingsManager.lowBatteryThreshold { return .red }
        return .white
    }

    var closedTextColor: Color {
        if batteryManager.batteryLevel <= settingsManager.lowBatteryThreshold && !batteryManager.isCharging {
            return .red
        }
        return .primary
    }

    var progressColor: Color {
        if batteryManager.isCharging { return .green }
        if batteryManager.batteryLevel <= settingsManager.lowBatteryThreshold { return .red }
        return .white
    }

    var batterySymbolName: String {
        if batteryManager.isCharging { return "battery.100percent.bolt" }
        switch batteryManager.batteryLevel {
        case 0..<10: return "battery.0"
        case 10..<40: return "battery.25"
        case 40..<70: return "battery.50"
        case 70..<90: return "battery.75"
        default: return "battery.100"
        }
    }

    var stateText: String {
        if batteryManager.isCharging { return "Charging" }
        if batteryManager.batteryLevel <= settingsManager.lowBatteryThreshold { return "Low Battery" }
        return "Battery"
    }

    var animation: Animation {
        .interactiveSpring(duration: 0.5, extraBounce: 0.01, blendDuration: 0.125)
    }

    func formatPlaybackTime(_ totalSeconds: TimeInterval) -> String {
        let seconds = max(0, Int(totalSeconds.rounded()))
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        } else {
            return String(format: "%d:%02d", minutes, secs)
        }
    }
}

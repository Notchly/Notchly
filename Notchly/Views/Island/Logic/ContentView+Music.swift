//
//  ContentView+Music.swift
//  Notchly
//
//  Created by n0xbyte on 25.03.2026.
//

import SwiftUI

extension ContentView {
    var brightnessIndicator: some View {
        SystemLevelView(
            source: .brightness,
            level: brightnessManager.brightnessLevel,
            lineWidth: CGFloat(settingsManager.brightnessLineWidth),
            showsLine: settingsManager.showBrightnessLine,
            showsPercent: settingsManager.showBrightnessPercent,
            size: layout.brightnessPreviewSize
        )
    }

    var volumeIndicator: some View {
        SystemLevelView(
            source: .volume,
            level: musicManager.isOutputMuted ? 0 : musicManager.outputVolume,
            lineWidth: CGFloat(settingsManager.soundLineWidth),
            showsLine: settingsManager.showSoundLine,
            showsPercent: settingsManager.showSoundPercent,
            size: layout.volumePreviewSize
        )
    }

    @ViewBuilder
    var musicContent: some View {
        let isWaveformActive = animationsEnabled && musicManager.isPlaying
        let agentEvent = status == .agentPreview ? activeAgentEvent : nil

        ZStack(alignment: .top) {
            if let agentEvent {
                AgentActivityView(event: agentEvent, size: layout.agentPreviewSize)
                    .id(agentEvent.id)
                    .offset(y: 10)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: -6))
                            .animation(.smooth(duration: 0.22)),
                        removal: .opacity.combined(with: .offset(y: -6))
                            .animation(.easeOut(duration: 0.15))
                    ))
                    .zIndex(5)
            }

            if status == .closed ||
                status == .popping ||
                (status == .focusCollapse && focusCollapseShowsMusic && !hidesFocusStatusContentDuringReturn) ||
                (status == .brightnessCollapse && brightnessCollapseShowsMusic && !hidesBrightnessStatusContentDuringReturn) ||
                (status == .volumeCollapse && volumeCollapseShowsMusic && !hidesVolumeStatusContentDuringReturn) {
                CompactMusicView(
                    artwork: musicManager.artworkImage,
                    trackLabel: currentScreen?.safeAreaInsets.top == 0 && status == .closed &&
                        settingsManager.showTrackOnUnobstructedDisplays ? combinedPreviewText : nil,
                    waveformColor: musicManager.waveformColor,
                    isPlaying: isWaveformActive,
                    size: status == .closed ? compactContentSize : layout.closedSize,
                    hoverOffsetY: hoverOffsetY,
                    skipIndicator: skipIndicator
                )
                .allowsHitTesting(false)
                .transition(compactTransition)
                .zIndex(1)
            }

            if status == .musicPreview {
                PreviewMusicView(
                    artwork: musicManager.artworkImage,
                    combinedPreviewText: combinedPreviewText,
                    waveformColor: musicManager.waveformColor,
                    isPlaying: isWaveformActive,
                    size: layout.musicPreviewSize,
                    skipIndicator: skipIndicator
                )
                .offset(y: 10)
                .transition(.opacity.combined(with: .offset(y: 6)))
                .zIndex(2)
            }

            if status == .focusPreview || (status == .focusCollapse && !focusCollapseShowsMusic && !hidesFocusStatusContentDuringReturn) {
                FocusMusicStatusView(
                    isActive: focusStatusIsActive,
                    hidesLabel: settingsManager.hideFocusLabel,
                    size: layout.focusPreviewSize
                )
                .transition(.opacity.animation(.easeInOut(duration: 0.18)))
                .zIndex(4)
            }

            if status == .brightnessPreview || (status == .brightnessCollapse && !brightnessCollapseShowsMusic && !hidesBrightnessStatusContentDuringReturn) {
                brightnessIndicator
                .transition(.identity)
                .zIndex(4)
            }

            if status == .volumePreview || (status == .volumeCollapse && !volumeCollapseShowsMusic && !hidesVolumeStatusContentDuringReturn) {
                volumeIndicator
                .transition(.identity)
                .zIndex(4)
            }

            if status == .networkClosed || status == .networkPreview {
                NetworkStatusView(
                    event: networkStatusManager.currentEvent,
                    size: status == .networkPreview
                        ? layout.networkPreviewSize
                        : layout.networkClosedSize,
                    isExpanded: status == .networkPreview
                )
                .offset(y: 10)
                .transition(.opacity.combined(with: .offset(y: 6)))
                .zIndex(4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .overlay(
            ZStack {
                if let agentEvent {
                    IslandClickCatcher {
                        guard status == .agentPreview, activeAgentEvent?.id == agentEvent.id else { return }
                        openAgentSourceApp(agentEvent)
                    }
                    .transition(.identity)
                } else if status == .closed || status == .musicPreview {
                    IslandClickCatcher {
                        guard hasPlayableMusic, !isAgentAlertBlockingOtherEvents else { return }

                        autoExpandMusicTask?.cancel()
                        withAnimation(animation) {
                            status = .opened
                        }
                        scheduleAutoClose(after: 2.0)
                    }
                    .transition(.identity)
                }

                if status == .closed || status == .musicPreview {
                    ScrollSwipeCatcher(singleSwipe: true) { deltaX, deltaY in
                        handleMusicScroll(deltaX: deltaX, deltaY: deltaY)
                    }
                }
            }
        )
    }

    var expandedMusicContent: some View {
        ExpandedMusicView(
            musicManager: musicManager,
            artwork: musicManager.artworkImage,
            artworkTransitionKey: artworkTransitionKey,
            title: musicManager.trackTitle,
            artist: musicManager.playbackFeedback ?? musicManager.artistName,
            sourceName: musicManager.sourceName,
            isPlaying: musicManager.isPlaying,
            isShuffleEnabled: musicManager.isShuffleEnabled,
            isShuffleControlAvailable: musicManager.isShuffleControlAvailable,
            isLivestream: isLivestream,
            waveformColor: musicManager.waveformColor,
            playbackPositionText: formatPlaybackTime(musicManager.playbackPosition / 1000),
            durationText: formatPlaybackTime(musicManager.durationMs / 1000),
            progress: musicProgress,
            outputVolume: musicManager.outputVolume,
            isOutputMuted: musicManager.isOutputMuted,
            isVolumeControlExpanded: showMusicVolumeControl,
            size: layout.musicOpenedSize,
            playPauseBounce: playPauseBounce,
            onPreviewSeek: { progress in
                musicManager.previewSeek(toProgress: progress)
            },
            onSeek: { progress in
                musicManager.seek(toProgress: progress)
            },
            onVolumeChange: { volume in
                musicManager.setOutputVolume(volume)
            },
            onToggleMute: {
                musicManager.toggleOutputMute()
            },
            onToggleVolumeControl: {
                withAnimation(animation) {
                    showMusicVolumeControl.toggle()
                }
            },
            onToggleShuffle: {
                musicManager.toggleShuffle(
                    allowSpotifyAppleScript: settingsManager.enableSpotifyAppleScriptControl,
                    allowAppleMusicAppleScript: settingsManager.enableAppleMusicAppleScriptControl
                )
            },
            onPrevious: {
                musicManager.previousTrack()
                scheduleMusicAutoCloseAfterInteraction()
            },
            onTogglePlay: {
                animatePlayPauseButton()
                musicManager.togglePlay()
            },
            onNext: {
                musicManager.nextTrack()
                scheduleMusicAutoCloseAfterInteraction()
            },
            onOpenSourceApp: {
                musicManager.openCurrentPlayerApp()
            }
        )
        .offset(y: 20)
    }

    func handleMusicScroll(deltaX: CGFloat, deltaY: CGFloat) {
        guard hasPlayableMusic, !isAgentAlertBlockingOtherEvents,
              status == .closed || status == .musicPreview else { return }
        autoExpandMusicTask?.cancel()
        performHapticFeedback()
        if abs(deltaX) > abs(deltaY) {
            let forward = deltaX < 0
            showSkipIndicator(forward ? "forward.fill" : "backward.fill")
            if forward {
                musicManager.nextTrack()
            } else {
                musicManager.previousTrack()
            }
            scheduleMusicAutoCloseAfterInteraction()
        } else {
            withAnimation(animation) { status = .opened }
            scheduleAutoClose(after: 2)
        }
    }

    func handleMusicAutoExpand(isPlaying: Bool) {
        guard dynamicManager.translationPresentation != .island else { return }
        guard !isBrowsingTools else { return }
        guard lockScreenOverlayModel.state == .music else { return }
        guard !isAgentAlertBlockingOtherEvents else { return }
        guard dynamicManager.currentModule == .music || musicManager.hasNowPlayingContent else { return }
        guard isPlaying else { return }
        guard settingsManager.showMusic else { return }
        guard status == .closed || status == .musicPreview || status == .opened else { return }

        let key = currentMusicAutoOpenKey
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        if stagedMusicAutoOpenKey == key && status == .closed {
            return
        }

        let shouldStageClosedMusicPreview =
            status == .closed &&
            (musicStartUsesIdleWidth || lastMusicAutoOpenKey.isEmpty || dynamicManager.currentModule != .music)

        if shouldStageClosedMusicPreview {
            stagedMusicAutoOpenKey = key
            autoExpandMusicTask?.cancel()

            autoExpandMusicTask = Task {
                try? await Task.sleep(for: .milliseconds(520))
                guard !Task.isCancelled else { return }

                await MainActor.run {
                    guard musicManager.isPlaying else { return }
                    guard musicManager.hasNowPlayingContent else { return }
                    guard status == .closed else { return }
                    guard stagedMusicAutoOpenKey == key else { return }

                    stagedMusicAutoOpenKey = ""
                    openMusicPreview(for: key)
                }
            }
            return
        }

        if lastMusicAutoOpenKey == key && (status == .musicPreview || status == .opened) {
            return
        }

        openMusicPreview(for: key)
    }

    func openMusicPreview(for key: String) {
        guard lockScreenOverlayModel.state == .music else { return }
        lastMusicAutoOpenKey = key
        stagedMusicAutoOpenKey = ""
        autoExpandMusicTask?.cancel()

        if status == .opened {
            scheduleAutoClose(after: 2.0)
            return
        }

        previewAutoCloseKey = key

        withAnimation(animation) {
            status = .musicPreview
        }

        let scheduledKey = key
        let previewDuration = settingsManager.musicPreviewDuration

        autoExpandMusicTask = Task {
            try? await Task.sleep(for: .seconds(previewDuration))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard !isAgentAlertBlockingOtherEvents else { return }
                guard dynamicManager.currentModule == .music || musicManager.hasNowPlayingContent else { return }
                guard status == .musicPreview, !isPointerInsideIsland else { return }
                guard previewAutoCloseKey == scheduledKey else { return }

                closeIfOpened()
            }
        }
    }

    func handleMusicPlaybackChange(isPlaying: Bool) {
        guard settingsManager.showMusic else { return }

        if isPlaying {
            defer { lastMusicPauseDate = nil }

            guard let lastMusicPauseDate else {
                handleMusicAutoExpand(isPlaying: true)
                return
            }

            guard Date().timeIntervalSince(lastMusicPauseDate) >= 15 else { return }

            handleMusicAutoExpand(isPlaying: true)
            return
        }

        lastMusicPauseDate = Date()

        guard status == .musicPreview else { return }

        autoExpandMusicTask?.cancel()
        autoExpandMusicTask = nil
        previewAutoCloseKey = ""

        withAnimation(animation) {
            status = .closed
        }
    }

    func scheduleMusicAutoCloseAfterInteraction() {
        guard status == .opened || status == .musicPreview else { return }
        scheduleAutoClose(after: 2.0)
    }
}

private struct FocusMusicStatusView: View {
    let isActive: Bool
    let hidesLabel: Bool
    let size: CGSize

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack {
            Image(systemName: "moon.fill")
                .font(.title3)
                .foregroundStyle(isActive ? Color.indigo : .secondary)
                .symbolEffect(.bounce, options: .nonRepeating, value: !reduceMotion && isActive)
                .frame(width: 24, height: 24)
            Spacer()
            if !hidesLabel {
                Text(isActive ? "On" : "Off").font(.headline)
            }
        }
        .padding(.horizontal, 12)
        .frame(width: size.width, height: size.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Focus")
        .accessibilityValue(isActive ? "On" : "Off")
    }
}

private struct SystemLevelView: View {
    enum Source { case brightness, volume }

    let source: Source
    let level: Double
    let lineWidth: CGFloat
    let showsLine: Bool
    let showsPercent: Bool
    let size: CGSize

    private var value: Double { level.isFinite ? min(max(level, 0), 1) : 0 }
    private var percentage: Int { Int((value * 100).rounded()) }

    private var symbol: String {
        switch source {
        case .brightness:
            switch percentage {
            case 0...25: "sun.min.fill"
            case 26...75: "sun.max"
            default: "sun.max.fill"
            }
        case .volume:
            switch percentage {
            case 0: "speaker.slash.fill"
            case 1...33: "speaker.wave.1.fill"
            case 34...66: "speaker.wave.2.fill"
            default: "speaker.wave.3.fill"
            }
        }
    }

    var body: some View {
        HStack {
            Image(systemName: symbol)
                .font(.title3.weight(.medium))
                .frame(width: 24, height: 24)
            Spacer(minLength: 0)
            if showsLine {
                ProgressView(value: value)
                    .progressViewStyle(.linear)
                    .controlSize(.small)
                    .tint(.primary)
                    .frame(width: lineWidth)
            } else if showsPercent {
                Text("\(percentage)")
                    .font(.headline.monospacedDigit())
                    .contentTransition(.numericText())
            }
        }
        .padding(.horizontal, 12)
        .frame(width: size.width, height: size.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(source == .brightness ? "Brightness" : "Volume")
        .accessibilityValue(Text(value, format: .percent.precision(.fractionLength(0))))
    }
}

//
//  ContentView+Battery.swift
//  Notchly
//
//  Created by n0xbyte on 25.03.2026.
//

import SwiftUI

extension ContentView {
    var emptyBar: some View {
        EmptyIslandView(
            size: usesIdleNotchSize ? idleNotchSize : layout.closedSize,
            cornerRadius: layout.cornerRadius,
            spacing: layout.spacing,
            isHovered: isHovered
        )
        .animation(.smooth(duration: 0.22, extraBounce: 0), value: isHovered)
        .animation(animation, value: usesIdleNotchSize)
    }

    var batteryContent: some View {
        ZStack(alignment: .top) {
            if status == .closed {
                CompactBatteryView(
                    batteryLevel: batteryManager.batteryLevel,
                    symbolName: batterySymbolName,
                    iconColor: closedIconColor,
                    textColor: closedTextColor,
                    size: compactContentSize,
                    hoverOffsetY: hoverOffsetY
                )
                .allowsHitTesting(false)
                .transition(compactTransition)
                .zIndex(1)
            }

            if showChargingPop && status != .opened {
                ChargingPopView(
                    batteryLevel: batteryManager.batteryLevel,
                    symbolName: batterySymbolName,
                    showsLabel: (currentScreen?.safeAreaInsets.top ?? 0) == 0,
                    size: layout.chargingSize
                )
                .offset(y: 1)
                .allowsHitTesting(false)
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.92).combined(with: .opacity),
                    removal: .opacity
                ))
                .zIndex(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture {
            guard settingsManager.showBattery else { return }
            if status == .opened {
                closeIfOpened()
            } else {
                autoExpandMusicTask?.cancel()
                withAnimation(animation) { status = .opened }
            }
        }
    }

    var expandedBatteryContent: some View {
        ExpandedBatteryView(
            batteryLevel: batteryManager.batteryLevel,
            isCharging: batteryManager.isCharging,
            symbolName: batterySymbolName,
            progressColor: progressColor,
            stateText: stateText,
            size: layout.openedSize
        )
        .offset(y: 20)
        .allowsHitTesting(false)
    }

    func handleBatteryVisibilityChange(_ isEnabled: Bool) {
        dynamicManager.updateCurrentModule()

        guard !isEnabled else { return }

        showChargingPop = false

        guard dynamicManager.currentModule != .music else { return }
        guard status == .opened || status == .popping else { return }

        withAnimation(animation) {
            status = .closed
        }
    }

    func handleMusicVisibilityChange(_ isEnabled: Bool) {
        dynamicManager.updateCurrentModule()

        autoExpandMusicTask?.cancel()
        autoExpandMusicTask = nil
        previewAutoCloseKey = ""
        stagedMusicAutoOpenKey = ""
        showMusicVolumeControl = false

        if focusReturnStatus == .opened || focusReturnStatus == .musicPreview {
            focusReturnStatus = .closed
        }

        if brightnessReturnStatus == .opened || brightnessReturnStatus == .musicPreview {
            brightnessReturnStatus = .closed
        }

        if volumeReturnStatus == .opened || volumeReturnStatus == .musicPreview {
            volumeReturnStatus = .closed
        }

        if !isEnabled {
            agentPresentation?.restoreControls = false
            musicStartWidthTask?.cancel()
            musicStartWidthTask = nil
            musicStartUsesIdleWidth = false
            musicEndWidthTask?.cancel()
            musicEndWidthTask = nil

            if status == .opened || status == .musicPreview {
                withAnimation(animation) {
                    status = .closed
                }
            } else {
                beginMusicEndWidthTransitionIfNeeded()
            }

            return
        }

        guard musicManager.hasNowPlayingContent else { return }

        handleNowPlayingContentChange(true)

        guard musicManager.isPlaying else { return }

        handleMusicAutoExpand(isPlaying: true)
    }

    func handleChargingChange(_ isCharging: Bool) {
        if !isCharging {
            guard status == .popping else { return }
            withAnimation(animation) {
                showChargingPop = false
                status = .closed
            }
            return
        }

        guard hasFinishedInitialAppear, !isAgentAlertBlockingOtherEvents,
              lockScreenOverlayModel.state == .music, settingsManager.showBattery,
              dynamicManager.currentModule == .battery, status == .closed else { return }

        status = .popping
        withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
            showChargingPop = true
        }
    }

    func dismissChargingPop() async {
        guard status == .popping else { return }
        try? await Task.sleep(for: .milliseconds(1800))
        guard !Task.isCancelled, status == .popping else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) {
            showChargingPop = false
        }

        try? await Task.sleep(for: .milliseconds(180))
        guard !Task.isCancelled, status == .popping else { return }
        withAnimation(animation) {
            status = .closed
        }
    }
}

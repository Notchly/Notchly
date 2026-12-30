//
//  ContentView+Actions.swift
//  Notchly
//
//  Created by n0xbyte on 25.03.2026.
//

import SwiftUI
import AppKit

extension ContentView {
    func handleAppear() {
        status = .closed
        tool = .home
        showChargingPop = false
        isHovered = false
        hideFocusStatusPreview(animated: false)
        hideBrightnessStatusPreview(animated: false)
        hideVolumeStatusPreview(animated: false)
        hideNetworkStatusPreview(animated: false)
        musicStartWidthTask?.cancel()
        musicStartWidthTask = nil
        musicStartUsesIdleWidth = false
        stagedMusicAutoOpenKey = ""
        musicEndWidthTask?.cancel()
        musicEndWidthTask = nil
        musicEndKeepsFullWidth = false
        skipIndicator = nil
        resetAgentPresentation()
        lockIslandTransitionTask?.cancel()
        lockIslandTransitionTask = nil
        lockIslandWidth = lockIslandDestinationWidth
        presentsLockIsland = lockScreenOverlayModel.state == .locked
        showsOpenedLockIcon = false

        if presentsLockIsland {
            scheduleLockIslandExpansion()
        } else if let event = agentEventManager.currentEvent {
            handleAgentEventChange(event)
        }
    }

    func handleDisappear() {
        skipIndicatorTask?.cancel()
        hasFinishedInitialAppear = false
        autoExpandMusicTask?.cancel()
        autoExpandMusicTask = nil
        focusStatusTask?.cancel()
        focusStatusTask = nil
        brightnessStatusTask?.cancel()
        brightnessStatusTask = nil
        volumeStatusTask?.cancel()
        volumeStatusTask = nil
        networkStatusTask?.cancel()
        networkStatusTask = nil
        networkWaitsForMusicCollapse = false
        resetAgentPresentation()
        musicStartWidthTask?.cancel()
        musicStartWidthTask = nil
        musicEndWidthTask?.cancel()
        musicEndWidthTask = nil
        lockIslandTransitionTask?.cancel()
        lockIslandTransitionTask = nil
    }

    func handleLockScreenStateChange(_ state: LockScreenOverlayState) {
        if state == .music {
            beginLockIslandDismissal()
            if let event = agentEventManager.currentEvent {
                handleAgentEventChange(event)
            }
            return
        }

        resetAgentPresentation()
        autoExpandMusicTask?.cancel()
        autoExpandMusicTask = nil
        focusStatusTask?.cancel()
        focusStatusTask = nil
        brightnessStatusTask?.cancel()
        brightnessStatusTask = nil
        volumeStatusTask?.cancel()
        volumeStatusTask = nil
        networkStatusTask?.cancel()
        networkStatusTask = nil
        networkWaitsForMusicCollapse = false
        pendingNetworkEventTimestamp = nil
        musicStartWidthTask?.cancel()
        musicStartWidthTask = nil
        musicEndWidthTask?.cancel()
        musicEndWidthTask = nil

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            status = .closed
            showChargingPop = false
            showMusicVolumeControl = false
            isHovered = false
            isPointerInsideIsland = false
            musicStartUsesIdleWidth = false
            musicEndKeepsFullWidth = false
            stagedMusicAutoOpenKey = ""
            previewAutoCloseKey = ""
            skipIndicator = nil
        }

        beginLockIslandPresentation()
    }

    var lockIslandDestinationWidth: CGFloat {
        settingsManager.showMusic && musicManager.hasNowPlayingContent
            ? configuredBaseIslandWidth
            : configuredIdleIslandWidth
    }

    func beginLockIslandPresentation() {
        lockIslandTransitionTask?.cancel()

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            lockIslandWidth = lockIslandDestinationWidth
            showsOpenedLockIcon = false
            presentsLockIsland = true
        }

        scheduleLockIslandExpansion()
    }

    func scheduleLockIslandExpansion() {
        lockIslandTransitionTask?.cancel()

        lockIslandTransitionTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled,
                  lockScreenOverlayModel.state == .locked else { return }

            withAnimation(.smooth(
                duration: LockScreenTransitionTiming.islandMorphDuration,
                extraBounce: 0
            )) {
                lockIslandWidth = configuredBaseIslandWidth * 1.10
            }

            lockIslandTransitionTask = nil
        }
    }

    func beginLockIslandDismissal() {
        guard presentsLockIsland else { return }
        lockIslandTransitionTask?.cancel()

        withAnimation(.easeOut(duration: 0.10)) {
            showsOpenedLockIcon = true
        }

        withAnimation(.smooth(
            duration: LockScreenTransitionTiming.unlockMorphDuration,
            extraBounce: 0
        )) {
            lockIslandWidth = lockIslandDestinationWidth
        }

        lockIslandTransitionTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(
                LockScreenTransitionTiming.unlockMorphDuration
            ))
            guard !Task.isCancelled,
                  lockScreenOverlayModel.state == .music else { return }

            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                presentsLockIsland = false
                showsOpenedLockIcon = false
            }

            lockIslandTransitionTask = nil
            playPendingNetworkEventIfReady()
        }
    }

    func handleHover(_ hovering: Bool) {
        guard dynamicManager.translationPresentation != .island, isPointerInsideIsland != hovering else { return }

        isPointerInsideIsland = hovering

        withAnimation(.interactiveSpring(duration: 0.28, extraBounce: 0.02)) {
            isHovered = hovering
        }

        if hovering, status == .opened {
            autoExpandMusicTask?.cancel()
        } else if status.shouldAutoClose(pointerInside: hovering) {
            scheduleAutoClose(after: isBrowsingTools ? 0.55 : 0.15)
        }
    }

    func handleNowPlayingContentChange(_ hasNowPlayingContent: Bool) {
        musicStartWidthTask?.cancel()
        musicStartWidthTask = nil
        musicEndWidthTask?.cancel()
        musicEndWidthTask = nil

        guard hasNowPlayingContent else {
            musicStartUsesIdleWidth = false
            stagedMusicAutoOpenKey = ""
            beginMusicEndWidthTransitionIfNeeded()
            return
        }

        musicEndKeepsFullWidth = false

        guard status == .closed else { return }
        guard !showChargingPop else { return }
        if isStandaloneAgentClosing && hasPlayableMusic {
            resetAgentPresentation()
            return
        }
        guard activeAgentEvent == nil else { return }

        musicStartUsesIdleWidth = true

        if musicManager.isPlaying {
            Task { @MainActor in
                handleMusicAutoExpand(isPlaying: true)
            }
        }

        musicStartWidthTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                withAnimation(.smooth(duration: 0.42, extraBounce: 0)) {
                    musicStartUsesIdleWidth = false
                }
                musicStartWidthTask = nil
            }
        }
    }

    func beginMusicEndWidthTransitionIfNeeded() {
        guard status == .closed else {
            musicEndKeepsFullWidth = false
            return
        }
        guard !showChargingPop else {
            musicEndKeepsFullWidth = false
            return
        }
        guard activeAgentEvent == nil else {
            musicEndKeepsFullWidth = false
            return
        }

        musicEndKeepsFullWidth = true

        musicEndWidthTask = Task {
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                withAnimation(.smooth(duration: 0.42, extraBounce: 0)) {
                    musicEndKeepsFullWidth = false
                }
                musicEndWidthTask = nil
            }
        }
    }

    func closeIfOpened() {
        guard status == .opened || status == .musicPreview else { return }
        autoExpandMusicTask?.cancel()
        autoExpandMusicTask = nil
        withAnimation(closeAnimation) {
            status = .closed
            showMusicVolumeControl = false
        }
    }

    func resetAgentPresentation() {
        agentPresentationTask?.cancel()
        agentPresentationTask = nil
        agentDismissTask?.cancel()
        agentDismissTask = nil
        agentPresentation = nil
        showsStandaloneAgentContent = false
        isStandaloneAgentClosing = false
        idleNotchSizeSuppressed = false
    }

    func handleAgentEventChange(_ event: AgentEvent?) {
        guard lockScreenOverlayModel.state == .music else { return }
        if event?.kind == .accessRequest && dynamicManager.translationPresentation == .suspended {
            tool = .home
        }
        // Never replace controls under the pointer. The dashboard updates live,
        // and any alert still pending is presented on leaving the tool.
        guard !isBrowsingTools else { return }
        agentDismissTask?.cancel()
        agentDismissTask = nil

        guard let event else {
            guard let presentation = agentPresentation else { return }
            let delay = presentation.remainingDuration()
            if delay <= 0 {
                dismissAgentPresentation()
            } else {
                agentDismissTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(delay))
                    guard !Task.isCancelled, agentPresentation?.event.id == presentation.event.id else { return }
                    dismissAgentPresentation()
                }
            }
            return
        }

        agentPresentationTask?.cancel()
        agentPresentationTask = nil
        let presentation = AgentPresentation(
            event: event, status: status, hasPlayer: hasPlayableMusic, replacing: agentPresentation
        )
        dismissNetworkStatusBeforeCompetingEvent()
        autoExpandMusicTask?.cancel()
        autoExpandMusicTask = nil
        stagedMusicAutoOpenKey = ""
        previewAutoCloseKey = ""
        focusStatusTask?.cancel()
        brightnessStatusTask?.cancel()
        volumeStatusTask?.cancel()
        musicStartWidthTask?.cancel()
        musicStartWidthTask = nil
        musicStartUsesIdleWidth = false
        musicEndWidthTask?.cancel()
        musicEndWidthTask = nil
        musicEndKeepsFullWidth = false
        showChargingPop = false
        showMusicVolumeControl = false

        if hasPlayableMusic || status == .agentPreview {
            withAnimation(animation) {
                agentPresentation = presentation
                showsStandaloneAgentContent = true
                isStandaloneAgentClosing = false
                idleNotchSizeSuppressed = false
                status = .agentPreview
            }
        } else {
            agentPresentation = presentation
            beginStandaloneAgentPresentation()
        }
    }

    private func dismissAgentPresentation() {
        guard agentEventManager.currentEvent == nil, let presentation = agentPresentation else { return }
        agentPresentationTask?.cancel()
        agentPresentationTask = nil
        guard let destination = presentation.playerDestination(available: hasPlayableMusic) else {
            hideStandaloneAgentPresentationIfNeeded()
            return
        }

        // Retire the alert and expose the player in one transaction, including its click target.
        withAnimation(animation) {
            resetAgentPresentation()
            status = destination
        }
        if destination == .opened && !isPointerInsideIsland {
            scheduleAutoClose(after: 2)
        }
    }

    private func beginStandaloneAgentPresentation() {
        let baseExpandDuration = 0.3
        let expandDuration = 0.42
        let contentDelay = 0.08
        let contentDuration = 0.28

        withAnimation(.smooth(duration: baseExpandDuration, extraBounce: 0)) {
            showsStandaloneAgentContent = false
            isStandaloneAgentClosing = false
            idleNotchSizeSuppressed = true
            status = .closed
        }

        agentPresentationTask?.cancel()
        agentPresentationTask = Task {
            try? await Task.sleep(for: .seconds(baseExpandDuration))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard activeAgentEvent != nil else { return }
                guard status == .closed else { return }

                withAnimation(.smooth(duration: expandDuration, extraBounce: 0)) {
                    status = .agentPreview
                }
            }

            try? await Task.sleep(for: .seconds(contentDelay))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard activeAgentEvent != nil else { return }
                guard status == .agentPreview else { return }

                withAnimation(.smooth(duration: contentDuration, extraBounce: 0)) {
                    showsStandaloneAgentContent = true
                }

                agentPresentationTask = nil
            }
        }
    }

    private func hideStandaloneAgentPresentationIfNeeded() {
        withAnimation(animation) {
            isStandaloneAgentClosing = true
            showsStandaloneAgentContent = false
            idleNotchSizeSuppressed = true
            status = .closed
        }

        agentDismissTask?.cancel()
        agentDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, agentEventManager.currentEvent == nil else { return }
            withAnimation(animation) {
                idleNotchSizeSuppressed = false
            }

            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled, agentEventManager.currentEvent == nil else { return }
            resetAgentPresentation()
            playPendingNetworkEventIfReady()
        }
    }

    func openAgentSourceApp(_ event: AgentEvent?) {
        guard let event else { return }
        AgentNavigation.open(source: event.source, sessionID: event.sessionID)
    }

    func agentPresentationContentKey(for event: AgentEvent?) -> String {
        guard let event else { return "agent-empty" }

        return [
            event.source.lowercased(),
            event.kind.rawValue,
            event.title,
            event.message ?? ""
        ].joined(separator: "|")
    }

    func scheduleAutoClose(after seconds: Double = 2.0) {
        guard dynamicManager.translationPresentation != .island else { return }
        autoExpandMusicTask?.cancel()

        autoExpandMusicTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, status.shouldAutoClose(pointerInside: isPointerInsideIsland) else { return }
            closeIfOpened()
        }
    }

    func performHapticFeedback() {
        DispatchQueue.main.async {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
    }

    func animatePlayPauseButton() {
        playPauseBounce = true

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            playPauseBounce = false
        }
    }

    func showSkipIndicator(_ systemName: String) {
        withAnimation(.easeInOut(duration: 0.16)) {
            skipIndicator = systemName
        }

        skipIndicatorTask?.cancel()
        skipIndicatorTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                skipIndicator = nil
            }
        }
    }

    func handleFocusEvent(isActive: Bool) {
        guard !isBrowsingTools else { return }
        guard !isAgentAlertBlockingOtherEvents else {
            pendingFocusEventTimestamp = nil
            return
        }
        guard settingsManager.showFocusAnimations else { return }
        guard canShowFocusStatusAnimation else {
            queuePendingFocusEvent(isActive: isActive)
            return
        }

        pendingFocusEventTimestamp = nil
        startFocusStatusAnimation(isActive: isActive)
    }

    var canShowFocusStatusAnimation: Bool {
        animationsEnabled
    }

    func queuePendingFocusEvent(isActive: Bool) {
        pendingFocusEventIsActive = isActive
        pendingFocusEventTimestamp = Date.timeIntervalSinceReferenceDate
    }

    func playPendingFocusEventIfReady() {
        guard !isAgentAlertBlockingOtherEvents else {
            pendingFocusEventTimestamp = nil
            return
        }
        guard let timestamp = pendingFocusEventTimestamp else { return }

        guard settingsManager.showFocusAnimations else {
            pendingFocusEventTimestamp = nil
            return
        }

        guard Date.timeIntervalSinceReferenceDate - timestamp < 2.5 else {
            pendingFocusEventTimestamp = nil
            return
        }

        guard canShowFocusStatusAnimation else { return }

        let isActive = pendingFocusEventIsActive
        pendingFocusEventTimestamp = nil
        startFocusStatusAnimation(isActive: isActive)
    }

    private func startFocusStatusAnimation(isActive: Bool) {
        guard !isAgentAlertBlockingOtherEvents else { return }

        dismissNetworkStatusBeforeCompetingEvent()
        let collapseDuration = 0.34

        focusStatusTask?.cancel()
        brightnessStatusTask?.cancel()
        volumeStatusTask?.cancel()
        autoExpandMusicTask?.cancel()
        showMusicVolumeControl = false
        focusStatusIsActive = isActive
        hidesFocusStatusContentDuringReturn = false
        pendingBrightnessEventTimestamp = nil
        pendingVolumeEventTimestamp = nil

        if status == .focusPreview {
            scheduleFocusReturn(
                returnStatus: focusReturnStatus,
                collapseDuration: collapseDuration
            )
            return
        }

        if status == .brightnessPreview || status == .brightnessCollapse {
            brightnessCollapseShowsMusic = true
            hidesBrightnessStatusContentDuringReturn = false
            status = brightnessReturnStatus
        }

        if status == .volumePreview || status == .volumeCollapse {
            volumeCollapseShowsMusic = true
            hidesVolumeStatusContentDuringReturn = false
            status = volumeReturnStatus
        }

        if status != .focusPreview && status != .focusCollapse {
            focusReturnStatus = status
        }

        let canCollapseFromMusic =
            dynamicManager.currentModule == .music &&
            settingsManager.showMusic &&
            musicManager.hasNowPlayingContent

        focusCollapseShowsMusic =
            canCollapseFromMusic &&
            (status != .focusCollapse || focusCollapseShowsMusic)

        withAnimation(.smooth(duration: collapseDuration, extraBounce: 0)) {
            status = .focusCollapse
        }

        let returnStatus = focusReturnStatus

        focusStatusTask = Task {
            try? await Task.sleep(for: .seconds(collapseDuration))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard !isAgentAlertBlockingOtherEvents else { return }
                guard status == .focusCollapse else { return }

                focusCollapseShowsMusic = false

                withAnimation(.smooth(duration: 0.42, extraBounce: 0)) {
                    status = .focusPreview
                }
            }

            await MainActor.run {
                focusStatusTask = nil
                scheduleFocusReturn(
                    returnStatus: returnStatus,
                    collapseDuration: collapseDuration
                )
            }
        }
    }

    func scheduleFocusReturn(
        returnStatus: IslandStatus,
        collapseDuration: Double
    ) {
        focusStatusTask?.cancel()

        focusStatusTask = Task {
            try? await Task.sleep(for: .seconds(settingsManager.focusAnimationDuration))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard !isAgentAlertBlockingOtherEvents else { return }
                guard status == .focusPreview else { return }

                focusCollapseShowsMusic = false
                hidesFocusStatusContentDuringReturn = true

                withAnimation(.smooth(duration: collapseDuration, extraBounce: 0)) {
                    status = .focusCollapse
                }
            }

            try? await Task.sleep(for: .seconds(collapseDuration))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard !isAgentAlertBlockingOtherEvents else { return }
                guard status == .focusCollapse else { return }

                focusCollapseShowsMusic = true
                hidesFocusStatusContentDuringReturn = false
                focusStatusTask = nil

                withAnimation(.smooth(duration: 0.64, extraBounce: 0)) {
                    status = returnStatus
                }

                if (returnStatus == .opened || returnStatus == .musicPreview) && !isPointerInsideIsland {
                    scheduleAutoClose(after: 2.0)
                }
            }
        }
    }

    func handleBrightnessEvent() {
        guard !isBrowsingTools else { return }
        guard !isAgentAlertBlockingOtherEvents else {
            pendingBrightnessEventTimestamp = nil
            return
        }
        guard settingsManager.showBrightnessStatus else { return }

        lastBrightnessStatusEventTime = Date.timeIntervalSinceReferenceDate

        guard canShowBrightnessStatusAnimation else {
            queuePendingBrightnessEvent()
            return
        }

        pendingBrightnessEventTimestamp = nil
        startBrightnessStatusAnimation()
    }

    var canShowBrightnessStatusAnimation: Bool {
        animationsEnabled && settingsManager.showBrightnessStatus
    }

    func queuePendingBrightnessEvent() {
        pendingBrightnessEventTimestamp = Date.timeIntervalSinceReferenceDate
    }

    func playPendingBrightnessEventIfReady() {
        guard !isAgentAlertBlockingOtherEvents else {
            pendingBrightnessEventTimestamp = nil
            return
        }
        guard let timestamp = pendingBrightnessEventTimestamp else { return }

        guard Date.timeIntervalSinceReferenceDate - timestamp < 2.5 else {
            pendingBrightnessEventTimestamp = nil
            return
        }

        guard canShowBrightnessStatusAnimation else { return }

        pendingBrightnessEventTimestamp = nil
        startBrightnessStatusAnimation()
    }

    private func startBrightnessStatusAnimation() {
        guard !isAgentAlertBlockingOtherEvents else { return }

        dismissNetworkStatusBeforeCompetingEvent()
        let collapseDuration = 0.28
        let expandDuration = 0.44
        let settleDuration = 0.1

        if status == .brightnessCollapse {
            return
        }

        if status == .brightnessPreview {
            scheduleBrightnessReturn(
                returnStatus: brightnessReturnStatus,
                collapseDuration: collapseDuration,
                expandDuration: expandDuration
            )
            return
        }

        brightnessStatusTask?.cancel()
        focusStatusTask?.cancel()
        volumeStatusTask?.cancel()
        autoExpandMusicTask?.cancel()
        showMusicVolumeControl = false
        hidesBrightnessStatusContentDuringReturn = false
        pendingFocusEventTimestamp = nil
        pendingVolumeEventTimestamp = nil

        if status == .focusPreview || status == .focusCollapse {
            focusCollapseShowsMusic = true
            hidesFocusStatusContentDuringReturn = false
            status = focusReturnStatus
        }

        if status == .volumePreview || status == .volumeCollapse {
            volumeCollapseShowsMusic = true
            hidesVolumeStatusContentDuringReturn = false
            status = volumeReturnStatus
        }

        if status != .brightnessPreview && status != .brightnessCollapse {
            brightnessReturnStatus = status
        }

        brightnessCollapseShowsMusic =
            dynamicManager.currentModule == .music &&
            settingsManager.showMusic &&
            musicManager.hasNowPlayingContent

        withAnimation(.smooth(duration: collapseDuration, extraBounce: 0)) {
            status = .brightnessCollapse
        }

        let returnStatus = brightnessReturnStatus

        brightnessStatusTask = Task {
            try? await Task.sleep(for: .seconds(collapseDuration))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard !isAgentAlertBlockingOtherEvents else { return }
                guard status == .brightnessCollapse else { return }

                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    brightnessCollapseShowsMusic = false
                }

                withAnimation(.smooth(duration: expandDuration, extraBounce: 0)) {
                    status = .brightnessPreview
                }
            }

            try? await Task.sleep(for: .seconds(expandDuration + settleDuration))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard status == .brightnessPreview else { return }
                brightnessStatusTask = nil
                scheduleBrightnessReturn(
                    returnStatus: returnStatus,
                    collapseDuration: collapseDuration,
                    expandDuration: expandDuration
                )
            }
        }
    }

    func scheduleBrightnessReturn(
        returnStatus: IslandStatus,
        collapseDuration: Double,
        expandDuration: Double
    ) {
        guard brightnessStatusTask == nil else { return }

        brightnessStatusTask = Task {
            while !Task.isCancelled {
                let elapsed = Date.timeIntervalSinceReferenceDate - lastBrightnessStatusEventTime
                let remainingDelay = max(0, 1.3 - elapsed)

                if remainingDelay <= 0 {
                    break
                }

                try? await Task.sleep(for: .seconds(remainingDelay))
            }

            guard !Task.isCancelled else {
                brightnessStatusTask = nil
                return
            }

            await MainActor.run {
                guard !isAgentAlertBlockingOtherEvents else { return }
                guard status == .brightnessPreview else { return }

                brightnessCollapseShowsMusic = false
                hidesBrightnessStatusContentDuringReturn = false

                withAnimation(.smooth(duration: collapseDuration, extraBounce: 0)) {
                    status = .brightnessCollapse
                }
            }

            try? await Task.sleep(for: .seconds(collapseDuration))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard !isAgentAlertBlockingOtherEvents else { return }
                guard status == .brightnessCollapse else { return }

                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    brightnessCollapseShowsMusic = true
                }

                withAnimation(.smooth(duration: expandDuration, extraBounce: 0)) {
                    status = returnStatus
                }
            }

            try? await Task.sleep(for: .seconds(expandDuration + 0.1))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard status == returnStatus else { return }
                brightnessStatusTask = nil

                if (returnStatus == .opened || returnStatus == .musicPreview) && !isPointerInsideIsland {
                    scheduleAutoClose(after: 2.0)
                }
            }
        }
    }

    func handleVolumeEvent() {
        guard !isBrowsingTools else { return }
        guard !isAgentAlertBlockingOtherEvents else {
            pendingVolumeEventTimestamp = nil
            return
        }
        guard settingsManager.showSoundStatus else { return }

        lastVolumeStatusEventTime = Date.timeIntervalSinceReferenceDate

        guard canShowVolumeStatusAnimation else {
            queuePendingVolumeEvent()
            return
        }

        pendingVolumeEventTimestamp = nil
        startVolumeStatusAnimation()
    }

    var canShowVolumeStatusAnimation: Bool {
        animationsEnabled && settingsManager.showSoundStatus
    }

    func queuePendingVolumeEvent() {
        pendingVolumeEventTimestamp = Date.timeIntervalSinceReferenceDate
    }

    func playPendingVolumeEventIfReady() {
        guard !isAgentAlertBlockingOtherEvents else {
            pendingVolumeEventTimestamp = nil
            return
        }
        guard let timestamp = pendingVolumeEventTimestamp else { return }

        guard Date.timeIntervalSinceReferenceDate - timestamp < 2.5 else {
            pendingVolumeEventTimestamp = nil
            return
        }

        guard canShowVolumeStatusAnimation else { return }

        pendingVolumeEventTimestamp = nil
        startVolumeStatusAnimation()
    }

    private func startVolumeStatusAnimation() {
        guard !isAgentAlertBlockingOtherEvents else { return }

        dismissNetworkStatusBeforeCompetingEvent()
        let collapseDuration = 0.28
        let expandDuration = 0.44
        let settleDuration = 0.1

        if status == .volumeCollapse {
            return
        }

        if status == .volumePreview {
            scheduleVolumeReturn(
                returnStatus: volumeReturnStatus,
                collapseDuration: collapseDuration,
                expandDuration: expandDuration
            )
            return
        }

        volumeStatusTask?.cancel()
        focusStatusTask?.cancel()
        brightnessStatusTask?.cancel()
        autoExpandMusicTask?.cancel()
        showMusicVolumeControl = false
        hidesVolumeStatusContentDuringReturn = false
        pendingFocusEventTimestamp = nil
        pendingBrightnessEventTimestamp = nil

        if status == .focusPreview || status == .focusCollapse {
            focusCollapseShowsMusic = true
            hidesFocusStatusContentDuringReturn = false
            status = focusReturnStatus
        }

        if status == .brightnessPreview || status == .brightnessCollapse {
            brightnessCollapseShowsMusic = true
            hidesBrightnessStatusContentDuringReturn = false
            status = brightnessReturnStatus
        }

        if status != .volumePreview && status != .volumeCollapse {
            volumeReturnStatus = status
        }

        volumeCollapseShowsMusic =
            dynamicManager.currentModule == .music &&
            settingsManager.showMusic &&
            musicManager.hasNowPlayingContent

        withAnimation(.smooth(duration: collapseDuration, extraBounce: 0)) {
            status = .volumeCollapse
        }

        let returnStatus = volumeReturnStatus

        volumeStatusTask = Task {
            try? await Task.sleep(for: .seconds(collapseDuration))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard !isAgentAlertBlockingOtherEvents else { return }
                guard status == .volumeCollapse else { return }

                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    volumeCollapseShowsMusic = false
                }

                withAnimation(.smooth(duration: expandDuration, extraBounce: 0)) {
                    status = .volumePreview
                }
            }

            try? await Task.sleep(for: .seconds(expandDuration + settleDuration))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard status == .volumePreview else { return }
                volumeStatusTask = nil
                scheduleVolumeReturn(
                    returnStatus: returnStatus,
                    collapseDuration: collapseDuration,
                    expandDuration: expandDuration
                )
            }
        }
    }

    func scheduleVolumeReturn(
        returnStatus: IslandStatus,
        collapseDuration: Double,
        expandDuration: Double
    ) {
        guard volumeStatusTask == nil else { return }

        volumeStatusTask = Task {
            while !Task.isCancelled {
                let elapsed = Date.timeIntervalSinceReferenceDate - lastVolumeStatusEventTime
                let remainingDelay = max(0, 1.3 - elapsed)

                if remainingDelay <= 0 {
                    break
                }

                try? await Task.sleep(for: .seconds(remainingDelay))
            }

            guard !Task.isCancelled else {
                volumeStatusTask = nil
                return
            }

            await MainActor.run {
                guard !isAgentAlertBlockingOtherEvents else { return }
                guard status == .volumePreview else { return }

                volumeCollapseShowsMusic = false
                hidesVolumeStatusContentDuringReturn = false

                withAnimation(.smooth(duration: collapseDuration, extraBounce: 0)) {
                    status = .volumeCollapse
                }
            }

            try? await Task.sleep(for: .seconds(collapseDuration))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard !isAgentAlertBlockingOtherEvents else { return }
                guard status == .volumeCollapse else { return }

                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    volumeCollapseShowsMusic = true
                }

                withAnimation(.smooth(duration: expandDuration, extraBounce: 0)) {
                    status = returnStatus
                }
            }

            try? await Task.sleep(for: .seconds(expandDuration + 0.1))
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard status == returnStatus else { return }
                volumeStatusTask = nil

                if (returnStatus == .opened || returnStatus == .musicPreview) && !isPointerInsideIsland {
                    scheduleAutoClose(after: 2.0)
                }
            }
        }
    }

    func hideFocusStatusPreview(animated: Bool = true) {
        focusStatusTask?.cancel()
        focusStatusTask = nil
        pendingFocusEventTimestamp = nil

        guard status == .focusPreview || status == .focusCollapse else { return }

        let updates = {
            focusCollapseShowsMusic = true
            hidesFocusStatusContentDuringReturn = false
            status = focusReturnStatus
        }

        if animated {
            withAnimation(animation, updates)
        } else {
            updates()
        }
    }

    func hideBrightnessStatusPreview(animated: Bool = true) {
        brightnessStatusTask?.cancel()
        brightnessStatusTask = nil
        pendingBrightnessEventTimestamp = nil

        guard status == .brightnessPreview || status == .brightnessCollapse else { return }

        let updates = {
            brightnessCollapseShowsMusic = true
            hidesBrightnessStatusContentDuringReturn = false
            status = brightnessReturnStatus
        }

        if animated {
            withAnimation(animation, updates)
        } else {
            updates()
        }
    }

    func hideVolumeStatusPreview(animated: Bool = true) {
        volumeStatusTask?.cancel()
        volumeStatusTask = nil
        pendingVolumeEventTimestamp = nil

        guard status == .volumePreview || status == .volumeCollapse else { return }

        let updates = {
            volumeCollapseShowsMusic = true
            hidesVolumeStatusContentDuringReturn = false
            status = volumeReturnStatus
        }

        if animated {
            withAnimation(animation, updates)
        } else {
            updates()
        }
    }

    func handleNetworkStatusEvent(_ event: NetworkStatusEvent) {
        guard settingsManager.showNetworkStatus else { return }

        if isPresentingNetworkStatus {
            return
        }

        if status == .opened || status == .musicPreview {
            stageNetworkStatusAfterMusicCollapse()
            return
        }

        guard canShowNetworkStatusAnimation else {
            pendingNetworkEventTimestamp = Date.timeIntervalSinceReferenceDate
            return
        }

        pendingNetworkEventTimestamp = nil
        startNetworkStatusAnimation(event)
    }

    var canShowNetworkStatusAnimation: Bool {
        guard animationsEnabled else { return false }
        guard lockScreenOverlayModel.state == .music else { return false }
        guard !presentsLockIsland else { return false }
        guard !isAgentAlertBlockingOtherEvents else { return false }
        guard !networkWaitsForMusicCollapse else { return false }

        switch status {
        case .closed:
            return true
        case .opened, .musicPreview, .popping,
             .focusCollapse, .focusPreview, .brightnessCollapse,
             .brightnessPreview, .volumeCollapse, .volumePreview,
             .networkIdle, .networkClosed, .networkPreview,
             .agentCollapse, .agentPreview:
            return false
        }
    }

    func playPendingNetworkEventIfReady() {
        guard let timestamp = pendingNetworkEventTimestamp else { return }

        guard settingsManager.showNetworkStatus else {
            pendingNetworkEventTimestamp = nil
            return
        }

        guard Date.timeIntervalSinceReferenceDate - timestamp < 3 else {
            pendingNetworkEventTimestamp = nil
            return
        }

        guard canShowNetworkStatusAnimation,
              let event = networkStatusManager.currentEvent else { return }

        pendingNetworkEventTimestamp = nil
        startNetworkStatusAnimation(event)
    }

    private func startNetworkStatusAnimation(_ event: NetworkStatusEvent) {
        guard networkStatusManager.currentEvent == event else { return }
        guard status == .closed else { return }

        networkStatusTask?.cancel()
        networkWaitsForMusicCollapse = false
        autoExpandMusicTask?.cancel()
        showMusicVolumeControl = false

        let horizontalDuration = 0.34
        let previewDuration = 0.42

        withAnimation(.smooth(duration: horizontalDuration, extraBounce: 0)) {
            status = .networkIdle
        }

        networkStatusTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(horizontalDuration))
            guard !Task.isCancelled, status == .networkIdle else { return }

            withAnimation(.smooth(duration: horizontalDuration, extraBounce: 0)) {
                status = .networkClosed
            }

            try? await Task.sleep(for: .seconds(horizontalDuration))
            guard !Task.isCancelled, status == .networkClosed else { return }

            withAnimation(.smooth(duration: previewDuration, extraBounce: 0)) {
                status = .networkPreview
            }

            try? await Task.sleep(for: .seconds(previewDuration))
            guard !Task.isCancelled, status == .networkPreview else { return }

            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, status == .networkPreview else { return }

            withAnimation(.smooth(duration: previewDuration, extraBounce: 0)) {
                status = .networkClosed
            }

            try? await Task.sleep(for: .seconds(previewDuration))
            guard !Task.isCancelled, status == .networkClosed else { return }

            withAnimation(.smooth(duration: horizontalDuration, extraBounce: 0)) {
                status = .networkIdle
            }

            try? await Task.sleep(for: .seconds(horizontalDuration))
            guard !Task.isCancelled, status == .networkIdle else { return }

            networkStatusTask = nil

            withAnimation(.smooth(duration: 0.42, extraBounce: 0)) {
                status = .closed
            }
        }
    }

    func hideNetworkStatusPreview(animated: Bool = true) {
        networkStatusTask?.cancel()
        networkStatusTask = nil
        networkWaitsForMusicCollapse = false
        pendingNetworkEventTimestamp = nil

        guard isPresentingNetworkStatus else { return }

        if animated {
            withAnimation(.smooth(duration: 0.34, extraBounce: 0)) {
                status = .closed
            }
        } else {
            status = .closed
        }
    }

    private func dismissNetworkStatusBeforeCompetingEvent() {
        networkWaitsForMusicCollapse = false
        guard isPresentingNetworkStatus else { return }
        networkStatusTask?.cancel()
        networkStatusTask = nil
        status = .closed
    }

    private func stageNetworkStatusAfterMusicCollapse() {
        pendingNetworkEventTimestamp = Date.timeIntervalSinceReferenceDate
        networkStatusTask?.cancel()
        autoExpandMusicTask?.cancel()
        previewAutoCloseKey = ""
        showMusicVolumeControl = false
        networkWaitsForMusicCollapse = true

        withAnimation(animation) {
            status = .closed
        }

        networkStatusTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            guard status == .closed else {
                networkWaitsForMusicCollapse = false
                networkStatusTask = nil
                return
            }

            networkWaitsForMusicCollapse = false
            networkStatusTask = nil
            playPendingNetworkEventIfReady()
        }
    }

    private var isPresentingNetworkStatus: Bool {
        status == .networkIdle ||
            status == .networkClosed ||
            status == .networkPreview
    }
}

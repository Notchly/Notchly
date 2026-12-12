//
//  MusicManager.swift
//  Notchly
//
//  Created by n0xbyte on 16.03.2026.
//

import Foundation
import AppKit
import SwiftUI
import MediaRemoteAdapter
import Combine
import CoreAudio
import ScriptingBridge

enum MusicSource: String {
    case spotify = "Spotify"
    case appleMusic = "Music"
    case system = "Now Playing"
    case none = "None"
}

final class MusicManager: ObservableObject {
    @MainActor @Published private(set) var isPlaying: Bool = false
    @MainActor @Published private(set) var trackTitle: String = ""
    @MainActor @Published private(set) var artistName: String = ""
    @MainActor @Published private(set) var albumTitle: String = ""
    @MainActor @Published private(set) var artworkAvailable: Bool = false
    @MainActor @Published private(set) var playbackPosition: Double = 0
    @MainActor @Published private(set) var durationMs: Double = 0
    @MainActor @Published private(set) var sourceName: String = ""
    @MainActor @Published private(set) var currentSource: MusicSource = .none
    @MainActor @Published private(set) var artworkImage: NSImage?
    @MainActor @Published private(set) var wallpaperArtworkImage: NSImage?
    @MainActor @Published private(set) var currentTrackIdentity: String = ""
    @MainActor @Published private(set) var wallpaperArtworkIdentity: String = ""
    @MainActor @Published private(set) var wallpaperArtworkRevision = 0
    @MainActor @Published private(set) var waveformColor: Color = .white
    @MainActor @Published private(set) var outputVolume: Double = 0.5
    @MainActor @Published private(set) var isOutputMuted: Bool = false
    @MainActor @Published private(set) var outputVolumeEventID = 0
    @MainActor @Published private(set) var isShuffleEnabled: Bool = false
    @MainActor @Published private(set) var isResolvingNowPlaying: Bool = false

    @MainActor var hasNowPlayingContent: Bool {
        currentSource != .none && (!trackTitle.isEmpty || !artistName.isEmpty || !albumTitle.isEmpty)
    }

    @MainActor var isShuffleControlAvailable: Bool {
        currentSource == .spotify || currentSource == .appleMusic
    }

    nonisolated private let mediaController = MediaController()
    private var progressTask: Task<Void, Never>?
    private var activeSourceRefreshTask: Task<Void, Never>?
    private var nowPlayingTransitionRecoveryTask: Task<Void, Never>?
    private var pausedPlaybackValidationTask: Task<Void, Never>?
    private var artworkClearTask: Task<Void, Never>?
    private var startupTask: Task<Void, Never>?
    private var manualVolumeRefreshTask: Task<Void, Never>?
    private var volumePollTimer: Timer?
    private var manualVolumeInputObserver: NSObjectProtocol?
    private var appTerminationObserver: NSObjectProtocol?
    private var isStarted = false
    private let artworkProcessingQueue = DispatchQueue(
        label: "xyz.notchly.artwork-processing",
        qos: .userInitiated
    )
    private let artworkProcessingState = ArtworkProcessingState()

    private var basePlaybackPosition: Double = 0
    private var baseSyncDate: Date?
    private var currentPlaybackRate: Double = 0
    private var isPreviewSeeking = false
    private var displayedArtworkIdentity: String = ""
    private var pendingArtworkIdentity: String = ""
    private var currentPlayerBundleIdentifier: String = ""
    private var lastAudibleOutputVolume: Double = 0.5
    private var ignoreTransientZeroProgressUntil: Date?
    private var pendingShuffleState: Bool?
    private var pendingShuffleStateUntil: Date?
    private var lastActiveSourceScanTime: TimeInterval = 0
    private var activeSourceRefreshShouldClearIfEmpty = false
    private var cachedOutputMuted: Bool = false
    private var lastOutputMutePollTime: TimeInterval = 0
    private var handledVolumeInputGeneration = 0

    private let progressTickInterval: TimeInterval = 1.0
    private let volumePollInterval: TimeInterval = 3.0
    private let outputMutePollInterval: TimeInterval = 1.0
    private let outputVolumeEventThreshold = 0.045
    private let activeSourceScanThrottle: TimeInterval = 1.2
    private let pausedSourceScanInterval = Duration.seconds(4)

    @Published private(set) var playbackFeedback: String?
    private let settingsManager: SettingsManager
    private var commandTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?

    init(settingsManager: SettingsManager) {
        self.settingsManager = settingsManager
        bindMediaController()
        observePlayerTermination()
    }

    @MainActor
    func start() {
        guard !isStarted else { return }
        isStarted = true
        isResolvingNowPlaying = true
        ManualSystemControlMonitor.shared.start()
        installManualVolumeObserver()

        let mediaController = mediaController
        Task.detached(priority: .utility) {
            mediaController.startListening()
        }

        scheduleStartupFallback()
    }

    private func scheduleStartupFallback() {
        startupTask?.cancel()
        startupTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            guard let self else { return }

            let needsFallback = await MainActor.run { [weak self] in
                guard let self else { return false }
                return !self.hasNowPlayingContent
            }

            if needsFallback {
                _ = await fetchTrackInfoOnce()
            }

            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self else { return }
                if self.isResolvingNowPlaying && !self.hasNowPlayingContent {
                    self.isResolvingNowPlaying = false
                }
                self.refreshOutputVolume(emitsEvent: false)
                self.startVolumePolling()
                self.startupTask = nil
            }
        }
    }

    @MainActor
    func stop() {
        commandTask?.cancel()
        feedbackTask?.cancel()
        playbackFeedback = nil
        startupTask?.cancel()
        startupTask = nil
        progressTask?.cancel()
        progressTask = nil
        activeSourceRefreshTask?.cancel()
        activeSourceRefreshTask = nil
        nowPlayingTransitionRecoveryTask?.cancel()
        nowPlayingTransitionRecoveryTask = nil
        pausedPlaybackValidationTask?.cancel()
        pausedPlaybackValidationTask = nil
        artworkClearTask?.cancel()
        artworkClearTask = nil
        manualVolumeRefreshTask?.cancel()
        manualVolumeRefreshTask = nil
        uninstallManualVolumeObserver()
        artworkProcessingState.invalidate()
        pendingArtworkIdentity = ""
        volumePollTimer?.invalidate()
        volumePollTimer = nil
        mediaController.stopListening()
        isResolvingNowPlaying = false
        isStarted = false
    }

    deinit {
        startupTask?.cancel()
        progressTask?.cancel()
        activeSourceRefreshTask?.cancel()
        nowPlayingTransitionRecoveryTask?.cancel()
        pausedPlaybackValidationTask?.cancel()
        artworkClearTask?.cancel()
        manualVolumeRefreshTask?.cancel()
        artworkProcessingState.invalidate()
        volumePollTimer?.invalidate()
        if let manualVolumeInputObserver {
            NotificationCenter.default.removeObserver(manualVolumeInputObserver)
        }
        if let appTerminationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appTerminationObserver)
        }
        mediaController.stopListening()
    }

    private func fetchTrackInfoOnce() async -> Bool {
        await withCheckedContinuation { continuation in
            let callbackGate = OneShotCallbackGate()
            mediaController.getTrackInfo { [weak self] trackInfo in
                guard callbackGate.claim() else { return }
                guard let self else {
                    continuation.resume(returning: false)
                    return
                }

                Task { @MainActor in
                    guard let trackInfo else {
                        continuation.resume(returning: false)
                        return
                    }

                    let payload = trackInfo.payload
                    let hasUsefulData =
                        !(payload.title ?? "").isEmpty ||
                        !(payload.artist ?? "").isEmpty ||
                        !(payload.album ?? "").isEmpty ||
                        !(payload.bundleIdentifier ?? "").isEmpty

                    if hasUsefulData {
                        self.apply(trackInfo)
                        continuation.resume(returning: true)
                    } else {
                        continuation.resume(returning: false)
                    }
                }
            }
        }
    }

    private func bindMediaController() {
        mediaController.onTrackInfoReceived = { [weak self] trackInfo in
            guard let self else { return }

            Task { @MainActor in
                guard let trackInfo,
                      self.hasDisplayableMetadata(trackInfo.payload) else {
                    self.scheduleNowPlayingTransitionRecovery()
                    return
                }

                self.cancelNowPlayingTransitionRecovery()
                self.apply(trackInfo)
            }
        }

        mediaController.onListenerTerminated = { [weak self] in
            guard let self else { return }

            Task { @MainActor in
                self.recoverActiveSourceOrClear(ignoring: self.currentPlayerBundleIdentifier)
            }
        }
    }

    @MainActor
    private func apply(_ trackInfo: TrackInfo, allowsPausedSourceLookup: Bool = true) {
        cancelNowPlayingTransitionRecovery()

        let payload = trackInfo.payload

        let newTrackTitle = payload.title ?? ""
        let newArtistName = payload.artist ?? ""
        let newAlbumTitle = payload.album ?? ""

        let playing = isPayloadPlaying(payload)
        let durationMicros = payload.durationMicros ?? 0
        let reportedDurationMs = durationMicros / 1000.0

        let reportedElapsedMs = payload.currentElapsedTime.map { $0 * 1000.0 }

        let bundleIdentifier = payload.bundleIdentifier ?? ""
        let newSourceName = payload.applicationName ?? prettySourceName(from: bundleIdentifier)
        let newSource = mapSource(from: bundleIdentifier)

        if shouldIgnorePausedPayload(isPlaying: playing, bundleIdentifier: bundleIdentifier) {
            if isResolvingNowPlaying {
                isResolvingNowPlaying = false
            }
            scheduleActiveSourceRefresh(
                ignoring: bundleIdentifier,
                fallbackPausedTrackInfo: nil,
                clearsCurrentIfNoActiveSource: true
            )
            return
        }

        if playing || !allowsPausedSourceLookup {
            activeSourceRefreshTask?.cancel()
            activeSourceRefreshTask = nil
            activeSourceRefreshShouldClearIfEmpty = false
        }

        if !playing, allowsPausedSourceLookup {
            scheduleActiveSourceRefresh(
                ignoring: bundleIdentifier,
                fallbackPausedTrackInfo: trackInfo
            )
            return
        }

        let newTrackIdentity = [
            newTrackTitle,
            newArtistName,
            newAlbumTitle,
            bundleIdentifier
        ].joined(separator: "|")

        let trackChanged = newTrackIdentity != currentTrackIdentity
        let shouldPreservePlaybackProgress = shouldPreservePlaybackProgressAfterShuffle(
            reportedElapsedMs: reportedElapsedMs,
            reportedDurationMs: reportedDurationMs,
            newTrackTitle: newTrackTitle,
            newArtistName: newArtistName
        )
        let newDurationMs = shouldPreservePlaybackProgress ? max(durationMs, reportedDurationMs) : reportedDurationMs
        let elapsedMs = shouldPreservePlaybackProgress ? estimatedPlaybackPositionMs() : (reportedElapsedMs ?? 0)

        currentTrackIdentity = newTrackIdentity
        currentPlayerBundleIdentifier = bundleIdentifier
        if isResolvingNowPlaying {
            isResolvingNowPlaying = false
        }

        if trackTitle != newTrackTitle {
            trackTitle = newTrackTitle
        }
        if artistName != newArtistName {
            artistName = newArtistName
        }
        if albumTitle != newAlbumTitle {
            albumTitle = newAlbumTitle
        }

        if !playing {
            currentPlaybackRate = 0
            stopProgressTimer()
        }

        if isPlaying != playing {
            isPlaying = playing
        }
        if playing {
            stopPausedPlaybackValidation()
        }
        if durationMs != newDurationMs {
            durationMs = newDurationMs
        }

        let newShuffleEnabled = isShuffleAvailable(for: newSource)
            ? resolvedShuffleEnabled((payload.shuffleMode ?? .off) != .off)
            : false
        if isShuffleEnabled != newShuffleEnabled {
            isShuffleEnabled = newShuffleEnabled
        }

        basePlaybackPosition = elapsedMs
        baseSyncDate = Date()
        currentPlaybackRate = payload.playbackRate ?? (playing ? 1.0 : 0.0)

        if !isPreviewSeeking && playbackPosition != elapsedMs {
            playbackPosition = elapsedMs
        }

        if sourceName != newSourceName {
            sourceName = newSourceName
        }
        if currentSource != newSource {
            currentSource = newSource
        }

        if trackChanged || payload.artwork != nil || !artworkAvailable {
            updateArtwork(from: payload.artwork, for: newTrackIdentity)
        }

        syncProgressTimerState()

        if !playing, hasNowPlayingContent {
            schedulePausedPlaybackValidation(bundleIdentifier: bundleIdentifier)
        }
    }

    private func observePlayerTermination() {
        appTerminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let terminatedApp = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let bundleIdentifier = terminatedApp.bundleIdentifier else {
                return
            }

            Task { @MainActor [weak self] in
                self?.handlePlayerTermination(bundleIdentifier: bundleIdentifier)
            }
        }
    }

    @MainActor
    private func handlePlayerTermination(bundleIdentifier: String) {
        guard !currentPlayerBundleIdentifier.isEmpty else { return }
        guard bundleIdentifier == currentPlayerBundleIdentifier else { return }

        recoverActiveSourceOrClear(ignoring: bundleIdentifier)
    }

    @MainActor
    private func updateArtwork(from artwork: NSImage?, for trackIdentity: String) {
        guard let artwork else {
            artworkProcessingState.invalidate()
            pendingArtworkIdentity = ""
            scheduleArtworkClear(for: trackIdentity)
            return
        }

        artworkClearTask?.cancel()
        artworkClearTask = nil

        guard displayedArtworkIdentity != trackIdentity ||
                !artworkAvailable ||
                artworkImage == nil ||
                wallpaperArtworkImage == nil else {
            return
        }
        guard pendingArtworkIdentity != trackIdentity else { return }
        guard let sourceImage = artwork.cgImage(
            forProposedRect: nil,
            context: nil,
            hints: nil
        ) else {
            return
        }

        pendingArtworkIdentity = trackIdentity
        let requestID = artworkProcessingState.begin()
        let processingState = artworkProcessingState

        artworkProcessingQueue.async { [weak self] in
            guard processingState.isCurrent(requestID) else { return }

            let artworkPayload = autoreleasepool {
                ArtworkImageProcessor.prepare(sourceImage)
            }

            guard processingState.isCurrent(requestID) else { return }
            DispatchQueue.main.async { [weak self] in
                self?.applyPreparedArtwork(
                    artworkPayload,
                    for: trackIdentity,
                    requestID: requestID
                )
            }
        }
    }

    @MainActor
    private func applyPreparedArtwork(
        _ artworkPayload: PreparedArtworkImages,
        for trackIdentity: String,
        requestID: UUID
    ) {
        guard artworkProcessingState.isCurrent(requestID),
              currentTrackIdentity == trackIdentity else {
            if pendingArtworkIdentity == trackIdentity {
                pendingArtworkIdentity = ""
            }
            return
        }

        let preparedArtwork = makeImage(from: artworkPayload.displayImage)
        let wallpaperArtwork = makeImage(from: artworkPayload.wallpaperImage)

        pendingArtworkIdentity = ""
        displayedArtworkIdentity = trackIdentity
        if artworkImage !== preparedArtwork {
            artworkImage = preparedArtwork
        }
        if wallpaperArtworkImage !== wallpaperArtwork {
            wallpaperArtworkImage = wallpaperArtwork
        }
        wallpaperArtworkIdentity = trackIdentity
        wallpaperArtworkRevision &+= 1
        if !artworkAvailable {
            artworkAvailable = true
        }

        if let averageColor = artworkPayload.averageColor {
            let color = NSColor(
                red: averageColor.red,
                green: averageColor.green,
                blue: averageColor.blue,
                alpha: 1
            ).boostedForWaveform
            let nextWaveformColor = Color(nsColor: color)
            if waveformColor != nextWaveformColor {
                waveformColor = nextWaveformColor
            }
        } else {
            if waveformColor != .white {
                waveformColor = .white
            }
        }
    }

    @MainActor
    private func makeImage(from cgImage: CGImage) -> NSImage {
        let size = NSSize(width: cgImage.width, height: cgImage.height)
        let image = NSImage(cgImage: cgImage, size: size)
        image.cacheMode = .never
        return image
    }

    @MainActor
    private func scheduleArtworkClear(for trackIdentity: String) {
        artworkClearTask?.cancel()

        artworkClearTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                guard let self else { return }
                guard !Task.isCancelled else { return }
                guard self.currentTrackIdentity == trackIdentity else {
                    self.artworkClearTask = nil
                    return
                }
                guard self.displayedArtworkIdentity != trackIdentity else {
                    self.artworkClearTask = nil
                    return
                }

                self.clearArtworkImmediately()
                self.artworkClearTask = nil
            }
        }
    }

    @MainActor
    private func clearArtworkImmediately() {
        let hadWallpaperArtwork = wallpaperArtworkImage != nil || !wallpaperArtworkIdentity.isEmpty

        artworkClearTask?.cancel()
        artworkClearTask = nil
        artworkProcessingState.invalidate()
        pendingArtworkIdentity = ""

        if artworkImage != nil {
            artworkImage = nil
        }
        if wallpaperArtworkImage != nil {
            wallpaperArtworkImage = nil
        }
        wallpaperArtworkIdentity = ""
        if hadWallpaperArtwork {
            wallpaperArtworkRevision &+= 1
        }
        if artworkAvailable {
            artworkAvailable = false
        }
        if waveformColor != .white {
            waveformColor = .white
        }
        displayedArtworkIdentity = ""
    }

    @MainActor
    private func startProgressTimerIfNeeded() {
        guard progressTask == nil else { return }
        guard isPlaying, durationMs > 0 else { return }

        let tickInterval = progressTickInterval

        progressTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(tickInterval))
                guard !Task.isCancelled else { return }

                await MainActor.run { [weak self] in
                    self?.tickProgress()
                }
            }
        }
    }

    @MainActor
    private func stopProgressTimer() {
        progressTask?.cancel()
        progressTask = nil
    }

    @MainActor
    private func syncProgressTimerState() {
        if isPlaying && durationMs > 0 {
            startProgressTimerIfNeeded()
        } else {
            stopProgressTimer()
        }
    }

    func openCurrentPlayerApp() { perform(.open) }
    func togglePlay() { perform(.toggle) }
    func nextTrack() { perform(.next) }
    func previousTrack() { perform(.previous) }

    private func showPlaybackFeedback(_ message: String) {
        feedbackTask?.cancel()
        playbackFeedback = message
        feedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.playbackFeedback = nil
        }
    }

    private func perform(_ command: PlaybackCommand) {
        let identity = currentTrackIdentity
        commandTask?.cancel()
        playbackFeedback = nil
        commandTask = Task { [weak self] in
            guard let self else { return }
            let latest = await fetchCurrentTrackInfo()
            guard !Task.isCancelled, currentTrackIdentity == identity else { return }

            let freshID = latest?.payload.bundleIdentifier ?? ""
            if let latest, hasDisplayableMetadata(latest.payload) {
                let payload = latest.payload
                let refresh = command.refresh(
                    displayedID: currentPlayerBundleIdentifier,
                    freshID: freshID,
                    active: isPayloadPlaying(payload),
                    sameTrack: payload.title == trackTitle && (payload.artist ?? "") == artistName
                )
                if refresh != .keepDisplayed { apply(latest, allowsPausedSourceLookup: false) }
                if refresh == .changedPlayer {
                    showPlaybackFeedback("Player changed. Try again.")
                    return
                }
            }

            let bundleID = currentPlayerBundleIdentifier
            guard !bundleID.isEmpty else {
                showPlaybackFeedback("Player unavailable")
                return
            }
            let players = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            let pid = freshID == bundleID ? latest?.payload.PID : nil
            guard let player = players.first(where: { $0.processIdentifier == pid }) ?? players.first else {
                showPlaybackFeedback("Player unavailable")
                return
            }
            let route = command.route(
                bundleID: bundleID,
                freshID: freshID,
                musicEnabled: settingsManager.enableAppleMusicAppleScriptControl,
                spotifyEnabled: settingsManager.enableSpotifyAppleScriptControl
            )
            let wasPlaying = isPlaying
            let before = currentTrackIdentity
            let position = playbackPosition
            switch route {
            case .activate:
                if !player.activate() { showPlaybackFeedback("Couldn’t open player") }
                return
            case .unavailable:
                showPlaybackFeedback("Player unavailable")
                return
            case .direct:
                do {
                    try await command.sendDirectly(to: player.processIdentifier, isMusic: currentSource == .appleMusic)
                } catch {
                    guard !Task.isCancelled else { return }
                    showPlaybackFeedback((error as NSError).code == -1743 ? "Allow Automation in Settings" : "Player didn’t respond")
                    return
                }
            case .system:
                switch command {
                case .toggle: mediaController.togglePlayPause()
                case .previous: mediaController.previousTrack()
                case .next: mediaController.nextTrack()
                case .open: return
                }
            }

            await verifyPlayback(command, track: before, wasPlaying: wasPlaying, position: position)
        }
    }

    private func verifyPlayback(_ command: PlaybackCommand, track: String, wasPlaying: Bool, position: Double) async {
        try? await Task.sleep(for: .milliseconds(850))
        guard !Task.isCancelled, currentTrackIdentity == track else { return }
        if command == .toggle, isPlaying != wasPlaying { return }
        let refreshed = await fetchCurrentTrackInfo()
        guard !Task.isCancelled, currentTrackIdentity == track else { return }
        if let refreshed, refreshed.payload.bundleIdentifier == currentPlayerBundleIdentifier,
           hasDisplayableMetadata(refreshed.payload) {
            apply(refreshed, allowsPausedSourceLookup: false)
        }
        let changed = command == .toggle ? isPlaying != wasPlaying :
            currentTrackIdentity != track || playbackPosition < position
        if !changed { showPlaybackFeedback("No playback change detected") }
    }

    @MainActor
    func toggleShuffle(
        allowSpotifyAppleScript: Bool,
        allowAppleMusicAppleScript: Bool
    ) {
        guard isShuffleControlAvailable else {
            return
        }

        let wasShuffleEnabled = isShuffleEnabled
        let shouldEnableShuffle = !(pendingShuffleState ?? isShuffleEnabled)

        isShuffleEnabled = shouldEnableShuffle
        pendingShuffleState = shouldEnableShuffle
        pendingShuffleStateUntil = Date().addingTimeInterval(4.0)
        ignoreTransientZeroProgressUntil = Date().addingTimeInterval(6.0)

        switch currentSource {
        case .spotify where allowSpotifyAppleScript:
            if !setSpotifyShuffleEnabled(shouldEnableShuffle) {
                isShuffleEnabled = wasShuffleEnabled
                pendingShuffleState = nil
                pendingShuffleStateUntil = nil
                ignoreTransientZeroProgressUntil = nil
            } else {
                ignoreTransientZeroProgressUntil = Date().addingTimeInterval(6.0)
            }

        case .appleMusic where allowAppleMusicAppleScript:
            if !setAppleMusicShuffleEnabled(shouldEnableShuffle) {
                isShuffleEnabled = wasShuffleEnabled
                pendingShuffleState = nil
                pendingShuffleStateUntil = nil
                ignoreTransientZeroProgressUntil = nil
            } else {
                ignoreTransientZeroProgressUntil = Date().addingTimeInterval(6.0)
            }

        case .spotify, .appleMusic:
            mediaController.setShuffleMode(shouldEnableShuffle ? .songs : .off)

        default:
            break
        }
    }

    @MainActor
    func setOutputVolume(_ volume: Double) {
        let clamped = min(max(volume, 0), 1)

        guard SystemOutputVolume.setVolume(clamped) else {
            outputVolume = clamped
            isOutputMuted = clamped <= 0.01
            if clamped > 0.01 {
                lastAudibleOutputVolume = clamped
            }
            return
        }

        if clamped > 0.01 {
            lastAudibleOutputVolume = clamped
            _ = SystemOutputVolume.setMuted(false)
        }

        refreshOutputVolume(emitsEvent: false)
    }

    @MainActor
    func toggleOutputMute() {
        if isOutputMuted || outputVolume <= 0.01 {
            _ = SystemOutputVolume.setMuted(false)
            setOutputVolume(max(lastAudibleOutputVolume, 0.12))
        } else if !SystemOutputVolume.setMuted(true) {
            setOutputVolume(0)
        }

        refreshOutputVolume(emitsEvent: false)
    }

    @MainActor
    func previewSeek(toProgress progress: Double) {
        guard durationMs > 0 else { return }

        let clamped = min(max(progress, 0), 1)
        let targetMs = durationMs * clamped

        isPreviewSeeking = true
        playbackPosition = targetMs
    }

    @MainActor
    func seek(toProgress progress: Double) {
        guard durationMs > 0 else { return }

        let clamped = min(max(progress, 0), 1)
        let targetMs = durationMs * clamped
        let targetSeconds = targetMs / 1000.0

        mediaController.setTime(seconds: targetSeconds)

        playbackPosition = targetMs
        basePlaybackPosition = targetMs
        baseSyncDate = Date()
        isPreviewSeeking = false
    }

    @MainActor
    private func tickProgress() {
        guard isPlaying, durationMs > 0, !isPreviewSeeking else {
            stopProgressTimer()
            return
        }

        guard let baseSyncDate else { return }

        let elapsedSinceSync = Date().timeIntervalSince(baseSyncDate) * 1000.0
        let delta = elapsedSinceSync * currentPlaybackRate
        let newPosition = min(max(basePlaybackPosition + delta, 0), durationMs)

        playbackPosition = newPosition
    }

    @MainActor
    private func startVolumePolling() {
        guard volumePollTimer == nil else { return }

        let timer = Timer(timeInterval: volumePollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshOutputVolume(emitsEvent: true)
            }
        }

        timer.tolerance = 0.75
        volumePollTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @MainActor
    private func refreshOutputVolume(emitsEvent: Bool, forceMuteRefresh: Bool = false) {
        let previousDisplayVolume = isOutputMuted ? 0 : outputVolume
        let previousMuted = isOutputMuted
        var nextVolume = outputVolume

        if let currentVolume = SystemOutputVolume.currentVolume() {
            nextVolume = currentVolume

            if currentVolume > 0.01 {
                lastAudibleOutputVolume = currentVolume
            }
        }

        let now = Date.timeIntervalSinceReferenceDate
        if forceMuteRefresh || now - lastOutputMutePollTime >= outputMutePollInterval {
            cachedOutputMuted = SystemOutputVolume.isMuted() ?? false
            lastOutputMutePollTime = now
        }

        let muted = cachedOutputMuted
        let nextMuted = muted || nextVolume <= 0.01

        let currentDisplayVolume = nextMuted ? 0 : nextVolume
        let volumeChanged = abs(currentDisplayVolume - previousDisplayVolume) >= outputVolumeEventThreshold
        let muteChanged = previousMuted != nextMuted

        if abs(outputVolume - nextVolume) >= 0.001 {
            outputVolume = nextVolume
        }

        if isOutputMuted != nextMuted {
            isOutputMuted = nextMuted
        }

        guard emitsEvent,
              volumeChanged || muteChanged,
              let inputGeneration = ManualSystemControlMonitor.shared.recentVolumeInput(
                after: handledVolumeInputGeneration
              ) else { return }

        handledVolumeInputGeneration = inputGeneration
        outputVolumeEventID += 1
    }

    @MainActor
    private func installManualVolumeObserver() {
        guard manualVolumeInputObserver == nil else { return }

        manualVolumeInputObserver = NotificationCenter.default.addObserver(
            forName: .notchlyManualVolumeInput,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleManualVolumeRefresh()
            }
        }
    }

    @MainActor
    private func uninstallManualVolumeObserver() {
        guard let manualVolumeInputObserver else { return }
        NotificationCenter.default.removeObserver(manualVolumeInputObserver)
        self.manualVolumeInputObserver = nil
    }

    @MainActor
    private func scheduleManualVolumeRefresh() {
        guard manualVolumeRefreshTask == nil else { return }

        manualVolumeRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(35))
            guard !Task.isCancelled, let self else { return }
            self.refreshOutputVolume(emitsEvent: true, forceMuteRefresh: true)

            try? await Task.sleep(for: .milliseconds(110))
            guard !Task.isCancelled else { return }
            self.refreshOutputVolume(emitsEvent: true, forceMuteRefresh: true)
            self.manualVolumeRefreshTask = nil
        }
    }

    @MainActor
    private func clearPlaybackState() {
        cancelNowPlayingTransitionRecovery()

        if isPlaying {
            isPlaying = false
        }
        if !trackTitle.isEmpty {
            trackTitle = ""
        }
        if !artistName.isEmpty {
            artistName = ""
        }
        if !albumTitle.isEmpty {
            albumTitle = ""
        }
        if playbackPosition != 0 {
            playbackPosition = 0
        }
        if durationMs != 0 {
            durationMs = 0
        }
        if !sourceName.isEmpty {
            sourceName = ""
        }
        if currentSource != .none {
            currentSource = .none
        }
        clearArtworkImmediately()
        basePlaybackPosition = 0
        baseSyncDate = nil
        currentPlaybackRate = 0
        isPreviewSeeking = false
        currentTrackIdentity = ""
        displayedArtworkIdentity = ""
        currentPlayerBundleIdentifier = ""
        if isShuffleEnabled {
            isShuffleEnabled = false
        }
        if isResolvingNowPlaying {
            isResolvingNowPlaying = false
        }
        ignoreTransientZeroProgressUntil = nil
        pendingShuffleState = nil
        pendingShuffleStateUntil = nil

        pausedPlaybackValidationTask?.cancel()
        pausedPlaybackValidationTask = nil
        stopProgressTimer()
    }

    @MainActor
    private func shouldIgnorePausedPayload(isPlaying incomingIsPlaying: Bool, bundleIdentifier: String) -> Bool {
        guard !incomingIsPlaying, isPlaying else { return false }
        guard !bundleIdentifier.isEmpty, !currentPlayerBundleIdentifier.isEmpty else { return false }
        return bundleIdentifier != currentPlayerBundleIdentifier
    }

    @MainActor
    private func scheduleActiveSourceRefresh(ignoring ignoredBundleIdentifier: String) {
        scheduleActiveSourceRefresh(
            ignoring: ignoredBundleIdentifier,
            fallbackPausedTrackInfo: nil,
            clearsCurrentIfNoActiveSource: false
        )
    }

    @MainActor
    private func scheduleActiveSourceRefresh(
        ignoring ignoredBundleIdentifier: String,
        fallbackPausedTrackInfo: TrackInfo? = nil,
        clearsCurrentIfNoActiveSource: Bool = false,
        force: Bool = false
    ) {
        if clearsCurrentIfNoActiveSource {
            activeSourceRefreshShouldClearIfEmpty = true
        }

        let now = Date.timeIntervalSinceReferenceDate
        guard activeSourceRefreshTask == nil else { return }
        guard force || now - lastActiveSourceScanTime >= activeSourceScanThrottle else { return }

        lastActiveSourceScanTime = now
        let sourceBundleIdentifierAtScan = currentPlayerBundleIdentifier
        let trackIdentityAtScan = currentTrackIdentity

        activeSourceRefreshTask = Task { [weak self] in
            guard let self else { return }

            let trackInfo = await self.resolvePlayingTrackInfo(
                ignoring: ignoredBundleIdentifier,
                fallbackPausedTrackInfo: fallbackPausedTrackInfo
            )

            await MainActor.run { [weak self] in
                guard let self else { return }
                guard !Task.isCancelled else { return }
                self.activeSourceRefreshTask = nil
                let shouldClearStaleSource = self.activeSourceRefreshShouldClearIfEmpty
                self.activeSourceRefreshShouldClearIfEmpty = false

                guard let trackInfo, self.isPayloadPlaying(trackInfo.payload) else {
                    if shouldClearStaleSource,
                       self.currentPlayerBundleIdentifier == sourceBundleIdentifierAtScan,
                       self.currentTrackIdentity == trackIdentityAtScan {
                        self.clearPlaybackState()
                    } else if let fallbackPausedTrackInfo {
                        self.apply(fallbackPausedTrackInfo, allowsPausedSourceLookup: false)
                    }
                    return
                }

                self.apply(trackInfo)
            }
        }
    }

    @MainActor
    private func recoverActiveSourceOrClear(ignoring ignoredBundleIdentifier: String) {
        cancelNowPlayingTransitionRecovery()
        scheduleActiveSourceRefresh(
            ignoring: ignoredBundleIdentifier,
            fallbackPausedTrackInfo: nil,
            clearsCurrentIfNoActiveSource: true,
            force: true
        )
    }

    @MainActor
    private func scheduleNowPlayingTransitionRecovery() {
        nowPlayingTransitionRecoveryTask?.cancel()

        guard hasNowPlayingContent else {
            recoverActiveSourceOrClear(ignoring: "")
            return
        }

        isResolvingNowPlaying = true

        let expectedTrackIdentity = currentTrackIdentity
        let expectedBundleIdentifier = currentPlayerBundleIdentifier
        let retryDelays = [80, 180, 320, 520]

        nowPlayingTransitionRecoveryTask = Task { [weak self] in
            for delay in retryDelays {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let self else { return }

                var recoveredTrackInfo: TrackInfo?
                if !expectedBundleIdentifier.isEmpty {
                    recoveredTrackInfo = await self.fetchTrackInfo(for: expectedBundleIdentifier)
                }

                if recoveredTrackInfo.map({ self.hasDisplayableMetadata($0.payload) }) != true {
                    recoveredTrackInfo = await self.fetchCurrentTrackInfo()
                }

                guard let recoveredTrackInfo,
                      self.hasDisplayableMetadata(recoveredTrackInfo.payload) else {
                    continue
                }

                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    guard self.currentTrackIdentity == expectedTrackIdentity else { return }

                    self.nowPlayingTransitionRecoveryTask = nil
                    self.apply(recoveredTrackInfo, allowsPausedSourceLookup: false)
                }
                return
            }

            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled else { return }
                guard self.currentTrackIdentity == expectedTrackIdentity else { return }

                self.nowPlayingTransitionRecoveryTask = nil
                self.recoverActiveSourceOrClear(ignoring: "")
            }
        }
    }

    @MainActor
    private func cancelNowPlayingTransitionRecovery() {
        nowPlayingTransitionRecoveryTask?.cancel()
        nowPlayingTransitionRecoveryTask = nil
    }

    private nonisolated func hasDisplayableMetadata(_ payload: TrackInfo.Payload) -> Bool {
        [payload.title, payload.artist, payload.album]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .contains { !$0.isEmpty }
    }

    private func fetchFirstPlayingTrackInfo(ignoring ignoredBundleIdentifier: String) async -> TrackInfo? {
        guard let trackInfo = await fetchCurrentTrackInfo(),
              isPayloadPlaying(trackInfo.payload) else {
            return nil
        }

        let bundleIdentifier = trackInfo.payload.bundleIdentifier ?? ""
        guard ignoredBundleIdentifier.isEmpty || bundleIdentifier != ignoredBundleIdentifier else {
            return nil
        }

        return trackInfo
    }

    private func resolvePlayingTrackInfo(
        ignoring ignoredBundleIdentifier: String,
        fallbackPausedTrackInfo: TrackInfo?
    ) async -> TrackInfo? {
        if let trackInfo = await fetchFirstPlayingTrackInfo(ignoring: ignoredBundleIdentifier) {
            return trackInfo
        }

        guard let fallbackBundleIdentifier = fallbackPausedTrackInfo?.payload.bundleIdentifier,
              !fallbackBundleIdentifier.isEmpty else {
            return nil
        }

        try? await Task.sleep(for: .milliseconds(180))
        guard !Task.isCancelled else { return nil }

        guard let refreshedTrackInfo = await fetchTrackInfo(for: fallbackBundleIdentifier),
              isPayloadPlaying(refreshedTrackInfo.payload) else {
            return nil
        }

        return refreshedTrackInfo
    }

    @MainActor
    private func schedulePausedPlaybackValidation(bundleIdentifier: String) {
        guard pausedPlaybackValidationTask == nil else { return }
        guard !bundleIdentifier.isEmpty else { return }
        let scanInterval = pausedSourceScanInterval

        pausedPlaybackValidationTask = Task { [weak self] in
            var isFirstScan = true

            while !Task.isCancelled {
                let delay = isFirstScan ? Duration.milliseconds(450) : scanInterval
                isFirstScan = false
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self else { return }

                guard let trackInfo = await self.fetchFirstPlayingTrackInfo(ignoring: "") else {
                    continue
                }

                await MainActor.run { [weak self] in
                    guard let self else { return }
                    guard !Task.isCancelled else { return }

                    guard !self.isPlaying else {
                        self.stopPausedPlaybackValidation()
                        return
                    }

                    if self.isPayloadPlaying(trackInfo.payload) {
                        self.apply(trackInfo, allowsPausedSourceLookup: false)
                        self.stopPausedPlaybackValidation()
                    }
                }
            }
        }
    }

    @MainActor
    private func stopPausedPlaybackValidation() {
        pausedPlaybackValidationTask?.cancel()
        pausedPlaybackValidationTask = nil
    }

    private func fetchTrackInfo(for bundleIdentifier: String) async -> TrackInfo? {
        await withCheckedContinuation { continuation in
            let callbackGate = OneShotCallbackGate()
            let controller = MediaController(bundleIdentifier: bundleIdentifier)
            controller.getTrackInfo { trackInfo in
                guard callbackGate.claim() else { return }
                continuation.resume(returning: trackInfo)
            }
        }
    }

    private func fetchCurrentTrackInfo() async -> TrackInfo? {
        await withCheckedContinuation { continuation in
            let callbackGate = OneShotCallbackGate()
            let controller = MediaController()
            controller.getTrackInfo { trackInfo in
                guard callbackGate.claim() else { return }
                continuation.resume(returning: trackInfo)
            }
        }
    }

    private func isPayloadPlaying(_ payload: TrackInfo.Payload) -> Bool {
        payload.isPlaying ?? ((payload.playbackRate ?? 0) > 0)
    }

    @MainActor
    private func shouldPreservePlaybackProgressAfterShuffle(
        reportedElapsedMs: Double?,
        reportedDurationMs: Double,
        newTrackTitle: String,
        newArtistName: String
    ) -> Bool {
        guard let ignoreUntil = ignoreTransientZeroProgressUntil else { return false }

        if Date() > ignoreUntil {
            ignoreTransientZeroProgressUntil = nil
            return false
        }

        let estimatedPosition = estimatedPlaybackPositionMs()
        guard estimatedPosition > 1000, durationMs > 0 else {
            return false
        }

        let reportedPosition = reportedElapsedMs ?? 0
        let incomingLooksLikeReset = reportedPosition <= 1500 || reportedDurationMs <= 0
        let incomingMovesBackward = reportedPosition < estimatedPosition - 500
        guard incomingLooksLikeReset || incomingMovesBackward else { return false }

        let titleMatchesOrMissing =
            newTrackTitle.isEmpty ||
            trackTitle.isEmpty ||
            newTrackTitle == trackTitle
        let artistMatchesOrMissing =
            newArtistName.isEmpty ||
            artistName.isEmpty ||
            newArtistName == artistName

        return titleMatchesOrMissing && artistMatchesOrMissing
    }

    @MainActor
    private func estimatedPlaybackPositionMs() -> Double {
        guard isPlaying, durationMs > 0, let baseSyncDate else {
            return playbackPosition
        }

        let elapsedSinceSync = Date().timeIntervalSince(baseSyncDate) * 1000.0
        let delta = elapsedSinceSync * currentPlaybackRate
        return min(max(basePlaybackPosition + delta, playbackPosition), durationMs)
    }

    @MainActor
    private func resolvedShuffleEnabled(_ reportedShuffleEnabled: Bool) -> Bool {
        guard let pendingShuffleState, let pendingUntil = pendingShuffleStateUntil else {
            return reportedShuffleEnabled
        }

        if Date() > pendingUntil || reportedShuffleEnabled == pendingShuffleState {
            self.pendingShuffleState = nil
            pendingShuffleStateUntil = nil
            return reportedShuffleEnabled
        }

        return pendingShuffleState
    }

    private func mapSource(from bundleIdentifier: String) -> MusicSource {
        switch bundleIdentifier {
        case "com.spotify.client":
            return .spotify
        case "com.apple.Music":
            return .appleMusic
        case "":
            return .none
        default:
            return .system
        }
    }

    private func isShuffleAvailable(for source: MusicSource) -> Bool {
        source == .spotify || source == .appleMusic
    }

    private func prettySourceName(from bundleIdentifier: String) -> String {
        switch bundleIdentifier {
        case "com.spotify.client":
            return "Spotify"
        case "com.apple.Music":
            return "Music"
        case "":
            return ""
        default:
            return "Now Playing"
        }
    }

    @discardableResult
    private func setSpotifyShuffleEnabled(_ enabled: Bool) -> Bool {
        setScriptableApplicationBoolean(
            bundleIdentifier: "com.spotify.client",
            key: "shuffling",
            setter: "setShuffling:",
            enabled: enabled
        )
    }

    @discardableResult
    private func setAppleMusicShuffleEnabled(_ enabled: Bool) -> Bool {
        if enabled {
            let didSetShuffleMode = setScriptableApplicationEnum(
                bundleIdentifier: "com.apple.Music",
                key: "shuffleMode",
                setter: "setShuffleMode:",
                value: fourCharacterCode("kShS")
            )

            guard didSetShuffleMode else {
                return false
            }
        }

        return setScriptableApplicationBoolean(
            bundleIdentifier: "com.apple.Music",
            key: "shuffleEnabled",
            setter: "setShuffleEnabled:",
            enabled: enabled
        )
    }

    private func setScriptableApplicationBoolean(
        bundleIdentifier: String,
        key: String,
        setter: String,
        enabled: Bool
    ) -> Bool {
        setScriptableApplicationValue(
            bundleIdentifier: bundleIdentifier,
            key: key,
            setter: setter,
            value: NSNumber(value: enabled)
        )
    }

    private func setScriptableApplicationEnum(
        bundleIdentifier: String,
        key: String,
        setter: String,
        value: OSType
    ) -> Bool {
        setScriptableApplicationValue(
            bundleIdentifier: bundleIdentifier,
            key: key,
            setter: setter,
            value: NSNumber(value: value)
        )
    }

    private func setScriptableApplicationValue(
        bundleIdentifier: String,
        key: String,
        setter: String,
        value: NSNumber
    ) -> Bool {
        guard let application = SBApplication(bundleIdentifier: bundleIdentifier) else {
            return false
        }

        application.timeout = 3
        guard application.responds(to: NSSelectorFromString(setter)) else {
            return false
        }

        application.setValue(value, forKey: key)
        return application.lastError() == nil
    }

    private func fourCharacterCode(_ string: String) -> OSType {
        string.utf8.prefix(4).reduce(OSType(0)) { result, byte in
            (result << 8) + OSType(byte)
        }
    }

}

private final class ArtworkProcessingState: @unchecked Sendable {
    private let lock = NSLock()
    private var currentRequestID = UUID()

    func begin() -> UUID {
        lock.lock()
        defer { lock.unlock() }

        let requestID = UUID()
        currentRequestID = requestID
        return requestID
    }

    func invalidate() {
        lock.lock()
        currentRequestID = UUID()
        lock.unlock()
    }

    func isCurrent(_ requestID: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return currentRequestID == requestID
    }
}

private final class OneShotCallbackGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isClaimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard !isClaimed else { return false }
        isClaimed = true
        return true
    }
}

private enum SystemOutputVolume {
    private static let outputScope = AudioObjectPropertyScope(kAudioDevicePropertyScopeOutput)
    private static let mainElement = AudioObjectPropertyElement(kAudioObjectPropertyElementMain)
    private static let leftElement = AudioObjectPropertyElement(1)
    private static let rightElement = AudioObjectPropertyElement(2)
    private static let defaultDeviceCacheDuration: TimeInterval = 5
    private static var cachedDefaultOutputDeviceID: AudioDeviceID?
    private static var cachedDefaultOutputDeviceReadTime: TimeInterval = 0

    static func currentVolume() -> Double? {
        guard let deviceID = defaultOutputDeviceID() else { return nil }

        if let mainVolume = scalarValue(
            deviceID: deviceID,
            selector: kAudioDevicePropertyVolumeScalar,
            element: mainElement
        ) {
            return Double(mainVolume)
        }

        let channelVolumes = [leftElement, rightElement].compactMap {
            scalarValue(deviceID: deviceID, selector: kAudioDevicePropertyVolumeScalar, element: $0)
        }

        guard !channelVolumes.isEmpty else { return nil }
        let average = channelVolumes.reduce(Float32(0), +) / Float32(channelVolumes.count)
        return Double(average)
    }

    static func setVolume(_ volume: Double) -> Bool {
        guard let deviceID = defaultOutputDeviceID() else { return false }

        let clamped = Float32(min(max(volume, 0), 1))

        if setScalarValue(
            clamped,
            deviceID: deviceID,
            selector: kAudioDevicePropertyVolumeScalar,
            element: mainElement
        ) {
            return true
        }

        let leftSet = setScalarValue(
            clamped,
            deviceID: deviceID,
            selector: kAudioDevicePropertyVolumeScalar,
            element: leftElement
        )
        let rightSet = setScalarValue(
            clamped,
            deviceID: deviceID,
            selector: kAudioDevicePropertyVolumeScalar,
            element: rightElement
        )

        return leftSet || rightSet
    }

    static func isMuted() -> Bool? {
        guard let deviceID = defaultOutputDeviceID() else { return nil }

        if let mainMuted = integerValue(
            deviceID: deviceID,
            selector: kAudioDevicePropertyMute,
            element: mainElement
        ) {
            return mainMuted != 0
        }

        let channelMuted = [leftElement, rightElement].compactMap {
            integerValue(deviceID: deviceID, selector: kAudioDevicePropertyMute, element: $0)
        }

        guard !channelMuted.isEmpty else { return nil }
        return channelMuted.allSatisfy { $0 != 0 }
    }

    static func setMuted(_ muted: Bool) -> Bool {
        guard let deviceID = defaultOutputDeviceID() else { return false }

        let value: UInt32 = muted ? 1 : 0

        if setIntegerValue(
            value,
            deviceID: deviceID,
            selector: kAudioDevicePropertyMute,
            element: mainElement
        ) {
            return true
        }

        let leftSet = setIntegerValue(
            value,
            deviceID: deviceID,
            selector: kAudioDevicePropertyMute,
            element: leftElement
        )
        let rightSet = setIntegerValue(
            value,
            deviceID: deviceID,
            selector: kAudioDevicePropertyMute,
            element: rightElement
        )

        return leftSet || rightSet
    }

    private static func defaultOutputDeviceID() -> AudioDeviceID? {
        let now = Date.timeIntervalSinceReferenceDate
        if let cachedDefaultOutputDeviceID,
           now - cachedDefaultOutputDeviceReadTime < defaultDeviceCacheDuration {
            return cachedDefaultOutputDeviceID
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: mainElement
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )

        guard status == noErr, deviceID != AudioDeviceID(kAudioObjectUnknown) else {
            cachedDefaultOutputDeviceID = nil
            cachedDefaultOutputDeviceReadTime = now
            return nil
        }

        cachedDefaultOutputDeviceID = deviceID
        cachedDefaultOutputDeviceReadTime = now
        return deviceID
    }

    private static func scalarValue(
        deviceID: AudioDeviceID,
        selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement
    ) -> Float32? {
        var address = propertyAddress(selector: selector, element: element)
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }

        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value)

        guard status == noErr else { return nil }
        return min(max(value, 0), 1)
    }

    private static func setScalarValue(
        _ value: Float32,
        deviceID: AudioDeviceID,
        selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement
    ) -> Bool {
        var address = propertyAddress(selector: selector, element: element)
        guard isSettable(deviceID: deviceID, address: &address) else { return false }

        var mutableValue = value
        let size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &mutableValue)

        return status == noErr
    }

    private static func integerValue(
        deviceID: AudioDeviceID,
        selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement
    ) -> UInt32? {
        var address = propertyAddress(selector: selector, element: element)
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }

        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value)

        guard status == noErr else { return nil }
        return value
    }

    private static func setIntegerValue(
        _ value: UInt32,
        deviceID: AudioDeviceID,
        selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement
    ) -> Bool {
        var address = propertyAddress(selector: selector, element: element)
        guard isSettable(deviceID: deviceID, address: &address) else { return false }

        var mutableValue = value
        let size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &mutableValue)

        return status == noErr
    }

    private static func isSettable(
        deviceID: AudioDeviceID,
        address: inout AudioObjectPropertyAddress
    ) -> Bool {
        guard AudioObjectHasProperty(deviceID, &address) else { return false }

        var isSettable = DarwinBoolean(false)
        let status = AudioObjectIsPropertySettable(deviceID, &address, &isSettable)

        return status == noErr && isSettable.boolValue
    }

    private static func propertyAddress(
        selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: outputScope,
            mElement: element
        )
    }
}

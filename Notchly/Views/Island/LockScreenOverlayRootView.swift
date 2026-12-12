//
//  LockScreenOverlayRootView.swift
//  Notchly
//

import SwiftUI

struct LockScreenOverlayRootView: View {
    @ObservedObject var model: LockScreenOverlayModel
    @ObservedObject var settingsManager: SettingsManager
    @ObservedObject var musicManager: MusicManager

    let screenSize: CGSize
    let lockScreenPlayerYPosition: CGFloat
    let expandedArtworkSize: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var displayedArtworkSize: CGFloat {
        (expandedArtworkSize + 18) * 1.05
    }

    private var displayedPlayerYPosition: CGFloat {
        let lowerPlayerOffset = 154 * 1.10 * 0.10
        let expandedOffset = model.isArtworkExpanded ? displayedArtworkSize * 0.10 + 18 : 0
        return lockScreenPlayerYPosition + lowerPlayerOffset + expandedOffset
    }

    private var hasPlayer: Bool {
        settingsManager.showMusic && musicManager.hasNowPlayingContent
    }

    var body: some View {
        let locked = model.state == .locked
        ZStack(alignment: .top) {
            Color.clear.allowsHitTesting(false)
            if hasPlayer {
                LockScreenMusicPlayerView(
                    musicManager: musicManager,
                    settingsManager: settingsManager,
                    isVisible: locked,
                    isArtworkExpanded: model.isArtworkExpanded,
                    expandedArtworkSize: displayedArtworkSize,
                    onExpandArtwork: { setExpanded(true) },
                    onCollapseArtwork: { setExpanded(false) }
                )
                .position(x: screenSize.width / 2, y: displayedPlayerYPosition)
                .opacity(locked ? 1 : 0)
                .offset(y: locked || reduceMotion ? 0 : 10)
                .allowsHitTesting(locked)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: locked)
            }
        }
        .frame(width: screenSize.width, height: screenSize.height)
        .ignoresSafeArea()
        .onAppear { syncArtwork() }
        .onChange(of: model.state) { _, state in
            if state == .locked {
                syncArtwork()
            } else if settingsManager.enableLockSound {
                UnlockSoundPlayer.shared.play()
            }
        }
        .onChange(of: hasPlayer) { _, _ in syncArtwork() }
        .onChange(of: musicManager.wallpaperArtworkRevision) { _, _ in syncArtwork() }
    }

    private func setExpanded(_ expanded: Bool) {
        guard model.state == .locked else { return }
        model.prefersExpandedArtwork = expanded
        syncArtwork()
    }

    private func syncArtwork() {
        guard model.state == .locked else { return }
        let available = hasPlayer && musicManager.wallpaperArtworkImage != nil &&
            musicManager.wallpaperArtworkIdentity == musicManager.currentTrackIdentity
        withAnimation(reduceMotion ? nil : LockScreenTransitionTiming.artworkAnimation) {
            model.syncExpandedArtwork(available: available)
        }
    }
}

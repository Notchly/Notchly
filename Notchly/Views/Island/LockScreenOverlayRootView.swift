//
//  LockScreenOverlayRootView.swift
//  Notchly
//

import SwiftUI

struct LockScreenOverlayRootView: View {
    @ObservedObject var model: LockScreenOverlayModel
    @ObservedObject var settingsManager: SettingsManager
    @ObservedObject var musicManager: MusicManager

    let layout: LockScreenPlayerLayout

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                    expandedArtworkSize: layout.artworkSize,
                    onExpandArtwork: { setExpanded(true) },
                    onCollapseArtwork: { setExpanded(false) }
                )
                .scaleEffect(layout.scale)
                .position(x: layout.panelSize.width / 2, y: model.isArtworkExpanded ? layout.expandedY : layout.compactY)
                .opacity(locked ? 1 : 0)
                .offset(y: locked || reduceMotion ? 0 : 10)
                .allowsHitTesting(locked)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: locked)
            }
        }
        .frame(width: layout.panelSize.width, height: layout.panelSize.height)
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

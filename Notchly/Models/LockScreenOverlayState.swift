//
//  LockScreenOverlayState.swift
//  Notchly
//
//  Created by n0xbyte on 03.05.2026.
//

import Combine
import SwiftUI

enum LockScreenOverlayState: Equatable {
    case locked
    case music
}

/// Keep even the transparent parts of the interactive panel out of the
/// system clock and sign-in regions. Only the noninteractive backdrop fills the screen.
struct LockScreenPlayerLayout {
    static let playerSize = CGSize(width: 339 * 1.10, height: 154 * 1.10)
    static let artworkGap: CGFloat = 18
    let panelSize: CGSize
    let topInset: CGFloat
    let scale: CGFloat
    let artworkSize: CGFloat
    let compactY: CGFloat
    let expandedY: CGFloat

    init(screenSize: CGSize) {
        let height = max(1, screenSize.height)
        let width = max(1, screenSize.width)
        topInset = min(height * 0.33, max(176, height * 0.26))
        let bottomInset = min(height * 0.24, max(146, height * 0.16))
        let available = height - topInset - bottomInset
        scale = min(1, available / 310, width / (Self.playerSize.width + 32))
        let halfPlayer = Self.playerSize.height / 2
        let maxY = available - (halfPlayer + 12) * scale
        compactY = min(maxY, height * 0.68 - topInset + 17 * scale)
        let desiredSize = min(width * 0.36, height * 0.4, 560)
        expandedY = min(maxY, compactY + 18 * scale + desiredSize * 0.1)
        artworkSize = min(desiredSize / scale, expandedY / scale - halfPlayer - Self.artworkGap - 8)
        let panelWidth = max(artworkSize + 48, Self.playerSize.width + 32) * scale
        panelSize = CGSize(width: min(width, panelWidth), height: available)
    }
}

enum LockScreenTransitionTiming {
    static let artworkDuration: TimeInterval = 0.40
    static let artworkAnimation = Animation.smooth(duration: artworkDuration, extraBounce: 0)
    static let islandMorphDuration: TimeInterval = 0.42
    static let unlockMorphDuration: TimeInterval = 0.56
    static let windowCloseDelayMilliseconds = 740
}

@MainActor
final class LockScreenOverlayModel: ObservableObject {
    @Published var state: LockScreenOverlayState = .music
    @Published var isArtworkExpanded = false
    @Published var prefersExpandedArtwork = false

    func syncExpandedArtwork(available: Bool) {
        guard state == .locked else { return }
        let expanded = prefersExpandedArtwork && available
        if isArtworkExpanded != expanded { isArtworkExpanded = expanded }
    }

    var showsArtworkBackdrop: Bool {
        state == .locked && isArtworkExpanded
    }
}

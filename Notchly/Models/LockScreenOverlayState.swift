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

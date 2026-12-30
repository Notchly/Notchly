//
//  IslandStatus.swift
//  Notchly
//
//  Created by n0xbyte on 25.03.2026.
//

import Foundation

enum IslandStatus {
    case closed
    case opened
    case popping
    case musicPreview
    case focusCollapse
    case focusPreview
    case brightnessCollapse
    case brightnessPreview
    case volumeCollapse
    case volumePreview
    case networkIdle
    case networkClosed
    case networkPreview
    case agentCollapse
    case agentPreview

    func shouldAutoClose(pointerInside: Bool) -> Bool {
        !pointerInside && (self == .opened || self == .musicPreview)
    }
}

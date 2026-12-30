//
//  IslandLayout.swift
//  Notchly
//
//  Created by n0xbyte on 25.03.2026.
//

import SwiftUI

struct IslandLayout {
    static let toolsSize = CGSize(width: 392, height: 262)
    static let toolContentHeight: CGFloat = 176
    static let toolsRadius: CGFloat = 28

    static func toolsSize(contentHeight: CGFloat) -> CGSize {
        let margins = toolsSize.height - toolContentHeight
        return CGSize(width: toolsSize.width, height: margins + contentHeight)
    }

    let status: IslandStatus
    let isMusicModule: Bool
    let showChargingPop: Bool
    let isMusicVolumeControlExpanded: Bool
    let closedHeight: CGFloat
    let islandWidth: CGFloat
    let allowsCompactBaseWidth: Bool
    let idleWidthOverride: CGFloat?

    let spacing: CGFloat = 10

    var baseWidth: CGFloat {
        min(max(islandWidth, allowsCompactBaseWidth ? 160 : 280), 360)
    }

    var closedSize: CGSize {
        CGSize(width: baseWidth, height: closedHeight)
    }

    static let activityInset: CGFloat = 32
    static let activityTimeWidth: CGFloat = 44

    func sizeWithActivity(_ size: CGSize, cutoutWidth: CGFloat) -> CGSize {
        // The timer takes the place of artwork on hover. Keep the hit target fixed.
        let side = Self.activityInset + Self.activityTimeWidth
        return CGSize(width: min(416, max(size.width, cutoutWidth + 2 * side)), height: size.height)
    }

    var idleWidth: CGFloat {
        if let idleWidthOverride {
            return min(max(idleWidthOverride, 120), baseWidth)
        }

        return min(max(baseWidth * 0.58, 160), 210)
    }

    var idleSize: CGSize {
        CGSize(width: idleWidth, height: closedHeight)
    }

    var idleHoverSize: CGSize {
        CGSize(width: idleWidth + 8, height: closedHeight)
    }

    var openedSize: CGSize {
        CGSize(width: baseWidth, height: 132)
    }

    var musicOpenedSize: CGSize {
        CGSize(width: baseWidth, height: isMusicVolumeControlExpanded ? 228 : 190)
    }

    var musicPreviewSize: CGSize {
        CGSize(width: baseWidth, height: 68)
    }

    var focusPreviewSize: CGSize {
        closedSize
    }

    var focusCollapsedSize: CGSize {
        CGSize(width: closedSize.width * 0.5, height: closedHeight)
    }

    var brightnessPreviewSize: CGSize {
        closedSize
    }

    var brightnessCollapsedSize: CGSize {
        CGSize(width: closedSize.width * 0.5, height: closedHeight)
    }

    var volumePreviewSize: CGSize {
        closedSize
    }

    var volumeCollapsedSize: CGSize {
        CGSize(width: closedSize.width * 0.5, height: closedHeight)
    }

    var networkPreviewSize: CGSize {
        musicPreviewSize
    }

    var networkIdleSize: CGSize {
        idleSize
    }

    var networkClosedSize: CGSize {
        closedSize
    }

    var agentPreviewSize: CGSize {
        musicPreviewSize
    }

    var agentCollapsedSize: CGSize {
        CGSize(width: closedSize.width * 0.5, height: closedHeight)
    }

    var chargingSize: CGSize {
        CGSize(width: max(280, baseWidth - 38), height: closedHeight)
    }

    var islandSize: CGSize {
        switch status {
        case .closed:
            return closedSize
        case .opened:
            let panel = isMusicModule ? musicOpenedSize : openedSize
            return CGSize(width: panel.width, height: panel.height + 38)
        case .popping:
            return showChargingPop ? chargingSize : closedSize
        case .musicPreview:
            return musicPreviewSize
        case .focusCollapse:
            return focusCollapsedSize
        case .focusPreview:
            return focusPreviewSize
        case .brightnessCollapse:
            return brightnessCollapsedSize
        case .brightnessPreview:
            return brightnessPreviewSize
        case .volumeCollapse:
            return volumeCollapsedSize
        case .volumePreview:
            return volumePreviewSize
        case .networkIdle:
            return networkIdleSize
        case .networkClosed:
            return networkClosedSize
        case .networkPreview:
            return networkPreviewSize
        case .agentCollapse:
            return agentCollapsedSize
        case .agentPreview:
            return agentPreviewSize
        }
    }

    var cornerRadius: CGFloat {
        switch status {
        case .closed:
            return 8
        case .opened:
            return 32
        case .popping:
            return 10
        case .musicPreview:
            return 24
        case .focusCollapse:
            return 8
        case .focusPreview:
            return 8
        case .brightnessCollapse:
            return 8
        case .brightnessPreview:
            return 8
        case .volumeCollapse:
            return 8
        case .volumePreview:
            return 8
        case .networkIdle:
            return 8
        case .networkClosed:
            return 8
        case .networkPreview:
            return 24
        case .agentCollapse:
            return 8
        case .agentPreview:
            return 24
        }
    }
}

/// Keep the camera edge fixed. The controls clear the shrinking silhouette
/// before the compact artwork and activity indicators return.
enum IslandMotion {
    static let collapseCurve = UnitCurve.bezier(
        startControlPoint: .init(x: 0.32, y: 0.02),
        endControlPoint: .init(x: 0.16, y: 1)
    )
    static let collapse = Animation.timingCurve(collapseCurve, duration: 0.38)

    static let expanded = AnyTransition.asymmetric(
        insertion: .scale(scale: 0.96, anchor: .top).combined(with: .opacity)
            .animation(.easeOut(duration: 0.21).delay(0.06)),
        removal: .scale(scale: 0.94, anchor: .top).combined(with: .offset(y: -14)).combined(with: .opacity)
            .animation(.easeOut(duration: 0.13))
    )

    static let compact = AnyTransition.asymmetric(
        insertion: .opacity.animation(.easeOut(duration: 0.15).delay(0.12)),
        removal: .opacity.animation(.easeOut(duration: 0.10))
    )

    static let toolbar = AnyTransition.asymmetric(
        insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.12)),
        removal: .opacity.animation(.easeOut(duration: 0.09))
    )
}

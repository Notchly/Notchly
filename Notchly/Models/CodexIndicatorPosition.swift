import Foundation
import CoreGraphics

/// Store the fraction of travel available to the panel, so a saved edge or
/// corner stays anchored as the screen, Dock or indicator size changes.
nonisolated struct CodexIndicatorPosition: Codable, Equatable, Sendable {
    let displayID: String
    let x: CGFloat
    let y: CGFloat

    init(displayID: String, origin: CGPoint, visibleFrame: CGRect, size: CGSize) {
        let travel = Self.travel(in: visibleFrame, size: size)
        self.displayID = displayID
        x = travel.width > 0 ? Self.fraction((origin.x - travel.minX) / travel.width) : 0
        y = travel.height > 0 ? Self.fraction((origin.y - travel.minY) / travel.height) : 0
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        displayID = try values.decode(String.self, forKey: .displayID)
        x = Self.fraction(try values.decode(CGFloat.self, forKey: .x))
        y = Self.fraction(try values.decode(CGFloat.self, forKey: .y))
    }

    func origin(in visibleFrame: CGRect, size: CGSize) -> CGPoint {
        let travel = Self.travel(in: visibleFrame, size: size)
        return CGPoint(x: travel.minX + x * travel.width, y: travel.minY + y * travel.height)
    }

    static func clampedOrigin(_ origin: CGPoint, in visibleFrame: CGRect, size: CGSize) -> CGPoint {
        let travel = travel(in: visibleFrame, size: size)
        return CGPoint(
            x: origin.x.isFinite ? min(max(origin.x, travel.minX), travel.maxX) : travel.minX,
            y: origin.y.isFinite ? min(max(origin.y, travel.minY), travel.maxY) : travel.minY
        )
    }

    static func shouldDock(
        pointer: CGPoint, islandTopCenter: CGPoint, islandWidth: CGFloat, closedHeight: CGFloat
    ) -> Bool {
        guard islandWidth.isFinite, islandWidth > 0, closedHeight.isFinite, closedHeight > 0 else { return false }
        let margin: CGFloat = 12
        // AppKit global coordinates increase upward.
        let depth = islandTopCenter.y - pointer.y
        return abs(pointer.x - islandTopCenter.x) <= islandWidth / 2 + margin &&
            depth >= -margin && depth <= closedHeight + margin
    }

    private static func fraction(_ value: CGFloat) -> CGFloat {
        value.isFinite ? min(max(value, 0), 1) : 0
    }

    private static func travel(in frame: CGRect, size: CGSize) -> CGRect {
        guard frame.minX.isFinite, frame.minY.isFinite, frame.maxX.isFinite, frame.maxY.isFinite else {
            return .zero
        }
        return CGRect(
            x: frame.minX, y: frame.minY,
            width: size.width.isFinite ? max(0, frame.width - max(0, size.width)) : 0,
            height: size.height.isFinite ? max(0, frame.height - max(0, size.height)) : 0
        )
    }
}

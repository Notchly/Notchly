import SwiftUI

/// Shared by the file shelf and floating clipboard picker.
struct ShelfMotion {
    static let duration: TimeInterval = 0.20
    let enabled: Bool

    var animation: Animation? {
        enabled ? .easeInOut(duration: Self.duration) : nil
    }

    // Let the outgoing empty state or list disappear before revealing its replacement.
    var contentSwap: AnyTransition {
        guard enabled else { return .identity }
        let half = Self.duration / 2
        let fade = Animation.easeInOut(duration: half)
        return .asymmetric(insertion: .opacity.animation(fade.delay(half)), removal: .opacity.animation(fade))
    }

    // Clip each moving row to the space freed by its neighbors.
    struct Row: Transition {
        let height: CGFloat

        func body(content: Content, phase: TransitionPhase) -> some View {
            content
                // A thumbnail can arrive mid-slide. Keep its origin tied to the row.
                .geometryGroup()
                .opacity(phase.isIdentity ? 1 : 0)
                .frame(height: phase.isIdentity ? height : 0, alignment: .bottom)
                .clipped()
        }
    }
}

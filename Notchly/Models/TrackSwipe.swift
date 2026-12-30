import AppKit

/// Trackpads send a stream of events for each physical gesture, followed by inertia.
/// Wheel mice have no phases, so only those devices need a short time-based guard.
struct TrackSwipe {
    private var consumed = false
    private var lastWheelTime: TimeInterval?

    mutating func accepts(
        dx: CGFloat, dy: CGFloat, phase: NSEvent.Phase, momentum: NSEvent.Phase, timestamp: TimeInterval
    ) -> Bool {
        guard momentum.isEmpty else { return false }
        if phase.contains(.began) { consumed = false }
        if phase.contains(.cancelled) || phase.contains(.ended) {
            consumed = false
            return false
        }
        let horizontal = abs(dx) > abs(dy)
        guard horizontal ? abs(dx) > 14 : dy > 8 && dy > abs(dx) else { return false }
        if phase.isEmpty {
            if let lastWheelTime, timestamp - lastWheelTime < 0.25 { return false }
            lastWheelTime = timestamp
        } else {
            guard !consumed else { return false }
            consumed = true
        }
        return true
    }
}

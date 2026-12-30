import Foundation

/// Keep the player's destination across consecutive alerts, even when the first is replaced.
struct AgentPresentation {
    let event: AgentEvent
    var restoreControls: Bool

    init(event: AgentEvent, status: IslandStatus, hasPlayer: Bool, replacing previous: Self?) {
        self.event = event
        restoreControls = hasPlayer && (previous?.restoreControls ?? (status == .opened))
    }

    func playerDestination(available: Bool) -> IslandStatus? {
        guard available else { return nil }
        return restoreControls ? .opened : .closed
    }

    func remainingDuration(at now: Date = Date()) -> TimeInterval {
        guard event.kind == .completed else { return 0 }
        return min(event.ttl, max(0, event.ttl - now.timeIntervalSince(event.createdAt)))
    }
}

import Foundation

nonisolated enum PlaybackCommand {
    case toggle, previous, next, open

    enum Refresh: Equatable {
        case keepDisplayed, useLatest, changedPlayer
    }

    func refresh(displayedID: String, freshID: String, active: Bool, sameTrack: Bool) -> Refresh {
        guard !freshID.isEmpty else { return .keepDisplayed }
        if freshID == displayedID { return .useLatest }
        guard active else { return .keepDisplayed }
        return sameTrack || self == .open ? .useLatest : .changedPlayer
    }

    enum Route: Equatable {
        case activate, direct, system, unavailable
    }

    func route(bundleID: String, freshID: String, musicEnabled: Bool, spotifyEnabled: Bool) -> Route {
        guard !bundleID.isEmpty else { return .unavailable }
        if self == .open { return .activate }
        if (bundleID == "com.apple.Music" && musicEnabled) || (bundleID == "com.spotify.client" && spotifyEnabled) {
            return .direct
        }
        return freshID == bundleID ? .system : .unavailable
    }

    func canSkipDirectly(bundleID: String, musicEnabled: Bool, spotifyEnabled: Bool) -> Bool {
        (self == .next || self == .previous) &&
            route(bundleID: bundleID, freshID: "", musicEnabled: musicEnabled, spotifyEnabled: spotifyEnabled) == .direct
    }

    private var eventID: AEEventID {
        switch self {
        case .toggle: 0x506C5073
        case .previous: 0x50726576
        case .next: 0x4E657874
        case .open: preconditionFailure("Open is handled by NSRunningApplication")
        }
    }

    func sendDirectly(to pid: pid_t, isMusic: Bool) async throws {
        try await Task.detached(priority: .userInitiated) {
            let event = NSAppleEventDescriptor(
                eventClass: isMusic ? 0x686F6F6B : 0x73706679,
                eventID: self.eventID,
                targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                returnID: -1,
                transactionID: 0
            )
            let reply = try event.sendEvent(options: .waitForReply, timeout: 2)
            if let error = reply.paramDescriptor(forKeyword: 0x6572726E), error.int32Value != 0 {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(error.int32Value))
            }
        }.value
    }
}

/// Keep rapid commands bound to the player the user was looking at.
struct PlaybackQueue {
    private var entries: [(command: PlaybackCommand, player: String)] = []
    var isEmpty: Bool { entries.isEmpty }

    mutating func append(_ command: PlaybackCommand, player: String) -> Bool {
        guard entries.count < 12 else { return false }
        entries.append((command, player))
        return true
    }

    mutating func take(for player: String) -> PlaybackCommand? {
        while let first = entries.first {
            entries.removeFirst()
            if first.player == player { return first.command }
        }
        return nil
    }
}

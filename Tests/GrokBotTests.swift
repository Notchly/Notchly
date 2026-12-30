import Foundation

@MainActor
func testGrokBotNotifications() {
    typealias Filter = GrokBotBannerFilter
    for role in ["AXNotificationCenterBanner", "AXNotificationCenterAlert", "AXNotificationCenterAlertStack"] {
        precondition(Filter.isBanner(role))
    }
    for role in ["AXNotificationCenterNotification", "AXNotificationListItems", "AXSystemDialog", "AXGroup"] {
        precondition(!Filter.isBanner(role))
    }
    precondition(!Filter.isBanner(nil))
    for header in ["Grok Bot", "  GROK BOT\n", "GrokBot"] {
        precondition(Filter.isGrokHeader(identifier: "header", value: header))
    }
    for other in ["Grok", "Grok Build", "Grok Bot news", "From Grok Bot", ""] {
        precondition(!Filter.isGrokHeader(identifier: "header", value: other))
    }
    func forbiddenRead() -> String { preconditionFailure("Notification contents must not be read") }
    for field in ["title", "subtitle", "body", "other"] {
        precondition(!Filter.isGrokHeader(identifier: field, value: forbiddenRead()))
    }
    precondition(!Filter.isGrokHeader(identifier: nil, value: forbiddenRead()))

    var filter = Filter()
    let id = Filter.ID.banner(UUID(uuidString: "48A8AFD7-85A9-45AB-B280-73C2FA3D069A")!)
    precondition(filter.insert(id))
    precondition(!filter.insert(id))
    for index in 0..<64 {
        precondition(filter.insert(.header(UInt(index))))
        precondition(!filter.insert(.header(UInt(index))))
    }
    precondition(filter.insert(id)) // Only the most recent 64 opaque IDs are retained.
    let monitor = GrokBotNotificationMonitor { preconditionFailure("No monitoring before opt-in") }
    precondition(!monitor.isObserving)
    monitor.stop()
    precondition(!monitor.isObserving)
    let defaults = UserDefaults.standard
    let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
    defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
    for enabled in [false, true] {
        defaults.setVolatileDomain(["showGrokBotNotifications": enabled], forName: UserDefaults.argumentDomain)
        let manager = AgentEventManager(settingsManager: SettingsManager())
        defer { manager.stop() }
        manager.receiveGrokBotNotification()
        precondition(manager.dashboard.active.isEmpty && manager.dashboard.usage.completed == 0)
        precondition(manager.dashboard.recent.count == (enabled ? 1 : 0))
        if enabled {
            precondition(manager.currentEvent?.kind == .notification && manager.currentEvent?.sourceLabel == "Grok Bot")
            precondition(manager.currentEvent?.message == nil && manager.currentEvent?.sessionID == "")
            manager.publish(source: "claude", kind: .accessRequest)
            manager.receiveGrokBotNotification()
            precondition(manager.currentEvent?.kind == .accessRequest)
        } else {
            precondition(manager.currentEvent == nil)
        }
    }
    print("Grok Bot banner filtering, privacy, deduplication and opt-in checks passed.")
}

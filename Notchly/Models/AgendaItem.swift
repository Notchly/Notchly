import Foundation

/// Only the display fields leave the EventKit reader. Titles and links never go to disk.
nonisolated struct AgendaItem: Identifiable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let meeting: URL?

    static func upcoming(_ items: [AgendaItem], now: Date, until: Date) -> [AgendaItem] {
        items.filter { $0.end > now && $0.start < until }
            .sorted { lhs, rhs in
                if lhs.allDay != rhs.allDay { return !lhs.allDay }
                if lhs.start != rhs.start { return lhs.start < rhs.start }
                return lhs.id < rhs.id
            }
    }

    /// Invites can come from anyone. Only offer Join for recognized HTTPS conferencing URLs.
    static func meetingLink(url: URL?, location: String?, notes: String?) -> URL? {
        if let url, isMeeting(url) { return url }
        guard let detector else { return nil }
        for field in [location, notes].compactMap({ $0 }) {
            let text = String(field.prefix(8192))
            let range = NSRange(text.startIndex..., in: text)
            for match in detector.matches(in: text, range: range) {
                if let url = match.url, isMeeting(url) { return url }
            }
        }
        return nil
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func isMeeting(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        let path = url.path.lowercased()
        switch host {
        case "meet.google.com":
            return path.range(of: "^/[a-z]{3}-[a-z]{4}-[a-z]{3}/?$", options: .regularExpression) != nil
        case "teams.microsoft.com", "teams.cloud.microsoft", "teams.live.com":
            return path.hasPrefix("/l/meetup-join/") || path.hasPrefix("/meet/")
        default:
            if host == "zoom.us" || host == "zoom.com" || host.hasSuffix(".zoom.us") || host.hasSuffix(".zoom.com") {
                return path.hasPrefix("/j/") || path.hasPrefix("/my/")
            }
            if host.hasSuffix(".webex.com") {
                return path.hasPrefix("/meet/") || path.hasPrefix("/join/") || path.hasSuffix("/j.php")
            }
            return false
        }
    }
}

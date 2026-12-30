import Foundation

func testFocusAgenda() {
    testCountdown()
    testPomodoro()
    testAgendaOrdering()
    testMeetingLinks()
    print("Timer, Pomodoro, upcoming events and meeting link checks passed.")
}

private func testCountdown() {
    let now = Date(timeIntervalSinceReferenceDate: 700_000_000)
    var timer = FocusTimer()
    timer.apply(.configure(minutes: Int.max), at: now)
    precondition(timer.duration == 180 * 60)
    timer.apply(.configure(minutes: -1), at: now)
    precondition(timer.displayTime(at: now) == "01:00")
    timer.apply(.start, at: now)
    timer.apply(.pomodoro, at: now)
    precondition(timer.phase == .countdown)
    timer.apply(.pause, at: now.addingTimeInterval(10.5))
    precondition(timer.displayTime(at: now.addingTimeInterval(600)) == "00:50")
    timer.apply(.start, at: now.addingTimeInterval(100))
    precondition(timer.deadline == now.addingTimeInterval(149.5))
    let copy = try? JSONDecoder().decode(FocusTimer.self, from: JSONEncoder().encode(timer))
    precondition(copy == timer)
    timer.reconcile(at: now.addingTimeInterval(149))
    precondition(timer.displayTime(at: now.addingTimeInterval(149)) == "00:01")
    timer.reconcile(at: now.addingTimeInterval(900))
    precondition(timer.state == .finished)
    timer.apply(.start, at: now)
    precondition(timer.deadline == now.addingTimeInterval(60))
    timer.apply(.reset, at: now)
    timer.reconcile(at: now.addingTimeInterval(61))
    precondition(timer.state == .idle && timer.minutes == 1)
}

private func testPomodoro() {
    var now = Date(timeIntervalSinceReferenceDate: 700_000_000)
    var timer = FocusTimer()
    timer.apply(.pomodoro, at: now)
    for round in 1...4 {
        timer.apply(.start, at: now)
        precondition(timer.round == round && timer.phase == .focus && timer.duration == 25 * 60)
        now.addTimeInterval(25 * 60)
        timer.reconcile(at: now)
        precondition(timer.state == .finished)
        timer.apply(.start, at: now)
        precondition(timer.phase == (round == 4 ? .longBreak : .shortBreak))
        precondition(timer.duration == (round == 4 ? 15 : 5) * 60)
        now.addTimeInterval(timer.duration)
        timer.reconcile(at: now)
    }
    timer.apply(.start, at: now)
    precondition(timer.round == 1 && timer.phase == .focus)
    timer.apply(.pause, at: now.addingTimeInterval(timer.duration))
    precondition(timer.state == .finished)
    timer.apply(.reset, at: now)
    precondition(timer.state == .idle && timer.phase == .focus)
}

private func testAgendaOrdering() {
    let now = Date(timeIntervalSinceReferenceDate: 700_000_000)
    func event(_ id: String, _ start: TimeInterval, _ end: TimeInterval, allDay: Bool = false) -> AgendaItem {
        AgendaItem(id: id, title: id, start: now.addingTimeInterval(start), end: now.addingTimeInterval(end),
                   allDay: allDay, meeting: nil)
    }
    let items = [
        event("holiday", -100, 1000, allDay: true), event("future", 100, 150), event("ended", -20, 0),
        event("later", 50, 60), event("ongoing", -10, 5), event("next", 0, 15)
    ]
    let upcoming = AgendaItem.upcoming(items, now: now, until: now.addingTimeInterval(100))
    precondition(upcoming.map(\.id) == ["ongoing", "next", "later", "holiday"])
}

private func testMeetingLinks() {
    let meet = "https://meet.google.com/abc-defg-hij"
    let zoom = "https://team.zoom.us/j/1234?pwd=ABCD"
    let teams = "https://teams.microsoft.com/l/meetup-join/example"
    precondition(AgendaItem.meetingLink(url: URL(string: meet), location: zoom, notes: teams)?.absoluteString == meet)
    precondition(AgendaItem.meetingLink(url: nil, location: "Call \(zoom)", notes: teams)?.absoluteString == zoom)
    precondition(AgendaItem.meetingLink(url: nil, location: "Office", notes: "Join \(teams)")?.absoluteString == teams)
    for text in [
        "file:///tmp/meeting", "https://zoom.us.attacker.example/j/123", "https://attackerzoom.us/j/123",
        "https://evil@zoom.us/j/123", "http://zoom.us/j/123", "https://meet.google.com/login",
        "https://evil.example/?url=zoom.us/j/123", "https://teams.microsoft.com:8443/meet/123"
    ] {
        precondition(AgendaItem.meetingLink(url: URL(string: text), location: nil, notes: nil) == nil)
    }
}

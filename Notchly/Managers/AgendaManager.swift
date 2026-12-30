import AppKit
import Combine
import EventKit

/// The panel owns the observation lifetime. Closing it releases the event list and cancels refreshes.
@MainActor
final class AgendaManager: ObservableObject {
    enum Status {
        case connect, requesting, denied, unavailable, loading
        case ready([AgendaItem])
    }

    @Published private(set) var status = Status.connect
    private let reader = AgendaReader()
    private var refreshTask: Task<Void, Never>?
    private var changes: AnyCancellable?
    private var requesting = false

    func open() {
        let center = NotificationCenter.default
        changes = Publishers.MergeMany(
            center.publisher(for: .EKEventStoreChanged),
            center.publisher(for: .NSSystemClockDidChange),
            center.publisher(for: .NSSystemTimeZoneDidChange),
            center.publisher(for: NSApplication.didBecomeActiveNotification),
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
        )
        .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
        .sink { [weak self] _ in self?.refresh() }
        refresh()
    }

    func close() {
        changes = nil
        refreshTask?.cancel()
        refreshTask = nil
        status = .connect
    }

    func connect() {
        guard !requesting, changes != nil else { return }
        requesting = true
        status = .requesting
        Task { [weak self, reader] in
            let granted = try? await reader.requestAccess()
            guard let self else { return }
            requesting = false
            guard changes != nil else { return }
            switch granted {
            case true: refresh()
            case false: status = .denied
            case nil: status = .unavailable
            }
        }
    }

    func openCalendar() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func refresh() {
        guard changes != nil else { return }
        guard !requesting else {
            status = .requesting
            return
        }
        refreshTask?.cancel()
        switch EKEventStore.authorizationStatus(for: .event) {
        case .notDetermined, .writeOnly:
            status = .connect
        case .restricted, .denied:
            status = .denied
        case .fullAccess:
            switch status {
            case .ready: break
            default: status = .loading
            }
            refreshTask = Task { [weak self, reader] in
                let now = Date()
                let calendar = Calendar.current
                let today = calendar.startOfDay(for: now)
                guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
                      let until = calendar.date(byAdding: .day, value: 2, to: today) else {
                    self?.status = .unavailable
                    return
                }
                let items = await reader.events(from: now, until: until)
                guard !Task.isCancelled else { return }
                guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
                    self?.status = .denied
                    return
                }
                self?.status = .ready(items)
                let boundary = items.flatMap { [$0.start, $0.end] }.filter { $0 > now }.min() ?? tomorrow
                let delay = max(0, min(tomorrow, boundary).timeIntervalSinceNow)
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        @unknown default:
            status = .unavailable
        }
    }
}

/// Keep synchronous event queries, link detection and the store itself off the main actor.
private actor AgendaReader {
    private lazy var store = EKEventStore()

    func requestAccess() async throws -> Bool {
        try await store.requestFullAccessToEvents()
    }

    func events(from now: Date, until: Date) -> [AgendaItem] {
        guard !Task.isCancelled else { return [] }
        let predicate = store.predicateForEvents(withStart: now, end: until, calendars: nil)
        let items = store.events(matching: predicate).compactMap { event -> AgendaItem? in
            guard !Task.isCancelled, event.status != .canceled,
                  event.attendees?.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) != true,
                  let start = event.startDate, let end = event.endDate else { return nil }
            let title = event.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return AgendaItem(
                id: "\(event.calendarItemIdentifier)-\(start.timeIntervalSinceReferenceDate)",
                title: title.isEmpty ? "Untitled event" : title,
                start: start,
                end: end,
                allDay: event.isAllDay,
                meeting: AgendaItem.meetingLink(url: event.url, location: event.location, notes: event.notes)
            )
        }
        return AgendaItem.upcoming(items, now: now, until: until)
    }
}

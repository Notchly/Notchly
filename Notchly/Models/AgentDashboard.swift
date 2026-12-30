import Combine
import Foundation

/// This object is observed only by the open panel. Frequent hook updates never
/// invalidate the island, and no prompt, message or title enters the history.
@MainActor
final class AgentDashboard: ObservableObject {
    static let sessionLimit = 64

    struct Session: Identifiable {
        let id: UUID
        let source: String
        let label: String
        let sessionID: String
        let turnID: String
        let startedAt: Date?
        var status: AgentEventKind
        var endedAt: Date?

        init(_ event: AgentEvent) {
            id = event.id
            source = event.source.lowercased()
            label = event.sourceLabel
            sessionID = event.sessionID
            turnID = event.turnID
            startedAt = event.kind == .started ? event.createdAt : nil
            status = event.kind
        }

        var runtime: TimeInterval? {
            guard let startedAt, let endedAt else { return nil }
            return max(0, endedAt.timeIntervalSince(startedAt))
        }
    }

    struct Usage {
        var completed = 0
        var failed = 0
        var cancelled = 0
        var runtime: TimeInterval = 0
    }

    @Published private(set) var active: [Session] = []
    @Published private(set) var recent: [Session] = []
    @Published private(set) var usage = Usage()

    func reset() {
        active = []
        recent = []
        usage = Usage()
    }

    func clearCodexApprovals() {
        active.removeAll { $0.source == "codex" && $0.status == .accessRequest && $0.startedAt == nil }
        for index in active.indices where active[index].source == "codex" && active[index].status == .accessRequest {
            active[index].status = .progress
        }
    }

    func receive(_ event: AgentEvent, pendingStart: AgentEvent? = nil) {
        let source = event.source.lowercased()
        let index = active.firstIndex { $0.source == source && $0.sessionID == event.sessionID }
        let existing = index.map { active[$0] }
        // A session can send a late stop after its next turn already started.
        if let existing, event.kind != .started, !existing.turnID.isEmpty,
           !event.turnID.isEmpty, existing.turnID != event.turnID { return }

        switch event.kind {
        case .notification:
            var notice = Session(event)
            notice.endedAt = event.createdAt
            recent.insert(notice, at: 0)
            if recent.count > 24 { recent.removeLast() }
        case .started:
            if let index, !event.turnID.isEmpty, existing?.turnID == event.turnID, existing?.startedAt != nil {
                // Codex can send PreModelRequest many times during one turn.
                if existing?.status == .accessRequest || existing?.status == .waiting {
                    active[index].status = .progress
                }
                return
            }
            if let index { active.remove(at: index) }
            insert(Session(event))
        case .progress, .accessRequest, .waiting:
            if let index {
                if existing?.status != event.kind { active[index].status = event.kind }
            } else if event.kind != .progress {
                // Claude's idle_prompt is a reminder sent after a reply. It
                // can still show an alert without reviving a completed task.
                if source == "claude" && event.kind == .waiting { return }
                insert(Session(event))
            }
        case .clear:
            if let index { active.remove(at: index) }
        case .completed, .failed, .cancelled:
            if index == nil, recent.contains(where: {
                guard $0.source == source, $0.sessionID == event.sessionID else { return false }
                if !event.turnID.isEmpty { return event.turnID == $0.turnID }
                // Older hooks lack turn IDs. Coalesce only immediate repeats.
                return $0.status == event.kind && event.createdAt.timeIntervalSince($0.endedAt ?? .distantPast) < 3
            }) { return }
            var finished = existing ?? Session(pendingStart ?? event)
            if let index { active.remove(at: index) }
            finished.status = event.kind
            finished.endedAt = event.createdAt
            recent.insert(finished, at: 0)
            if recent.count > 24 { recent.removeLast() }
            if event.kind == .completed { usage.completed += 1 }
            if event.kind == .failed { usage.failed += 1 }
            if event.kind == .cancelled { usage.cancelled += 1 }
            if let runtime = finished.runtime { usage.runtime += runtime }
        }
    }

    private func insert(_ session: Session) {
        active.insert(session, at: 0)
        // Bound memory if a source exits without ever sending its stop event.
        if active.count > Self.sessionLimit { active.removeLast() }
    }
}

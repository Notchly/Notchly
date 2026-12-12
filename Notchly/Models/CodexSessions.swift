import Foundation

struct CodexSessions: Equatable {
    private struct Session: Equatable {
        let turnID: String
        let startedAt: Date
        var approval: AgentEvent?
    }

    private var sessions: [String: Session] = [:]

    var count: Int { sessions.count }
    var oldestStart: Date? { sessions.values.map(\.startedAt).min() }
    var pendingApproval: AgentEvent? {
        sessions.values.compactMap(\.approval).min { $0.createdAt < $1.createdAt }
    }

    mutating func receive(_ event: AgentEvent) -> Bool {
        let id = event.sessionID
        let existing = sessions[id]
        let sameTurn = existing?.turnID == event.turnID || event.turnID.isEmpty || existing?.turnID == ""
        guard event.kind == .started || existing == nil || sameTurn else { return false }

        switch event.kind {
        case .started:
            if existing == nil || !sameTurn || event.turnID.isEmpty {
                sessions[id] = Session(turnID: event.turnID, startedAt: event.createdAt)
            }
        case .progress:
            guard existing != nil else { return false }
            sessions[id]?.approval = nil
        case .accessRequest:
            var session = existing ?? Session(turnID: event.turnID, startedAt: event.createdAt)
            if session.approval == nil { session.approval = event }
            sessions[id] = session
        case .clear, .completed, .failed, .cancelled:
            sessions[id] = nil
        case .waiting:
            break
        }
        return true
    }
}

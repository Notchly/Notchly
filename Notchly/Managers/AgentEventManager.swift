//
//  AgentEventManager.swift
//  Notchly
//
//  Created by n0xbyte on 29.05.2026.
//

import Foundation
import Combine
import AppKit
import Darwin

nonisolated enum AgentEventKind: String, Decodable, Sendable {
    case notification
    case accessRequest = "access_request"
    case clear
    case waiting
    case completed
    case failed
    case started
    case progress
    case cancelled
}

struct AgentEvent: Identifiable, Equatable {
    let id: UUID
    let source: String
    let kind: AgentEventKind
    let title: String
    let message: String?
    let ttl: TimeInterval
    let createdAt: Date
    var sessionID: String = ""
    var turnID: String = ""

    var sourceLabel: String {
        switch source.lowercased() {
        case "grokbot":
            return "Grok Bot"
        case "codex":
            return "Codex"
        case "claude":
            return "Claude Code"
        case "cursor":
            return "Cursor"
        default:
            return source
        }
    }
}

nonisolated private struct AgentEventPayload: Decodable, Sendable {
    let source: String?
    let type: AgentEventKind?
    let title: String?
    let message: String?
    let ttl: TimeInterval?
    let sessionID: String?
    let turnID: String?

    static func decodeLines(_ data: Data) -> [Self] {
        let decoder = JSONDecoder()
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(Self.self, from: $0) }
    }
}

/// One reader per watch session. Keep disk access and JSON parsing off the UI thread.
private actor AgentEventLog {
    private let url: URL
    private var inode: ino_t
    private var offset: UInt64
    private var skippingOversizedLine = false
    private var lastCompaction: Date?
    private let batchSize = 64 * 1024
    private let maxBytes = 512 * 1024
    private let maxLines = 1200

    init(url: URL) {
        self.url = url
        // Capture the starting point before returning from start() so new writes aren't skipped.
        var info = stat()
        _ = stat(url.path, &info)
        inode = info.st_ino
        offset = UInt64(info.st_size)
    }

    func readBatch() async throws -> (events: [AgentEventPayload], more: Bool) {
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw CocoaError(.fileReadUnknown) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            throw CocoaError(.fileReadUnknown)
        }
        let size = UInt64(info.st_size)
        if inode != info.st_ino || size < offset {
            inode = info.st_ino
            offset = 0
            skippingOversizedLine = false
        }

        if offset == size {
            return (await compactAndDrain(handle), false)
        }

        try handle.seek(toOffset: offset)
        guard let data = try handle.read(upToCount: batchSize) else { return ([], false) }
        // Re-read an incomplete last record on the next append. Never keep an unbounded line.
        guard let end = data.lastIndex(of: 0x0A) else {
            guard data.count == batchSize else { return ([], false) }
            skippingOversizedLine = true
            offset += UInt64(data.count)
            return ([], offset < size)
        }

        let records = data[...end]
        offset += UInt64(records.count)
        let complete = skippingOversizedLine ? records.drop(while: { $0 != 0x0A }) : records
        skippingOversizedLine = false
        var events = AgentEventPayload.decodeLines(complete)
        if offset == size {
            events += await compactAndDrain(handle)
            return (events, false)
        }
        return (events, data.count == batchSize && offset < size)
    }

    private func compactAndDrain(_ handle: FileHandle) async -> [AgentEventPayload] {
        let previousInode = inode
        let previousEnd = offset
        try? compactIfNeeded(handle)
        guard inode != previousInode else { return [] }

        // A hook can open the old file just before rename and flush just after.
        // Briefly keep that descriptor alive and drain it before the new file.
        // Writers suspended beyond this grace period may still miss the handoff.
        try? await Task.sleep(for: .milliseconds(100))
        guard !Task.isCancelled,
              (try? handle.seek(toOffset: previousEnd)) != nil,
              let tail = try? handle.read(upToCount: batchSize),
              let end = tail.lastIndex(of: 0x0A) else { return [] }
        return AgentEventPayload.decodeLines(tail[...end])
    }

    private func compactIfNeeded(_ handle: FileHandle) throws {
        if let lastCompaction {
            guard offset > maxBytes, Date().timeIntervalSince(lastCompaction) >= 30 else { return }
        }
        lastCompaction = Date()
        // Scan only the bounded tail, even when hooks ran for a long time without the app.
        let start = offset - min(offset, UInt64(maxBytes))
        try handle.seek(toOffset: start)
        guard let tail = try handle.read(upToCount: maxBytes),
              tail.count == offset - start, tail.last == 0x0A else { return }
        var first = tail.startIndex
        var count = 0
        for index in tail.indices.reversed() where tail[index] == 0x0A {
            count += 1
            if count > maxLines {
                first = index + 1
                break
            }
        }
        if first == tail.startIndex, start > 0, let newline = tail.firstIndex(of: 0x0A) {
            first = newline + 1
        }
        guard first > tail.startIndex, !Task.isCancelled else { return }
        let kept = tail[first...]
        let temporary = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try kept.write(to: temporary, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        // Check for new writes after staging the replacement, just before the atomic rename.
        var old = stat()
        var new = stat()
        guard !Task.isCancelled, stat(temporary.path, &new) == 0, stat(url.path, &old) == 0,
              old.st_ino == inode, old.st_size == offset, rename(temporary.path, url.path) == 0 else { return }
        // Our own replacement contains records we already consumed. External replacements start at zero.
        inode = new.st_ino
        offset = UInt64(kept.count)
    }
}

@MainActor
final class AgentEventManager: ObservableObject {
    @Published private(set) var currentEvent: AgentEvent?
    @Published private(set) var eventID = 0
    @Published private(set) var codexSessions = CodexSessions()
    let dashboard = AgentDashboard()

    private let settingsManager: SettingsManager
    private let eventsFileURL: URL
    private var fileEventSource: DispatchSourceFileSystemObject?
    private var fallbackWatchTask: Task<Void, Never>?
    private var clearTask: Task<Void, Never>?
    private var log: AgentEventLog?
    private var readTask: Task<Void, Never>?
    private var readRequested = false
    private var lastShownEventKey: String?
    private var lastShownEventDate: Date?
    private var approvalPreference: AnyCancellable?
    private var pendingChecks: [String: (turn: String, task: Task<Void, Never>)] = [:]
    private var pendingCodexStarts: [String: AgentEvent] = [:]

    init(settingsManager: SettingsManager, eventsFileURL: URL? = nil) {
        self.settingsManager = settingsManager
        self.eventsFileURL = eventsFileURL ?? Self.eventsFileURL
        approvalPreference = settingsManager.$showManualCodexApprovals
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] enabled in
                guard !enabled, let self else { return }
                self.cancelPendingChecks()
                self.codexSessions.clearApprovals()
                self.dashboard.clearCodexApprovals()
                if self.currentEvent?.kind == .accessRequest {
                    self.clearCurrentEvent(for: "codex")
                }
            }
    }

    func publish(
        source: String,
        kind: AgentEventKind,
        title: String? = nil,
        message: String? = nil,
        ttl: TimeInterval? = nil
    ) {
        let normalizedSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isAllowedSource(normalizedSource) else {
            debugLog("ignored unsupported source=\(normalizedSource)")
            return
        }
        let normalizedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)

        let resolvedTitle: String
        if let normalizedTitle, !normalizedTitle.isEmpty {
            resolvedTitle = normalizedTitle
        } else {
            resolvedTitle = defaultTitle(for: kind, source: normalizedSource)
        }

        let event = AgentEvent(
            id: UUID(),
            source: normalizedSource,
            kind: kind,
            title: resolvedTitle,
            message: message?.trimmingCharacters(in: .whitespacesAndNewlines),
            ttl: resolvedTTL(for: kind, source: normalizedSource, payloadTTL: ttl),
            createdAt: Date()
        )

        showEvent(event)
    }

    func receiveGrokBotNotification() {
        guard settingsManager.showGrokBotNotifications else { return }
        let event = AgentEvent(
            id: UUID(), source: "grokbot", kind: .notification, title: "New activity in Grok Bot",
            message: nil, ttl: settingsManager.codexCompletedAlertDuration, createdAt: Date()
        )
        dashboard.receive(event)
        // An informational banner must not displace a request for user input.
        guard currentEvent?.kind != .accessRequest, currentEvent?.kind != .waiting else { return }
        present(event)
    }

    func start() {
        guard log == nil else { return }
        log = AgentEventLog(url: eventsFileURL)
        startFileWatcher()
    }

    func stop() {
        stopFileWatcher()
        cancelPendingChecks()
        pendingCodexStarts.removeAll()
        log = nil
        readTask?.cancel()
        readTask = nil
        readRequested = false
        fallbackWatchTask?.cancel()
        fallbackWatchTask = nil
        clearTask?.cancel()
        clearTask = nil
        codexSessions = CodexSessions()
        dashboard.reset()
        lastShownEventKey = nil
        lastShownEventDate = nil
        if currentEvent != nil {
            currentEvent = nil
            eventID += 1
        }
    }

    private func startFileWatcher() {
        guard fileEventSource == nil, log != nil else { return }

        try? FileManager.default.createDirectory(
            at: eventsFileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let descriptor = open(eventsFileURL.path, O_RDONLY | O_CREAT | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            startFallbackWatcher()
            return
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .extend, .delete, .rename, .revoke],
            queue: .main
        )
        source.setRegistrationHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.readPendingEvents()
            }
        }
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.handleFileSystemEvent()
            }
        }
        source.setCancelHandler {
            close(descriptor)
        }

        fileEventSource = source
        source.resume()
    }

    private func stopFileWatcher() {
        fileEventSource?.cancel()
        fileEventSource = nil
    }

    private func handleFileSystemEvent() {
        guard let fileEventSource else { return }
        let replacementEvents: DispatchSource.FileSystemEvent = [.delete, .rename, .revoke]
        if fileEventSource.data.intersection(replacementEvents).isEmpty {
            readPendingEvents()
        } else {
            stopFileWatcher()
            startFileWatcher()
        }
    }

    private func startFallbackWatcher() {
        guard fallbackWatchTask == nil else { return }

        fallbackWatchTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            self.fallbackWatchTask = nil
            self.startFileWatcher()
        }
    }

    private func readPendingEvents() {
        guard let log else { return }
        readRequested = true
        guard readTask == nil else { return }
        readTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            while let self, self.readRequested {
                self.readRequested = false
                do {
                    let batch = try await log.readBatch()
                    guard !Task.isCancelled else { return }
                    self.receive(batch.events)
                    if batch.more { self.readRequested = true }
                } catch {
                    guard !Task.isCancelled else { return }
                    self.stopFileWatcher()
                    self.startFallbackWatcher()
                    break
                }
            }
            self?.readTask = nil
        }
    }

    func decodeEvents(from data: Data) {
        receive(AgentEventPayload.decodeLines(data))
    }

    private func receive(_ payloads: [AgentEventPayload]) {
        for payload in payloads {
            guard let event = makeEvent(from: payload) else { continue }
            if event.source.lowercased() == "codex" {
                receiveCodexEvent(event)
            } else {
                showEvent(event)
            }
        }
    }

    private func receiveCodexEvent(_ event: AgentEvent) {
        let session = event.sessionID
        // PermissionRequest precedes automatic review. A silent check must
        // neither open an approval alert nor confirm a pending session.
        if event.kind == .accessRequest && !settingsManager.showManualCodexApprovals { return }

        if (event.kind == .started || event.kind == .accessRequest), !session.isEmpty, !event.turnID.isEmpty,
           dashboard.recent.contains(where: {
               $0.source == "codex" && $0.sessionID == session && $0.turnID == event.turnID &&
               ($0.status == .completed || $0.status == .cancelled)
           }) {
            // A late model request must not revive a finished turn or dismiss a newer approval.
            return
        }

        var pendingStart: AgentEvent?
        if let pending = pendingCodexStarts[session] {
            let sameTurn = event.turnID.isEmpty || event.turnID == pending.turnID
            if event.kind == .started && sameTurn { return }
            guard sameTurn || event.kind == .started else { return }
            pendingCodexStarts[session] = nil
            switch event.kind {
            case .cancelled, .clear:
                return
            case .started:
                break // A new turn in the same conversation starts normally.
            case .completed, .failed:
                // Record duration directly, without publishing an active row.
                pendingStart = pending
            case .progress, .accessRequest, .waiting, .notification:
                showEvent(pending)
            }
        } else if shouldDeferCodexStart(event) {
            // Bound memory if a session never sends another event.
            if pendingCodexStarts.count >= AgentDashboard.sessionLimit,
               let oldest = pendingCodexStarts.min(by: { $0.value.createdAt < $1.value.createdAt }) {
                pendingCodexStarts[oldest.key] = nil
            }
            pendingCodexStarts[session] = event
            return
        }

        if event.kind == .accessRequest {
            scheduleApproval(event)
            return
        }
        if let check = pendingChecks[session],
           event.kind == .started || check.turn.isEmpty || event.turnID.isEmpty || check.turn == event.turnID {
            pendingChecks.removeValue(forKey: session)?.task.cancel()
        }
        showEvent(event, pendingStart: pendingStart)
    }

    // After a reply Codex can open a separate session, send two starts, then
    // interrupt it several seconds later. Elapsed time alone never confirms work.
    private func shouldDeferCodexStart(_ event: AgentEvent) -> Bool {
        let session = event.sessionID
        guard event.kind == .started, !session.isEmpty, !event.turnID.isEmpty,
              !dashboard.active.contains(where: { $0.source == "codex" && $0.sessionID == session }),
              !dashboard.recent.contains(where: { $0.source == "codex" && $0.sessionID == session }),
              let completion = dashboard.recent.first(where: { $0.source == "codex" && $0.status == .completed }),
              let endedAt = completion.endedAt else { return false }
        return (0...2).contains(event.createdAt.timeIntervalSince(endedAt))
    }

    private func scheduleApproval(_ event: AgentEvent) {
        let session = event.sessionID
        guard pendingChecks[session]?.turn != event.turnID else { return }
        pendingChecks[session]?.task.cancel()
        let task = Task { [weak self] in
            // Silently discard checks that resolve before the user could act on them.
            try? await Task.sleep(for: .milliseconds(750))
            guard !Task.isCancelled, let self else { return }
            self.pendingChecks[session] = nil
            self.showEvent(event)
        }
        pendingChecks[session] = (event.turnID, task)
    }

    private func cancelPendingChecks() {
        for check in pendingChecks.values { check.task.cancel() }
        pendingChecks.removeAll()
    }

    private func makeEvent(from payload: AgentEventPayload) -> AgentEvent? {
        let kind = payload.type ?? .completed
        guard kind != .notification else { return nil }
        let title = payload.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = payload.message?.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = payload.source?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard isAllowedSource(source) else {
            debugLog("ignored unsupported source=\(source)")
            return nil
        }
        let ttl = resolvedTTL(for: kind, source: source, payloadTTL: payload.ttl)
        let normalizedTitle = title?.isEmpty == false ? title : defaultTitle(for: kind, source: source)

        return AgentEvent(
            id: UUID(),
            source: source,
            kind: kind,
            title: normalizedTitle ?? defaultTitle(for: kind, source: source),
            message: message?.isEmpty == false ? message : nil,
            ttl: ttl,
            createdAt: Date(),
            sessionID: payload.sessionID ?? "",
            turnID: payload.turnID ?? ""
        )
    }

    private func showEvent(_ event: AgentEvent, pendingStart: AgentEvent? = nil) {
        if event.source.lowercased() == "codex" {
            var sessions = codexSessions
            guard sessions.receive(event) else { return }
            if sessions != codexSessions { codexSessions = sessions }
            dashboard.receive(event, pendingStart: pendingStart)

            if let approval = sessions.pendingApproval {
                if currentEvent?.id != approval.id { present(approval) }
                return
            }
            if event.kind == .started || event.kind == .progress || event.kind == .clear {
                if let currentEvent, currentEvent.sessionID == event.sessionID,
                   currentEvent.kind == .accessRequest || event.kind != .progress {
                    clearCurrentEvent(for: event.source)
                }
                return
            }
        } else {
            dashboard.receive(event)
            // Running updates are silent. One terminal must never dismiss a
            // different session's pending prompt from the same app.
            if event.kind == .started || event.kind == .progress || event.kind == .clear {
                if let currentEvent, currentEvent.sessionID == event.sessionID,
                   currentEvent.kind == .accessRequest || currentEvent.kind == .waiting || event.kind != .progress {
                    clearCurrentEvent(for: event.source)
                }
                return
            }
        }
        present(event)
    }

    private func present(_ event: AgentEvent) {
        if event.kind == .clear {
            clearCurrentEvent(for: event.source)
            return
        }

        let eventKey = duplicateKey(for: event)
        let now = Date()

        if let currentEvent,
           duplicateKey(for: currentEvent) == eventKey {
            debugLog("duplicate active event ignored key=\(eventKey)")
            return
        }

        if event.kind != .accessRequest, let lastShownEventKey,
           lastShownEventKey == eventKey,
           let lastShownEventDate,
           now.timeIntervalSince(lastShownEventDate) < max(event.ttl + 1, 3) {
            debugLog("recent duplicate event ignored key=\(eventKey)")
            return
        }

        lastShownEventKey = eventKey
        lastShownEventDate = now
        currentEvent = event
        eventID += 1
        debugLog("show event source=\(event.source) kind=\(event.kind.rawValue) ttl=\(event.ttl)")
        playAgentAlertSoundIfNeeded(for: event)

        clearTask?.cancel()
        guard shouldAutoClear(event) else {
            clearTask = nil
            debugLog("sticky event source=\(event.source) kind=\(event.kind.rawValue)")
            return
        }

        clearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(event.ttl))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard self?.currentEvent?.id == event.id else { return }
                self?.currentEvent = self?.codexSessions.pendingApproval
                self?.eventID += 1
                self?.debugLog("cleared event source=\(event.source) kind=\(event.kind.rawValue)")
            }
        }
    }

    private func clearCurrentEvent(for source: String) {
        let normalizedSource = source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard currentEvent?.source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedSource else {
            debugLog("clear ignored source=\(source)")
            return
        }

        clearTask?.cancel()
        clearTask = nil
        currentEvent = codexSessions.pendingApproval
        eventID += 1
        debugLog("cleared event source=\(source) by hook")
    }

    private func shouldAutoClear(_ event: AgentEvent) -> Bool {
        let source = event.source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if Self.stickyApprovalSources.contains(source), event.kind == .accessRequest {
            return false
        }

        return true
    }

    private func playAgentAlertSoundIfNeeded(for event: AgentEvent) {
        let source = event.source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.soundEnabledSources.contains(source) else { return }
        guard event.kind != .clear else { return }

        switch event.kind {
        case .accessRequest, .waiting:
            guard settingsManager.enableCodexApprovalAlertSound else { return }
        case .completed:
            guard settingsManager.enableCodexCompletedAlertSound else { return }
        case .failed, .cancelled, .started, .progress:
            guard settingsManager.enableCodexCompletedAlertSound else { return }
        case .notification, .clear:
            return
        }

        CodexAlertSoundPlayer.shared.play(for: event.kind)
    }

    private func duplicateKey(for event: AgentEvent) -> String {
        [
            event.source.lowercased(),
            event.kind.rawValue,
            event.sessionID,
            event.turnID,
            event.title,
            event.message ?? ""
        ].joined(separator: "|")
    }

    private func resolvedTTL(
        for kind: AgentEventKind,
        source: String,
        payloadTTL: TimeInterval?
    ) -> TimeInterval {
        let normalizedSource = source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if Self.soundEnabledSources.contains(normalizedSource), kind == .completed {
            return min(max(settingsManager.codexCompletedAlertDuration, 1.5), 8)
        }

        return min(max(payloadTTL ?? defaultTTL(for: kind), 1.5), 30)
    }

    private func defaultTTL(for kind: AgentEventKind) -> TimeInterval {
        switch kind {
        case .clear:
            return 1.5
        case .accessRequest, .waiting:
            return 2
        case .failed, .cancelled:
            return 2
        case .started, .progress:
            return 2
        case .notification, .completed:
            return 3.0
        }
    }

    private func defaultTitle(for kind: AgentEventKind, source: String = "") -> String {
        if kind == .clear {
            return ""
        }

        if kind == .completed {
            return "Task completed"
        }

        let normalizedSource = source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        switch kind {
        case .notification:
            return "New activity"
        case .clear:
            return ""
        case .accessRequest:
            if Self.stickyApprovalSources.contains(normalizedSource) {
                return "Need approval"
            }
            return "Access requested"
        case .waiting:
            return "Waiting for input"
        case .completed:
            return "Task completed"
        case .failed:
            return "Task failed"
        case .started:
            return "Task started"
        case .progress:
            return "Working"
        case .cancelled:
            return "Task cancelled"
        }
    }

    private func isAllowedSource(_ source: String) -> Bool {
        let normalizedSource = source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Self.allowedSources.contains(normalizedSource)
    }

    private static let allowedSources: Set<String> = [
        "codex",
        "claude",
        "cursor"
    ]

    private static let stickyApprovalSources: Set<String> = [
        "codex",
        "claude",
        "cursor"
    ]

    private static let soundEnabledSources: Set<String> = [
        "codex",
        "claude"
    ]

    private static var eventsDirectoryURL: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Notchly", isDirectory: true)
    }

    private static var eventsFileURL: URL {
        eventsDirectoryURL.appendingPathComponent("agent-events.jsonl")
    }

    private func debugLog(_ message: @autoclosure () -> String) {
        #if AGENT_EVENT_DEBUG
        print("[AgentEvent] \(message())")
        #endif
    }
}

@MainActor
final class CodexAlertSoundPlayer {
    static let shared = CodexAlertSoundPlayer()

    private let approvalSound = NSSound(named: NSSound.Name("Ping"))
    private let completedSound = NSSound(named: NSSound.Name("Glass"))
    private let fallbackSound = NSSound(named: NSSound.Name("Submarine"))
    private var lastPlayDate: Date?

    private init() {}

    func play(for kind: AgentEventKind, bypassThrottle: Bool = false) {
        let now = Date()
        if !bypassThrottle, let lastPlayDate, now.timeIntervalSince(lastPlayDate) < 0.35 {
            return
        }

        guard let sound = sound(for: kind) else { return }

        lastPlayDate = now
        sound.stop()
        sound.volume = kind == .accessRequest ? 0.24 : 0.18
        sound.play()
    }

    private func sound(for kind: AgentEventKind) -> NSSound? {
        switch kind {
        case .notification:
            return nil
        case .accessRequest, .waiting:
            return approvalSound ?? fallbackSound
        case .completed:
            return completedSound ?? fallbackSound
        case .failed, .cancelled:
            return fallbackSound ?? approvalSound ?? completedSound
        case .clear, .started, .progress:
            return completedSound ?? fallbackSound
        }
    }
}

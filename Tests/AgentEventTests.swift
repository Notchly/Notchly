import Combine
import Foundation

@MainActor
func testAgentEventLog() async throws {
    try testHookConfigs()
    try await testCodexReinstall()
    try testSessionDashboard()
    testAgentReturnToMusic()
    try await testCodexApprovalPreference()
    try await testCodexAfterReply()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("events.jsonl")
    let manager = AgentEventManager(settingsManager: SettingsManager(), eventsFileURL: file)
    defer { manager.stop() }

    func started(_ id: String) -> Data {
        Data((#"{"source":"codex","type":"started","sessionID":"\#(id)"}"# + "\n").utf8)
    }

    func append(_ data: Data, truncate: Bool = false) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        if truncate { try handle.truncate(atOffset: 0) }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    func waitFor(_ condition: () throws -> Bool, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while try !condition() {
            precondition(ContinuousClock.now < deadline, "Agent log timed out", line: line)
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    // Large histories are compacted once, without replaying old sessions.
    let old = started("history")
    try Data(repeating: 0x20, count: 1024 * 1024).write(to: file)
    try append(Data([0x0A]) + Data(String(repeating: String(decoding: old, as: UTF8.self), count: 1500).utf8))
    let writer = try FileHandle(forWritingTo: file)
    try writer.seekToEnd()
    manager.start()
    try await waitFor { try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == 1200 * old.count }
    // The writer opened the original log before its replacement.
    try writer.write(contentsOf: started("in-flight"))
    try writer.close()
    try await waitFor { manager.codexSessions.count == 1 }
    manager.decodeEvents(from: Data(#"{"source":"codex","type":"clear","sessionID":"in-flight"}"#.utf8))
    precondition(manager.codexSessions.count == 0)

    // The second event spans writes, including a split UTF-8 code point.
    let split = started("☁")
    try append(started("one") + split.dropLast(4))
    try await waitFor { manager.codexSessions.count == 1 }
    try append(split.suffix(4))
    try await waitFor { manager.codexSessions.count == 2 }
    try append(Data([0xFF, 0x0A]) + started("three"))
    try await waitFor { manager.codexSessions.count == 3 }

    // Skip an oversized invalid record across batches and resume at the next newline.
    try append(Data(repeating: 0x20, count: 130 * 1024) + started("oversized") + started("four"))
    try await waitFor { manager.codexSessions.count == 4 }
    try append(started("five"), truncate: true)
    try await waitFor { manager.codexSessions.count == 5 }
    try started("six!").write(to: file, options: .atomic)
    try await waitFor { manager.codexSessions.count == 6 }
    try append(started("seven"))
    try await waitFor { manager.codexSessions.count == 7 }

    manager.publish(source: "cursor", kind: .accessRequest)
    precondition(manager.currentEvent != nil)
    manager.stop()
    precondition(manager.codexSessions.count == 0 && manager.currentEvent == nil)
    manager.start()
    try append(started("restart"))
    try await waitFor { manager.codexSessions.count == 1 }
    print("Agent log rotation, split writes, restart and hook migration checks passed.")
}

@MainActor
private func testCodexAfterReply() async throws {
    let manager = AgentEventManager(settingsManager: SettingsManager())
    defer { manager.stop() }
    func send(_ type: String, _ session: String, _ turn: String) {
        let line = #"{"source":"codex","type":"\#(type)","sessionID":"\#(session)","turnID":"\#(turn)"}"#
        manager.decodeEvents(from: Data(line.utf8))
    }

    // Two short replies, each followed by a separate session that does no work.
    for turn in ["one", "two"] {
        send("started", "chat", turn)
        send("started", "chat", turn)
        precondition(manager.codexSessions.count == 1)
        send("completed", "chat", turn)
        let completion = manager.currentEvent
        precondition(completion?.kind == .completed && completion?.turnID == turn)
        send("started", "chat", turn)
        send("access_request", "chat", turn)
        let background = "background-" + turn
        send("started", background, "extra")
        send("started", background, "extra")
        precondition(manager.codexSessions.oldestStart == nil && manager.dashboard.active.isEmpty)
        send("cancelled", background, "extra")
        send("clear", background, "")
        precondition(manager.currentEvent == completion && manager.codexSessions.count == 0)
    }
    precondition(manager.dashboard.usage.completed == 2 && manager.dashboard.usage.cancelled == 0)

    // A real parallel task becomes visible on progress. A late start cannot
    // replace a newer turn.
    send("started", "chat", "three")
    send("started", "chat", "one")
    send("started", "parallel", "task")
    send("progress", "parallel", "task")
    precondition(manager.codexSessions.count == 2)
    send("completed", "chat", "three")
    precondition(manager.dashboard.active.map(\.sessionID) == ["parallel"])
    send("completed", "parallel", "task")

    // Observe every publication, including states too brief to sample after
    // the batch. Neither the floating timer nor the dashboard should flash.
    var sawRunning = false
    let indicator = manager.$codexSessions.sink { if $0.count > 0 { sawRunning = true } }
    let rows = manager.dashboard.$active.sink { if !$0.isEmpty { sawRunning = true } }
    defer { indicator.cancel(); rows.cancel() }
    send("started", "short", "reply")
    send("completed", "short", "reply")
    precondition(manager.dashboard.recent.first?.runtime != nil && !sawRunning)

    let before = Date()
    send("started", "thinking", "long")
    let after = Date()
    send("started", "discard", "transient")
    send("clear", "discard", "")
    // The follow-up sessions after greetings lasted longer than the old
    // five-second timeout. Their cancellation can overlap the next user turn.
    send("started", "background", "extra")
    send("started", "background", "extra")
    try await Task.sleep(for: .seconds(6))
    send("started", "background", "extra")
    send("cancelled", "background", "extra")
    precondition(!sawRunning && manager.dashboard.usage.cancelled == 0)
    send("started", "chat", "four")
    send("clear", "background", "")
    precondition(sawRunning && manager.codexSessions.count == 1 && manager.dashboard.active.first?.sessionID == "chat")
    send("completed", "chat", "four")

    send("started", "thinking", "long")
    send("progress", "thinking", "long")
    precondition(manager.codexSessions.count == 1 && manager.dashboard.active.map(\.sessionID) == ["thinking"])
    precondition((before...after).contains(manager.codexSessions.oldestStart!))
    send("completed", "thinking", "long")
    precondition(manager.codexSessions.count == 0 && manager.dashboard.active.isEmpty)
    print("Codex short replies, delayed background cancellation, late starts and parallel tasks passed.")
}

@MainActor
private func testAgentReturnToMusic() {
    let start = Date()
    func event(_ kind: AgentEventKind) -> AgentEvent {
        AgentEvent(id: UUID(), source: "codex", kind: kind, title: "", message: nil, ttl: 3, createdAt: start)
    }

    let approval = AgentPresentation(event: event(.accessRequest), status: .opened, hasPlayer: true, replacing: nil)
    precondition(approval.remainingDuration(at: start) == 0)
    let done = AgentPresentation(event: event(.completed), status: .agentPreview, hasPlayer: true, replacing: approval)
    precondition(done.remainingDuration(at: start.addingTimeInterval(2)) == 1)
    precondition(done.remainingDuration(at: start.addingTimeInterval(4)) == 0)
    precondition(done.playerDestination(available: true) == .opened)
    precondition(done.playerDestination(available: false) == nil)

    for status in [IslandStatus.closed, .musicPreview, .opened] {
        let alert = AgentPresentation(event: event(.completed), status: status, hasPlayer: true, replacing: nil)
        precondition(alert.playerDestination(available: true) == (status == .opened ? .opened : .closed))
    }
    // An expanded battery panel must not become an expanded player if music starts during the alert.
    let standalone = AgentPresentation(event: event(.completed), status: .opened, hasPlayer: false, replacing: nil)
    precondition(standalone.playerDestination(available: true) == .closed)
    print("Agent alert replacement, timing and player restoration checks passed.")
}

@MainActor
private func testCodexApprovalPreference() async throws {
    let defaults = UserDefaults.standard
    let key = "showManualCodexApprovals"
    let previous = defaults.object(forKey: key)
    defer { defaults.set(previous, forKey: key) }
    defaults.removeObject(forKey: key)
    let settings = SettingsManager()
    let manager = AgentEventManager(settingsManager: settings)
    defer { manager.stop() }

    func send(_ line: String) {
        manager.decodeEvents(from: Data(line.utf8))
    }

    let legacy = #"{"source":"codex","type":"access_request","title":"Need approval","ttl":3}"#
    let check = #"{"source":"codex","type":"access_request","sessionID":"one","turnID":"a"}"#
    let progress = #"{"source":"codex","type":"progress","sessionID":"one","turnID":"a"}"#
    let started = #"{"source":"codex","type":"started","sessionID":"one","turnID":"a"}"#
    precondition(!settings.showManualCodexApprovals)
    send(started)
    let start = manager.codexSessions.oldestStart
    send(legacy)
    send(check)
    try await Task.sleep(for: .milliseconds(900))
    precondition(manager.eventID == 0 && manager.currentEvent == nil)
    precondition(manager.codexSessions.pendingApproval == nil && manager.codexSessions.count == 1)
    precondition(manager.dashboard.active.map(\.status) == [.started])

    settings.showManualCodexApprovals = true
    send(check)
    send(progress)
    send(legacy)
    send(#"{"source":"codex","type":"clear"}"#)
    try await Task.sleep(for: .milliseconds(900))
    precondition(manager.eventID == 0 && manager.currentEvent == nil)

    send(legacy)
    send(check)
    try await Task.sleep(for: .milliseconds(900))
    precondition(manager.currentEvent?.kind == .accessRequest)
    precondition(manager.dashboard.active.filter { $0.status == .accessRequest }.count == 2)
    settings.showManualCodexApprovals = false
    precondition(manager.currentEvent == nil && manager.codexSessions.pendingApproval == nil)
    precondition(manager.codexSessions.count == 1 && manager.codexSessions.oldestStart == start)
    precondition(manager.dashboard.active.map(\.status) == [.progress])

    settings.showManualCodexApprovals = true
    send(check)
    settings.showManualCodexApprovals = false
    try await Task.sleep(for: .milliseconds(900))
    precondition(manager.currentEvent == nil)
    send(#"{"source":"codex","type":"completed","sessionID":"one","turnID":"a"}"#)
    precondition(manager.currentEvent?.kind == .completed && manager.codexSessions.count == 0)
    send(#"{"source":"claude","type":"access_request"}"#)
    precondition(manager.currentEvent?.source == "claude" && manager.currentEvent?.kind == .accessRequest)
    print("Default, legacy, quick, manual and cancelled Codex permission checks passed.")
}

@MainActor
private func testHookConfigs() throws {
    let codex = CodexHookIntegrationManager()
    let config = """
    [features] # user preferences
    codex_hooks = false
    hooks = false # keep note
    [other] # unrelated
    hooks = false
    """
    let custom = codex.configPreview.replacingOccurrences(of: " completed'", with: " completed && custom'")
    let migrated = codex.updatedConfig((config + "\n" + custom.components(separatedBy: "# Notchly Codex alerts")[1])
        .replacingOccurrences(of: "\n", with: "\r\n"))
    precondition(migrated.contains("hooks = true # keep note\n[other] # unrelated\nhooks = false"))
    precondition(migrated.contains(" completed && custom'"))
    precondition(codex.updatedConfig(migrated) == migrated)

    let cursor = CursorHookIntegrationManager()
    precondition((try? cursor.updatedConfig(["hooks": "unexpected"])) == nil)
    precondition((try? cursor.updatedConfig(["hooks": ["stop": "unexpected"]])) == nil)
    precondition((try? cursor.updatedConfig(["hooks": ["beforeSubmitPrompt": "unexpected"]])) == nil)
    precondition(cursor.configPreview.contains("beforeSubmitPrompt") && cursor.configPreview.contains("sessionEnd"))
    let claude = ClaudeHookIntegrationManager()
    let claudeConfig = try claude.updatedConfig([:])
    let handlers = claudeConfig["hooks"] as? [String: [[String: Any]]]
    let failure = handlers?["PostToolUseFailure"]?.first?["hooks"] as? [[String: String]]
    precondition(failure?.first?["command"]?.hasSuffix(" approved") == true)
    for (preview, update) in [(cursor.configPreview, cursor.updatedConfig), (claude.configPreview, claude.updatedConfig)] {
        let custom = preview.replacingOccurrences(of: " completed\"", with: " completed && custom\"")
        guard let config = try JSONSerialization.jsonObject(with: Data(custom.utf8)) as? [String: Any] else {
            preconditionFailure("Invalid hook preview")
        }
        let updated = try update(config)
        let repeated = try update(updated)
        let data = try JSONSerialization.data(withJSONObject: updated, options: .sortedKeys)
        let repeatedData = try JSONSerialization.data(withJSONObject: repeated, options: .sortedKeys)
        precondition(data == repeatedData && String(decoding: data, as: UTF8.self).contains(" completed && custom"))
    }
}

@MainActor
private func testSessionDashboard() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("Library/Application Support/Notchly/agent-events.jsonl")
    let manager = AgentEventManager(settingsManager: SettingsManager(), eventsFileURL: file)
    let dashboard = manager.dashboard
    var offset = 0

    func send(_ hook: AgentSessionHook, _ action: String, _ id: String, _ name: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-e", hook.script, action]
        process.environment = ["HOME": directory.path]
        var payload = [
            "hook_event_name": name, "prompt": "private prompt", "tool_response": "private response"
        ]
        if hook == .cursor && name != "sessionEnd" {
            payload["conversation_id"] = id
            if action == "completed" {
                payload["hook_event_name"] = "stop"
                payload["status"] = name
            }
        } else {
            payload["session_id"] = id
        }
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(payload))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)
        let result = output.fileHandleForReading.readDataToEndOfFile()
        if hook == .cursor && action == "started" {
            let response = try JSONDecoder().decode([String: Bool].self, from: result)
            precondition(response["continue"] == true)
        } else {
            precondition(result.isEmpty)
        }
        let data = try Data(contentsOf: file)
        precondition(!String(decoding: data, as: UTF8.self).contains("private"))
        manager.decodeEvents(from: data.dropFirst(offset))
        offset = data.count
    }

    try send(.claude, "approved", "a", "UserPromptSubmit")
    try send(.claude, "approved", "b", "UserPromptSubmit")
    try send(.cursor, "started", "a", "beforeSubmitPrompt")
    precondition(manager.currentEvent == nil && dashboard.active.count == 3)
    try send(.claude, "approval", "a", "PermissionRequest")
    try send(.claude, "approved", "b", "PreToolUse")
    precondition(manager.currentEvent?.sessionID == "a")
    try send(.claude, "approved", "a", "PostToolUse")
    precondition(manager.currentEvent == nil && dashboard.active.last?.status == .progress)
    try send(.claude, "approval", "a", "PermissionRequest")
    precondition(manager.currentEvent?.kind == .accessRequest)
    try send(.claude, "approved", "a", "PostToolUseFailure")
    precondition(manager.currentEvent == nil && dashboard.active.last?.status == .progress)
    try send(.claude, "completed", "b", "Stop")
    try send(.claude, "completed", "b", "Stop")
    try send(.claude, "waiting", "b", "Notification")
    precondition(manager.currentEvent?.kind == .waiting && dashboard.active.count == 2)
    precondition(!dashboard.active.contains { $0.sessionID == "b" })
    try send(.claude, "approved", "a", "Interrupt")
    try send(.cursor, "completed", "a", "error")
    precondition(dashboard.active.isEmpty && dashboard.recent.count == 3)
    precondition(dashboard.usage.completed == 1 && dashboard.usage.failed == 1 && dashboard.usage.cancelled == 1)
    precondition(dashboard.recent.allSatisfy { $0.runtime != nil })
    try send(.cursor, "started", "a", "beforeSubmitPrompt")
    try send(.cursor, "clear", "a", "sessionEnd")
    precondition(dashboard.active.isEmpty && dashboard.recent.count == 3)
    try send(.cursor, "started", "c", "beforeSubmitPrompt")
    try send(.cursor, "completed", "c", "aborted")
    precondition(manager.currentEvent?.kind == .cancelled && dashboard.usage.cancelled == 2)
    try send(.cursor, "started", "d", "beforeSubmitPrompt")
    try send(.cursor, "completed", "d", "completed")
    precondition(manager.currentEvent?.kind == .completed && dashboard.usage.completed == 2)
    try send(.claude, "approved", "e", "UserPromptSubmit")
    try send(.claude, "failed", "e", "StopFailure")
    precondition(manager.currentEvent?.kind == .failed && dashboard.usage.failed == 2)
    precondition(dashboard.active.isEmpty && dashboard.recent.count == 6)
    manager.stop()
    precondition(dashboard.recent.isEmpty && dashboard.usage.completed == 0)

    let start = Date()
    func codex(_ kind: AgentEventKind, _ turn: String, _ seconds: TimeInterval) {
        dashboard.receive(AgentEvent(
            id: UUID(), source: "codex", kind: kind, title: "", message: nil, ttl: 3,
            createdAt: start.addingTimeInterval(seconds), sessionID: "one", turnID: turn
        ))
    }
    codex(.started, "a", 0)
    codex(.started, "a", 5)
    codex(.completed, "old", 6)
    precondition(dashboard.active.first?.startedAt == start)
    codex(.completed, "a", 65)
    codex(.completed, "a", 80)
    precondition(dashboard.usage.runtime == 65 && dashboard.usage.completed == 1)
    for index in 1...40 { codex(.completed, String(index), 100) }
    precondition(dashboard.recent.count == 24 && dashboard.usage.completed == 41)
    print("Agent dashboard sessions, hook privacy, task usage and history bounds passed.")
}

@MainActor
private func testCodexReinstall() async throws {
    let fm = FileManager.default
    let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: scratch) }
    let directory = scratch.appendingPathComponent(".codex")
    let bin = scratch.appendingPathComponent("Application Support/Notchly/bin")
    let manager = CodexHookIntegrationManager(configDirectory: directory, hookDirectory: bin)
    let file = directory.appendingPathComponent("config.toml")
    let script = bin.appendingPathComponent("notchly-codex-hook")
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    let custom = """
    [features]
    hooks = false # user preference
    [[hooks.Stop]]
    [[hooks.Stop.hooks]]
    type = "command"
    command = 'custom-stop'
    """
    try custom.write(to: file, atomically: true, encoding: .utf8)
    manager.refreshStatus()
    precondition(!manager.isInstalled)
    await manager.install()
    precondition(manager.isInstalled && fm.isExecutableFile(atPath: script.path))
    let installed = try String(contentsOf: file, encoding: .utf8)
    precondition(installed.contains("custom-stop") && installed.contains("hooks = true # user preference"))
    let before = try fm.attributesOfItem(atPath: file.path)[.systemFileNumber] as? NSNumber
    await manager.install()
    let after = try fm.attributesOfItem(atPath: file.path)[.systemFileNumber] as? NSNumber
    let repeated = try String(contentsOf: file, encoding: .utf8)
    precondition(manager.isInstalled && installed == repeated && before == after)

    for damaged in [
        installed.replacingOccurrences(of: "hooks = true", with: "# hooks = true"),
        installed.replacingOccurrences(of: "command = '", with: "# command = '"),
        installed.replacingOccurrences(of: " completed'", with: " completed && custom'")
    ] {
        try damaged.write(to: file, atomically: true, encoding: .utf8)
        manager.refreshStatus()
        precondition(!manager.isInstalled)
    }

    try installed.write(to: file, atomically: true, encoding: .utf8)
    try "outdated".write(to: script, atomically: true, encoding: .utf8)
    manager.refreshStatus()
    precondition(!manager.isInstalled)
    await manager.install()
    let repaired = try String(contentsOf: script, encoding: .utf8)
    precondition(manager.isInstalled && repaired == manager.hookScript)

    // A directory in place of config.toml must produce an actionable error, even after reactivation.
    try fm.removeItem(at: file)
    try fm.createDirectory(at: file, withIntermediateDirectories: false)
    await manager.install()
    manager.refreshStatus()
    guard case let .failed(reason) = manager.installState, !reason.isEmpty else {
        preconditionFailure("Reinstall failure was lost")
    }
    try fm.removeItem(at: file)
    await manager.install()
    precondition(manager.isInstalled)
    print("Codex install, idempotent reinstall, verification, failure and retry passed.")
}

import Foundation

@main
struct Regression {
    @MainActor
    static func main() async throws {
        testWhatsNew()
        try await testModelStore()
        try await testTranslationManager()
        try await testTranslationEditor()
        try await testTranslationService()
        testTranslationSelection()
        testSelectionTranslationPopup()
        try await testAutomaticTranslation()
        try await testDoubleCopyTranslation()
        testBatterySnapshots()
        testNetworkTransitions()
        testSettingsBounds()
        testFocusAgenda()
        try await SpotifyToolsTests.run()
        testPlaybackQueue()
        testDisplayPlacement()
        testCodexIndicatorPosition()
        testCodexIndicatorInteraction()
        testIslandTabs()
        try await testTimerModePicker()
        testIslandCollapse()
        try await testFileShelf()
        try await testClipboardHistory()
        try await testClipboardPopup()
        try await testIslandKeyControls()
        testMusicArtwork()
        testArtworkOnSkip()
        try await testSpotifyArtwork()
        try await testAgentEventLog()
        testGrokBotNotifications()
        testArtworkBackdropCoverage()
        try testTemporaryWallpaper()
        try testWallpaperSnapshots()
        try testAerialWallpaperRestoration()
        testLockScreenTransitions()
        let music = "com.apple.Music"
        let safari = "com.apple.Safari"
        let open = PlaybackCommand.open
        precondition(open.refresh(displayedID: safari, freshID: music, active: true, sameTrack: true) == .useLatest)
        precondition(open.refresh(displayedID: music, freshID: safari, active: false, sameTrack: false) == .keepDisplayed)
        let next = PlaybackCommand.next
        precondition(next.refresh(displayedID: safari, freshID: music, active: true, sameTrack: false) == .changedPlayer)
        precondition(next.refresh(displayedID: safari, freshID: music, active: true, sameTrack: true) == .useLatest)
        for command in [PlaybackCommand.toggle, .next, .previous] {
            precondition(command.route(bundleID: music, freshID: safari, musicEnabled: true, spotifyEnabled: false) == .direct)
            precondition(command.route(bundleID: music, freshID: safari, musicEnabled: false, spotifyEnabled: true) == .unavailable)
            precondition(command.route(bundleID: safari, freshID: safari, musicEnabled: true, spotifyEnabled: true) == .system)
            precondition(command.route(bundleID: "com.spotify.client", freshID: "", musicEnabled: false, spotifyEnabled: true) == .direct)
        }
        precondition(PlaybackCommand.open.route(bundleID: "", freshID: "", musicEnabled: true, spotifyEnabled: true) == .unavailable)

        let hooks = CodexHookIntegrationManager()
        let oldConfig = hooks.configPreview.replacingOccurrences(of: " progress'", with: " approved'")
        let custom = """
        [[hooks.Stop]]
        [[hooks.Stop.hooks]]
        type = "command"
        command = 'custom-stop'
        """
        let updated = hooks.updatedConfig(oldConfig + "\n" + custom + "\n")
        precondition(updated == hooks.updatedConfig(updated))
        precondition(updated.contains(custom) && !updated.contains(" approved'"))
        precondition(updated.components(separatedBy: "[[hooks.Stop]]").count == 3)
        for hook in ["UserPromptSubmit", "PermissionRequest", "PostToolUse", "Stop", "Interrupt", "SessionEnd"] {
            precondition(updated.contains("[[hooks.\(hook)]]"))
        }

        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let script = temp.appendingPathComponent("hook")
        try hooks.hookScript.write(to: script, atomically: true, encoding: .utf8)
        let file = temp.appendingPathComponent("Library/Application Support/Notchly/agent-events.jsonl")
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }
        defaults.setVolatileDomain(["showManualCodexApprovals": true], forName: UserDefaults.argumentDomain)
        let manager = AgentEventManager(settingsManager: SettingsManager())
        var offset = 0

        func send(_ action: String, _ session: String, _ turn: String, status: String = "") throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            process.environment = ["HOME": temp.path]
            process.arguments = [script.path, action]
            let input = Pipe()
            process.standardInput = input
            let payload = ["session_id": session, "turn_id": turn, "status": status, "prompt": "private text"]
            try process.run()
            input.fileHandleForWriting.write(try JSONEncoder().encode(payload))
            try input.fileHandleForWriting.close()
            process.waitUntilExit()
            precondition(process.terminationStatus == 0)
            let data = try Data(contentsOf: file)
            precondition(!String(decoding: data, as: UTF8.self).contains("private text"))
            manager.decodeEvents(from: data.dropFirst(offset))
            offset = data.count
        }

        try send("started", "a", "1")
        let first = manager.codexSessions.oldestStart
        try send("progress", "a", "1")
        try send("started", "b", "2")
        precondition(manager.codexSessions.count == 2 && manager.codexSessions.oldestStart == first)
        precondition(manager.currentEvent == nil)
        try send("approval", "a", "1")
        try send("progress", "b", "2")
        precondition(manager.currentEvent == nil)
        try await Task.sleep(for: .milliseconds(900))
        precondition(manager.currentEvent?.kind == .accessRequest)
        try send("progress", "a", "1")
        precondition(manager.currentEvent == nil && manager.codexSessions.count == 2)
        try send("completed", "b", "2")
        precondition(manager.currentEvent?.kind == .completed && manager.codexSessions.count == 1)
        let deadline = ContinuousClock.now + .seconds((manager.currentEvent?.ttl ?? 0) + 2)
        while manager.currentEvent != nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        precondition(manager.currentEvent == nil && manager.codexSessions.oldestStart == first)
        try send("started", "a", "3")
        try send("completed", "a", "1")
        precondition(manager.codexSessions.count == 1 && manager.currentEvent == nil)
        try send("cancelled", "a", "3")
        precondition(manager.codexSessions.count == 0 && manager.currentEvent?.kind == .cancelled)
        try send("started", "a", "4")
        try send("request_result", "a", "4", status: "failed")
        precondition(manager.codexSessions.count == 0 && manager.currentEvent?.kind == .failed)
        try send("started", "a", "4")
        try send("clear", "a", "")
        precondition(manager.codexSessions.count == 0 && manager.currentEvent == nil)
        print("Playback routing, hook migration and Codex session lifecycle passed.")
    }
}

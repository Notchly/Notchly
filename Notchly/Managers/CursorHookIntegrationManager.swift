//
//  CursorHookIntegrationManager.swift
//  Notchly
//
//  Created by n0xbyte on 03.06.2026.
//

import Foundation
import Combine

@MainActor
final class CursorHookIntegrationManager: ObservableObject {
    @Published private(set) var installState: AgentHookInstallState = .unknown

    private let fileManager = FileManager.default

    var isInstalled: Bool {
        if case .installed = installState {
            return true
        }
        return false
    }

    var configPreview: String {
        guard let config = try? updatedConfig([:]),
              let data = try? JSONSerialization.data(
                withJSONObject: config, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
              ) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    func refreshStatus() {
        installState = isHookInstalled() ? .installed : .notInstalled
    }

    func install() {
        installState = .installing

        do {
            try installHookScript()
            try updateCursorConfig()
            refreshStatus()
        } catch {
            installState = .failed(error.localizedDescription)
        }
    }

    private func installHookScript() throws {
        try fileManager.createDirectory(
            at: hookDirectoryURL,
            withIntermediateDirectories: true
        )

        try hookScript.write(to: hookScriptURL, atomically: true, encoding: .utf8)
        try fileManager.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: hookScriptURL.path
        )
    }

    private func updateCursorConfig() throws {
        try fileManager.createDirectory(
            at: cursorConfigDirectoryURL,
            withIntermediateDirectories: true
        )

        let config = try updatedConfig(loadCursorConfig())
        let data = try JSONSerialization.data(
            withJSONObject: config,
            options: [.prettyPrinted, .sortedKeys]
        )
        try data.write(to: cursorConfigURL, options: .atomic)
    }

    func updatedConfig(_ original: [String: Any]) throws -> [String: Any] {
        guard var hooks = (original["hooks"] ?? [:]) as? [String: Any],
              commands.allSatisfy({ (hooks[$0.eventName] ?? []) is [[String: Any]] }) else {
            throw NSError(
                domain: "CursorHookIntegrationManager",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Cursor hooks must be an object with arrays of handlers."]
            )
        }
        var config = original
        config["version"] = config["version"] ?? 1
        hooks = removeManagedHookCommands(from: hooks)
        for (eventName, command) in commands {
            hooks = appendHookCommand(to: hooks, eventName: eventName, command: command)
        }
        config["hooks"] = hooks
        return config
    }

    private func loadCursorConfig() throws -> [String: Any] {
        guard fileManager.fileExists(atPath: cursorConfigURL.path) else {
            return [:]
        }

        let data = try Data(contentsOf: cursorConfigURL)
        guard !data.isEmpty else {
            return [:]
        }

        let object = try JSONSerialization.jsonObject(with: data)
        guard let config = object as? [String: Any] else {
            throw NSError(
                domain: "CursorHookIntegrationManager",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Cursor hooks.json must contain a JSON object."]
            )
        }

        return config
    }

    private func removeManagedHookCommands(from hooks: [String: Any]) -> [String: Any] {
        var updatedHooks = hooks
        let managed = commands.map(\.command) + [approvalHookCommand, approvedHookCommand]

        for (eventName, value) in hooks {
            guard let hookEntries = value as? [[String: Any]] else { continue }

            let filteredEntries = hookEntries.filter { entry in
                guard let command = entry["command"] as? String else { return true }
                return !managed.contains(command)
            }

            if filteredEntries.count != hookEntries.count {
                updatedHooks[eventName] = filteredEntries.isEmpty ? nil : filteredEntries
            }
        }

        return updatedHooks
    }

    private func appendHookCommand(
        to hooks: [String: Any],
        eventName: String,
        command: String
    ) -> [String: Any] {
        var updatedHooks = hooks
        var hookEntries = updatedHooks[eventName] as? [[String: Any]] ?? []

        guard !hookEntries.contains(where: { ($0["command"] as? String) == command }) else {
            return updatedHooks
        }

        hookEntries.append(["command": command])
        updatedHooks[eventName] = hookEntries
        return updatedHooks
    }

    private func isHookInstalled() -> Bool {
        guard fileManager.isExecutableFile(atPath: hookScriptURL.path),
              (try? String(contentsOf: hookScriptURL, encoding: .utf8)) == hookScript,
              let config = try? loadCursorConfig(),
              let hooks = config["hooks"] as? [String: Any] else {
            return false
        }

        return commands.allSatisfy { containsHookCommand(hooks, eventName: $0.eventName, command: $0.command) }
    }

    private func containsHookCommand(
        _ hooks: [String: Any],
        eventName: String,
        command: String
    ) -> Bool {
        guard let hookEntries = hooks[eventName] as? [[String: Any]] else { return false }
        return hookEntries.contains { ($0["command"] as? String) == command }
    }

    private var commands: [(eventName: String, command: String)] {
        [
            ("beforeSubmitPrompt", "\"\(hookScriptURL.path)\" started"),
            ("stop", "\"\(hookScriptURL.path)\" completed"),
            ("sessionEnd", "\"\(hookScriptURL.path)\" clear")
        ]
    }

    private var approvalHookCommand: String {
        "\"\(hookScriptURL.path)\" approval"
    }

    private var approvedHookCommand: String {
        "\"\(hookScriptURL.path)\" approved"
    }

    private var hookScript: String { AgentSessionHook.cursor.script }

    private var cursorConfigDirectoryURL: URL {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent(".cursor", isDirectory: true)
    }

    private var cursorConfigURL: URL {
        cursorConfigDirectoryURL.appendingPathComponent("hooks.json")
    }

    private var hookDirectoryURL: URL {
        fileManager
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Notchly", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
    }

    private var hookScriptURL: URL {
        hookDirectoryURL.appendingPathComponent("notchly-cursor-hook")
    }
}

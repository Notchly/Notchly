//
//  CodexHookIntegrationManager.swift
//  Notchly
//
//  Created by n0xbyte on 29.05.2026.
//

import Foundation
import Combine

@MainActor
final class CodexHookIntegrationManager: ObservableObject {
    @Published private(set) var installState: AgentHookInstallState = .unknown

    private let files: CodexHookFiles

    init(
        configDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex"),
        hookDirectory: URL = URL.applicationSupportDirectory.appending(path: "Notchly/bin")
    ) {
        files = CodexHookFiles(codexConfigDirectoryURL: configDirectory, hookDirectoryURL: hookDirectory)
    }

    var isInstalled: Bool {
        if case .installed = installState {
            return true
        }
        return false
    }

    var configPreview: String { files.configPreview }
    var hookScript: String { files.hookScript }
    func updatedConfig(_ config: String) -> String { files.updatedConfig(config) }

    func refreshStatus() {
        // Activation notifications may arrive during a write or after a failed attempt.
        if case .installing = installState { return }
        let installed = files.isHookInstalled()
        if case .failed = installState, !installed { return }
        installState = installed ? .installed : .notInstalled
    }

    func install() async {
        if case .installing = installState { return }
        installState = .installing
        do {
            guard try await files.installAndVerify() else {
                installState = .failed("Couldn’t verify the Codex hook script or config.toml. Check the hook entries in Show Details and try again.")
                return
            }
            installState = .installed
        } catch {
            installState = .failed(error.localizedDescription)
        }
    }
}

private nonisolated struct CodexHookFiles: Sendable {
    let codexConfigDirectoryURL: URL
    let hookDirectoryURL: URL
    private var fileManager: FileManager { .default }

    private let hooks = [
        ("UserPromptSubmit", "started"),
        ("PreToolUse", "progress"),
        ("PostToolUse", "progress"),
        ("PreModelRequest", "started"),
        ("PostModelRequest", "request_result"),
        ("PermissionRequest", "approval"),
        ("Interrupt", "cancelled"),
        ("SessionEnd", "clear"),
        ("Stop", "completed")
    ]

    private func hookCommand(_ action: String) -> String {
        "\"\(hookScriptURL.path)\" \(action)"
    }

    private var hookBlocks: String {
        hooks.map { name, action in
            """
            [[hooks.\(name)]]
            [[hooks.\(name).hooks]]
            type = "command"
            command = '\(hookCommand(action))'
            """
        }.joined(separator: "\n\n")
    }

    var configPreview: String {
        """
        [features]
        hooks = true

        # Notchly Codex alerts
        \(hookBlocks)
        """
    }

    @concurrent
    func installAndVerify() async throws -> Bool {
        try installHookScript()
        try updateCodexConfig()
        return isHookInstalled()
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

    private func updateCodexConfig() throws {
        try fileManager.createDirectory(
            at: codexConfigDirectoryURL,
            withIntermediateDirectories: true
        )

        var config = ""
        if fileManager.fileExists(atPath: codexConfigURL.path) {
            config = try String(contentsOf: codexConfigURL, encoding: .utf8)
        }

        let updated = updatedConfig(config)
        if updated != config {
            try updated.write(to: codexConfigURL, atomically: true, encoding: .utf8)
        }
    }

    func updatedConfig(_ config: String) -> String {
        var lines = config.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        enableCodexHooks(in: &lines)
        let actions = hooks.map(\.1) + ["approved"]
        let managed = Set(actions.map { "command = '\(hookCommand($0))'" })
        for index in lines.indices.reversed() where index < lines.count {
            let handler = lines[index].trimmingCharacters(in: .whitespaces)
            guard handler.hasPrefix("[[hooks."), handler.hasSuffix(".hooks]]"),
                  index + 2 < lines.count,
                  lines[index + 1].trimmingCharacters(in: .whitespaces) == "type = \"command\"",
                  managed.contains(lines[index + 2].trimmingCharacters(in: .whitespaces))
            else { continue }
            let parent = handler.replacingOccurrences(of: ".hooks]]", with: "]]")
            let next = lines.dropFirst(index + 3).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let removeParent = index > 0 && lines[index - 1].trimmingCharacters(in: .whitespaces) == parent
                && next?.trimmingCharacters(in: .whitespaces) != handler
            lines.removeSubrange((removeParent ? index - 1 : index)...(index + 2))
        }
        lines.removeAll { $0 == "# Notchly Codex alerts" }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n") + "\n\n# Notchly Codex alerts\n" + hookBlocks + "\n"
    }

    private func enableCodexHooks(in lines: inout [String]) {
        guard let featuresIndex = lines.firstIndex(where: {
            $0.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces) == "[features]"
        }) else {
            if !lines.isEmpty, lines.last?.isEmpty == false {
                lines.append("")
            }
            lines.append("[features]")
            lines.append("hooks = true")
            return
        }

        var sectionEndIndex = lines.index(after: featuresIndex)
        while sectionEndIndex < lines.endIndex {
            let trimmedLine = lines[sectionEndIndex].trimmingCharacters(in: .whitespaces)
            if trimmedLine.hasPrefix("[") && trimmedLine.contains("]") {
                break
            }
            sectionEndIndex = lines.index(after: sectionEndIndex)
        }

        let section = lines[lines.index(after: featuresIndex)..<sectionEndIndex]
        func key(_ line: String) -> String {
            line.prefix { $0 != "=" }.trimmingCharacters(in: .whitespaces)
        }
        if let index = section.firstIndex(where: { key($0) == "hooks" })
            ?? section.firstIndex(where: { key($0) == "codex_hooks" }) {
            let comment = lines[index].firstIndex(of: "#").map { " " + lines[index][$0...] } ?? ""
            lines[index] = "hooks = true" + comment
        } else {
            lines.insert("hooks = true", at: sectionEndIndex)
        }
    }

    func isHookInstalled() -> Bool {
        guard fileManager.isExecutableFile(atPath: hookScriptURL.path),
              (try? String(contentsOf: hookScriptURL, encoding: .utf8)) == hookScript,
              let config = try? String(contentsOf: codexConfigURL, encoding: .utf8) else { return false }

        // Match the exact handlers Notchly writes. A commented example, a custom
        // command with the same prefix or an unrelated "hooks" setting is not sufficient.
        var missing = Dictionary(uniqueKeysWithValues: hooks.map { name, action in
            ("[[hooks.\(name).hooks]]", "command = '\(hookCommand(action))'")
        })
        var section = ""
        var enabled = false
        var commandType = false
        for line in config.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("[") {
                section = text.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces)
                commandType = false
            } else if section == "[features]" {
                let setting = text.prefix { $0 != "#" }.filter { !$0.isWhitespace }
                if setting == "hooks=true" { enabled = true }
            } else if text == "type = \"command\"" {
                commandType = true
            } else if commandType, text == missing[section] {
                missing.removeValue(forKey: section)
            }
        }
        return enabled && missing.isEmpty
    }

    var hookScript: String {
        #"""
        #!/usr/bin/perl
        use strict;
        use warnings;
        use JSON::PP;
        use File::Path qw(make_path);

        my $action = shift // '';
        my $input = eval { local $/; decode_json(<STDIN>) };
        exit 0 unless ref($input) eq 'HASH';
        my $session = $input->{session_id} // '';
        my $turn = $input->{turn_id} // '';
        exit 0 if ref($session) || ref($turn) || length($session) > 256 || length($turn) > 256;

        my $name = $input->{hook_event_name} // '';
        exit 0 if $input->{agent_id} && $name =~ /ModelRequest$/;
        if ($action eq 'request_result') {
            $action = $input->{status} // '';
            exit 0 unless $action eq 'failed';
        }
        if ($action eq 'completed') {
            my $status = $input->{status} // '';
            $action = $status if $status eq 'cancelled' || $status eq 'failed';
        }
        my %types = (
            started => 'started', progress => 'progress', approved => 'progress',
            approval => 'access_request', clear => 'clear', completed => 'completed',
            failed => 'failed', cancelled => 'cancelled'
        );
        exit 0 unless exists $types{$action};
        my $event = { source => 'codex', type => $types{$action}, sessionID => $session, turnID => $turn };
        $event->{title} = 'Request failed' if $name eq 'PostModelRequest';
        my $dir = "$ENV{HOME}/Library/Application Support/Notchly";
        make_path($dir);
        open my $out, '>>', "$dir/agent-events.jsonl" or die $!;
        print $out encode_json($event), "\n";
        """#
    }

    private var codexConfigURL: URL {
        codexConfigDirectoryURL.appendingPathComponent("config.toml")
    }

    private var hookScriptURL: URL {
        hookDirectoryURL.appendingPathComponent("notchly-codex-hook")
    }
}

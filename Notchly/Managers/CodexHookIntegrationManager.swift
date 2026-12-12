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

    private let fileManager = FileManager.default

    var isInstalled: Bool {
        if case .installed = installState {
            return true
        }
        return false
    }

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

    func refreshStatus() {
        installState = isHookInstalled() ? .installed : .notInstalled
    }

    func install() {
        installState = .installing

        do {
            try installHookScript()
            try updateCodexConfig()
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

    private func updateCodexConfig() throws {
        try fileManager.createDirectory(
            at: codexConfigDirectoryURL,
            withIntermediateDirectories: true
        )

        var config = ""
        if fileManager.fileExists(atPath: codexConfigURL.path) {
            config = try String(contentsOf: codexConfigURL, encoding: .utf8)
        }

        try updatedConfig(config).write(to: codexConfigURL, atomically: true, encoding: .utf8)
    }

    func updatedConfig(_ config: String) -> String {
        var lines = enableCodexHooks(in: config).components(separatedBy: .newlines)
        for index in lines.indices.reversed() where index < lines.count {
            let handler = lines[index].trimmingCharacters(in: .whitespaces)
            guard handler.hasPrefix("[[hooks."), handler.hasSuffix(".hooks]]"),
                  index + 2 < lines.count,
                  lines[index + 1].trimmingCharacters(in: .whitespaces) == "type = \"command\"",
                  lines[index + 2].trimmingCharacters(in: .whitespaces).hasPrefix("command = '\"\(hookScriptURL.path)\" ")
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

    private func containsHookCommand(_ config: String, eventName: String, command: String) -> Bool {
        let eventHeader = "[[hooks.\(eventName)]]"
        let handlerHeader = "[[hooks.\(eventName).hooks]]"
        var isInsideEvent = false

        for line in config.components(separatedBy: .newlines) {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)

            if trimmedLine == eventHeader || trimmedLine == handlerHeader {
                isInsideEvent = true
                continue
            }

            if trimmedLine.hasPrefix("[[hooks."),
               trimmedLine != eventHeader,
               trimmedLine != handlerHeader {
                isInsideEvent = false
            }

            if isInsideEvent, trimmedLine.contains(command) {
                return true
            }
        }

        return false
    }

    private func enableCodexHooks(in config: String) -> String {
        var lines = config.components(separatedBy: .newlines)

        guard let featuresIndex = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "[features]" }) else {
            if !lines.isEmpty, lines.last?.isEmpty == false {
                lines.append("")
            }
            lines.append("[features]")
            lines.append("hooks = true")
            return lines.joined(separator: "\n")
        }

        var sectionEndIndex = lines.index(after: featuresIndex)
        while sectionEndIndex < lines.endIndex {
            let trimmedLine = lines[sectionEndIndex].trimmingCharacters(in: .whitespaces)
            if trimmedLine.hasPrefix("[") && trimmedLine.hasSuffix("]") {
                break
            }
            sectionEndIndex = lines.index(after: sectionEndIndex)
        }

        if let existingIndex = lines[lines.index(after: featuresIndex)..<sectionEndIndex]
            .firstIndex(where: {
                let trimmedLine = $0.trimmingCharacters(in: .whitespaces)
                let key = trimmedLine.prefix { $0 != "=" }.trimmingCharacters(in: .whitespaces)
                return key == "hooks" || key == "codex_hooks"
            }) {
            lines[existingIndex] = "hooks = true"
        } else {
            lines.insert("hooks = true", at: sectionEndIndex)
        }

        return lines.joined(separator: "\n")
    }

    private func isHookInstalled() -> Bool {
        guard fileManager.isExecutableFile(atPath: hookScriptURL.path),
              let config = try? String(contentsOf: codexConfigURL, encoding: .utf8) else {
            return false
        }

        return config.contains("hooks = true") &&
            (try? String(contentsOf: hookScriptURL, encoding: .utf8)) == hookScript &&
            hooks.allSatisfy { name, action in
                containsHookCommand(config, eventName: name, command: hookCommand(action))
            }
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

    private var codexConfigDirectoryURL: URL {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex", isDirectory: true)
    }

    private var codexConfigURL: URL {
        codexConfigDirectoryURL.appendingPathComponent("config.toml")
    }

    private var hookDirectoryURL: URL {
        fileManager
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Notchly", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
    }

    private var hookScriptURL: URL {
        hookDirectoryURL.appendingPathComponent("notchly-codex-hook")
    }
}

import AppKit
import SwiftUI

struct AgentDashboardPanel: View {
    @ObservedObject private var dashboard: AgentDashboard

    init(manager: AgentEventManager) {
        dashboard = manager.dashboard
    }

    var body: some View {
        if dashboard.active.isEmpty && dashboard.recent.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "terminal")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("No agent activity yet").font(.headline)
                Text("Set up agent hooks or Grok Bot notifications in Settings → AI Agents.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .font(.callout)
                    .frame(maxWidth: 278)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 8) {
                usage
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(dashboard.active + dashboard.recent) { session in
                            AgentSessionRow(session: session)
                        }
                    }
                }
            }
        }
    }

    private var usage: some View {
        let totals = dashboard.usage
        return HStack(spacing: 10) {
            Text("Since Launch").font(.headline)
            Spacer(minLength: 0)
            Label("\(dashboard.active.count) active", systemImage: "bolt.fill")
                .foregroundStyle(dashboard.active.isEmpty ? Color.secondary : .accentColor)
            Label("\(totals.completed) done", systemImage: "checkmark")
                .help("\(totals.failed) failed, \(totals.cancelled) cancelled")
            Label(Duration.seconds(totals.runtime).formatted(.time(pattern: .hourMinuteSecond)), systemImage: "clock")
                .help("Combined elapsed time for finished tasks with a known start")
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 6)
        .frame(height: 24)
    }
}

private struct AgentSessionRow: View {
    let session: AgentDashboard.Session
    @State private var unavailable = false

    var body: some View {
        Button {
            unavailable = !AgentNavigation.open(source: session.source, sessionID: session.sessionID)
        } label: {
            HStack(spacing: 8) {
                AgentSourceIcon(source: session.source)
                    .accessibilityHidden(true)
                    .frame(width: 19, height: 19)
                Text(session.label)
                    .font(.body.weight(.medium))
                if !session.sessionID.isEmpty {
                    Text(String(session.sessionID.suffix(4)))
                        .foregroundStyle(.secondary)
                        .font(.system(.caption, design: .monospaced))
                }
                Spacer(minLength: 3)
                Text(unavailable ? "App unavailable" : status.label)
                    .minimumScaleFactor(0.9)
                    .foregroundStyle(unavailable ? Color.orange : status.color)
                time
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .minimumScaleFactor(0.8)
                    .frame(width: 59, alignment: .trailing)
                Image(systemName: "arrow.up.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 33)
            .contentShape(Rectangle())
        }
        .buttonStyle(SubtleHoverButtonStyle())
        .help(session.source == "claude" ? "Switch to the terminal" : "Open in \(session.label)")
        .task(id: unavailable) {
            guard unavailable else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { unavailable = false }
        }
    }

    @ViewBuilder private var time: some View {
        if let runtime = session.runtime {
            Text(Duration.seconds(runtime).formatted(.time(pattern: .hourMinuteSecond)))
        } else if let end = session.endedAt {
            Text(end, style: .time)
        } else if let start = session.startedAt {
            Text(start, style: .timer)
                .multilineTextAlignment(.trailing)
        }
    }

    private var status: (label: String, color: Color) {
        switch session.status {
        case .notification: ("Notification", .secondary)
        case .started: ("Running", .accentColor)
        case .progress: ("Working", .accentColor)
        case .accessRequest: ("Approval", .orange)
        case .waiting: ("Waiting", .yellow)
        case .completed: ("Done", .secondary)
        case .failed: ("Failed", .red)
        case .cancelled: ("Cancelled", .secondary)
        case .clear: ("Idle", .secondary)
        }
    }
}

@MainActor
enum AgentNavigation {
    @discardableResult
    static func open(source: String, sessionID: String) -> Bool {
        let workspace = NSWorkspace.shared
        let bundles: [String]
        switch source.lowercased() {
        case "grokbot":
            bundles = [GrokBotNotificationMonitor.bundleID]
        case "codex":
            bundles = ["com.openai.codex", "com.openai.chat"]
        case "cursor":
            bundles = ["com.todesktop.230313mzl4w4u92", "com.cursor.Cursor"]
        case "claude":
            // Claude Code reports a CLI session, not a deep link. Never run a
            // shell command or launch a new terminal on behalf of a hook.
            let terminals = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
                             "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "com.github.wez.wezterm"]
            for id in terminals {
                if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
                    return app.activate(options: [])
                }
            }
            return false
        default:
            return false
        }

        // Restrict both the URL path and receiving app. Hook data can never
        // supply a URL or select an arbitrary application.
        if source.lowercased() == "codex", UUID(uuidString: sessionID) != nil,
           let link = URL(string: "codex://threads/\(sessionID)"),
           let app = workspace.urlForApplication(toOpen: link),
           let identifier = Bundle(url: app)?.bundleIdentifier, bundles.contains(identifier) {
            workspace.open([link], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            return true
        }
        for id in bundles {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
                return app.activate(options: [])
            }
            if let url = workspace.urlForApplication(withBundleIdentifier: id) {
                workspace.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                return true
            }
        }
        return false
    }
}

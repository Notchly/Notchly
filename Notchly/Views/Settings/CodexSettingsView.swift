import ApplicationServices
import Combine
import SwiftUI

struct CodexSettingsView: View {
    @State private var hasAccessibility = GrokBotNotificationMonitor.hasPermission
    @ObservedObject var settingsManager: SettingsManager
    @ObservedObject var codexHookIntegrationManager: CodexHookIntegrationManager
    @ObservedObject var claudeHookIntegrationManager: ClaudeHookIntegrationManager
    @ObservedObject var cursorHookIntegrationManager: CursorHookIntegrationManager

    var body: some View {
        Form {
            Section("Agent Hooks") {
                AgentHookIntegrationRow(
                    title: "Codex Alerts",
                    manager: codexHookIntegrationManager,
                    description: "Hover over the Codex icon for elapsed time, or drag it out of the notch to float it.",
                    installHint: "Restart Codex and review the hooks in Settings → Hooks."
                )

                if settingsManager.codexIndicatorPosition != nil {
                    Button("Return Codex to Notch") { settingsManager.codexIndicatorPosition = nil }
                }

                SettingsToggleRow(
                    title: "Manual Codex Approvals",
                    subtitle: "Show permission requests you review yourself in Codex. Leave off for automatic review.",
                    isOn: $settingsManager.showManualCodexApprovals
                )

                AgentHookIntegrationRow(
                    title: "Claude Code Alerts",
                    manager: claudeHookIntegrationManager,
                    description: "Show approval, waiting, completion, and failure alerts from Claude Code sessions."
                )

                AgentHookIntegrationRow(
                    title: "Cursor Alerts",
                    manager: cursorHookIntegrationManager,
                    description: "Track Cursor sessions, completed tasks and interruptions from local hooks."
                )
            }

            Section {
                SettingsToggleRow(
                    title: "Grok Bot Notifications",
                    subtitle: "Use Accessibility to detect Grok Bot banners and show alerts without the message text.",
                    isOn: $settingsManager.showGrokBotNotifications
                )
                if settingsManager.showGrokBotNotifications {
                    HStack {
                        Text(hasAccessibility
                             ? "Enable notifications for your bots and allow Grok Bot banners in macOS."
                             : "Allow Notchly in Privacy & Security → Accessibility to detect banners.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if !hasAccessibility {
                            Spacer()
                            Button("Allow Access") {
                                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                                hasAccessibility = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
                            }
                        }
                    }
                }
            }

            Section("Alerts") {
                SoundPreviewRow(
                    title: "Need Approval Sound",
                    subtitle: "Play a subtle sound when an AI agent is waiting for approval.",
                    isEnabled: $settingsManager.enableCodexApprovalAlertSound
                ) {
                    CodexAlertSoundPlayer.shared.play(for: .accessRequest, bypassThrottle: true)
                }
                SoundPreviewRow(
                    title: "Task Completed Sound",
                    subtitle: "Play a subtle sound when an AI agent finishes a task.",
                    isEnabled: $settingsManager.enableCodexCompletedAlertSound
                ) {
                    CodexAlertSoundPlayer.shared.play(for: .completed, bypassThrottle: true)
                }
                SettingsSliderRow(
                    title: "Job Done Duration",
                    subtitle: "How long completion alerts stay visible before returning to music.",
                    value: $settingsManager.codexCompletedAlertDuration,
                    range: 1.5...6,
                    step: 0.1,
                    displayValue: String(format: "%.1f s", settingsManager.codexCompletedAlertDuration)
                )
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refreshStatus)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshStatus()
        }
    }

    private func refreshStatus() {
        hasAccessibility = GrokBotNotificationMonitor.hasPermission
        codexHookIntegrationManager.refreshStatus()
        claudeHookIntegrationManager.refreshStatus()
        cursorHookIntegrationManager.refreshStatus()
    }
}

@MainActor
private protocol AgentHookIntegrationManaging: ObservableObject {
    var installState: AgentHookInstallState { get }
    var isInstalled: Bool { get }
    var configPreview: String { get }
    func refreshStatus()
    func install() async
}

extension CodexHookIntegrationManager: AgentHookIntegrationManaging {}
extension ClaudeHookIntegrationManager: AgentHookIntegrationManaging {}
extension CursorHookIntegrationManager: AgentHookIntegrationManaging {}

private struct AgentHookIntegrationRow<Manager: AgentHookIntegrationManaging>: View {
    let title: String
    @ObservedObject var manager: Manager
    let description: String
    var installHint: String? = nil
    @State private var isPreviewVisible = false
    @State private var confirmation: (reinstalled: Bool, time: Date)?
    @State private var installing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                Spacer()
                Text(statusText)
                    .foregroundStyle(.secondary)
            }
            Text(description)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button(isPreviewVisible ? "Hide Details" : "Show Details") {
                    isPreviewVisible.toggle()
                }
                Spacer()
                Button(installButtonTitle, action: install)
                    .disabled(installing || isInstalling)
            }
            .buttonStyle(.bordered)

            if case let .failed(message) = manager.installState {
                Label(message, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else if manager.isInstalled, let confirmation {
                let action = confirmation.reinstalled ? "Hook reinstalled" : "Hook installed"
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(action) at \(confirmation.time.formatted(date: .omitted, time: .standard))")
                        if let installHint {
                            Text(installHint).foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }

            if isPreviewVisible {
                Text("""
                    Notchly adds hooks that save status events and session identifiers locally. \
                    Prompts and responses aren’t saved.
                    """)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(manager.configPreview)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func install() {
        guard !installing else { return }
        let reinstalled = manager.isInstalled
        installing = true
        confirmation = nil
        Task { @MainActor in
            await manager.install()
            installing = false
            if manager.isInstalled {
                confirmation = (reinstalled, Date())
            }
        }
    }

    private var statusText: String {
        switch manager.installState {
        case .unknown:
            return "Checking"
        case .installing:
            return "Installing"
        case .installed:
            return "Installed"
        case .notInstalled:
            return "Not configured"
        case .failed:
            return "Failed"
        }
    }

    private var isInstalling: Bool {
        if case .installing = manager.installState { return true }
        return false
    }

    private var installButtonTitle: String {
        switch manager.installState {
        case .installing:
            return "Installing..."
        case .installed:
            return "Reinstall"
        case .failed:
            return "Retry"
        default:
            return "Install Hook"
        }
    }
}

//
//  AgentActivityView.swift
//  Notchly
//
//  Created by n0xbyte on 29.05.2026.
//

import SwiftUI

struct AgentActivityView: View {
    let event: AgentEvent?
    let size: CGSize

    var body: some View {
        if let event {
            VStack(spacing: 6) {
                AgentSourceIcon(source: event.source)
                    .font(.title3)
                    .frame(width: 22, height: 22)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Label(event.title, systemImage: symbol(for: event.kind))
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 12)
            .frame(width: size.width, height: size.height, alignment: .top)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(event.sourceLabel), \(event.title)")
            .allowsHitTesting(false)
        }
    }

    private func symbol(for kind: AgentEventKind) -> String {
        switch kind {
        case .completed: "checkmark.circle.fill"
        case .accessRequest: "hand.raised.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .waiting: "ellipsis.message"
        case .cancelled: "xmark.circle"
        case .started, .progress: "bolt.fill"
        case .clear, .notification: "bell.fill"
        }
    }
}

struct AgentSourceIcon: View {
    let source: String

    var body: some View {
        switch source.lowercased() {
        case "grokbot":
            GrokBotIcon()
        case "codex", "cursor":
            Image(source.lowercased() == "cursor" ? "CursorAgentIcon" : "CodexAgentIcon")
                .resizable()
                .renderingMode(.original)
                .scaledToFit()
        case "claude":
            Image(systemName: "sparkles")
                .foregroundStyle(.orange)
        default:
            Image(systemName: "terminal")
                .foregroundStyle(.secondary)
        }
    }
}

private struct GrokBotIcon: View {
    private static let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: GrokBotNotificationMonitor.bundleID)
        .map { NSWorkspace.shared.icon(forFile: $0.path) }

    var body: some View {
        if let icon = Self.icon {
            Image(nsImage: icon).resizable().scaledToFit()
        } else {
            Image(systemName: "bubble.left.fill")
        }
    }
}

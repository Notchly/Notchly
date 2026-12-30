//
//  NetworkStatusView.swift
//  Notchly
//
//  Created by n0xbyte on 20.07.2026.
//


import SwiftUI

struct NetworkStatusView: View {
    let event: NetworkStatusEvent?
    let size: CGSize
    let isExpanded: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var presentationID = 0

    private var content: NetworkStatusContent {
        NetworkStatusContent(event: event)
    }

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: content.symbolName)
                .font(.title3.weight(.medium))
                .foregroundStyle(content.color)
                .frame(width: 22, height: 22)
                .symbolEffect(.bounce, value: reduceMotion ? 0 : presentationID)
                .frame(maxWidth: .infinity, alignment: .leading)

            if isExpanded {
                Label(content.statusText, systemImage: content.statusSymbolName)
                    .font(.callout)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        .padding(.horizontal, 12)
        .frame(width: size.width, height: size.height, alignment: .top)
        .overlay(alignment: .topTrailing) {
            if !isExpanded {
                Image(systemName: content.statusSymbolName)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(content.color)
                    .frame(width: 22, height: 22)
                    .padding(.trailing, 12)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isExpanded)
        .onAppear {
            presentationID += 1
        }
        .onChange(of: event) { _, _ in
            presentationID += 1
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(content.accessibilityLabel)
    }
}

private struct NetworkStatusContent {
    let symbolName: String
    let statusSymbolName: String
    let statusText: String
    let accessibilityLabel: String
    let color: Color

    init(event: NetworkStatusEvent?) {
        guard let event else {
            symbolName = "wifi"
            statusSymbolName = "ellipsis"
            statusText = "Checking Wi-Fi"
            accessibilityLabel = "Checking Wi-Fi status"
            color = .primary
            return
        }

        let networkName = event.networkName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let wifiTitle = networkName.flatMap { $0.isEmpty ? nil : $0 } ?? "Wi-Fi"

        switch event.kind {
        case .wifiConnected:
            symbolName = "wifi"
            statusSymbolName = "checkmark.circle.fill"
            statusText = "Connected to \(wifiTitle)"
            accessibilityLabel = "\(wifiTitle), connected"
            color = .blue
        case .personalHotspot:
            symbolName = "personalhotspot"
            statusSymbolName = "checkmark.circle.fill"
            statusText = "Personal Hotspot Connected"
            accessibilityLabel = "Personal Hotspot, connected"
            color = .blue
        case .internetRestored:
            symbolName = "wifi"
            statusSymbolName = "checkmark.circle.fill"
            statusText = "Internet Restored"
            accessibilityLabel = "\(wifiTitle), internet restored"
            color = .green
        case .noInternet:
            symbolName = "wifi"
            statusSymbolName = "exclamationmark.triangle.fill"
            statusText = "No Internet Connection"
            accessibilityLabel = "\(wifiTitle), no internet"
            color = .orange
        case .disconnected:
            symbolName = "wifi.slash"
            statusSymbolName = "xmark.circle.fill"
            statusText = "Wi-Fi Disconnected"
            accessibilityLabel = "Wi-Fi disconnected"
            color = .red
        case .wifiOff:
            symbolName = "wifi.slash"
            statusSymbolName = "power"
            statusText = "Wi-Fi Turned Off"
            accessibilityLabel = "Wi-Fi off"
            color = .red
        }
    }
}

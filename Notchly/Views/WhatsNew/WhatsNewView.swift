//
//  WhatsNewView.swift
//  Notchly
//
//  Created by n0xbyte on 19.07.2026.
//

import SwiftUI

struct WhatsNewView: View {
    let release: WhatsNewRelease
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(spacing: 8) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .frame(width: 64, height: 64)
                            .accessibilityHidden(true)
                        Text("Notchly \(release.version)")
                            .font(.title.bold())
                            .accessibilityAddTraits(.isHeader)
                    }
                    .frame(maxWidth: .infinity)

                    ForEach(release.features) { feature in
                        HStack(alignment: .top, spacing: 16) {
                            Image(systemName: feature.symbolName)
                                .font(.title)
                                .foregroundStyle(.tint)
                                .frame(width: 32)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(feature.title)
                                    .font(.headline)
                                Text(feature.description)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: 500, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.vertical, 20)
            }

            Divider()
            Button("Continue", action: dismiss)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .padding()
        }
        .frame(minWidth: 400, minHeight: 360)
    }
}

private extension WhatsNewRelease.Feature {
    var symbolName: String {
        switch id {
        case "network-status": "wifi"
        case "personal-hotspot": "personalhotspot"
        case "network-transitions": "waveform"
        case "network-setting": "switch.2"
        case "reliability": "checkmark.seal"
        default: "sparkles"
        }
    }
}

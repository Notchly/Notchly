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
                VStack(alignment: .leading, spacing: 26) {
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

                    ForEach(release.sections, id: \.title) { section in
                        VStack(alignment: .leading, spacing: 18) {
                            Text(section.title)
                                .font(.title3.bold())
                                .accessibilityAddTraits(.isHeader)
                            ForEach(section.features, id: \.title) { feature in
                                featureRow(feature)
                            }
                        }
                    }
                }
                .frame(maxWidth: 540, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.vertical, 24)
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

    private func featureRow(_ feature: WhatsNewRelease.Feature) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: feature.symbolName)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 34, height: 34)
                .background(.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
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

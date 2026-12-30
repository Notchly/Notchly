//
//  ExpandedBatteryView.swift
//  Notchly
//
//  Created by n0xbyte on 25.03.2026.
//

import SwiftUI

struct ExpandedBatteryView: View {
    let batteryLevel: Int
    let isCharging: Bool
    let symbolName: String
    let progressColor: Color
    let stateText: String
    let size: CGSize

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: symbolName)
                    .font(.title)
                    .foregroundStyle(progressColor)

                Text("\(batteryLevel)%")
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()

                Spacer()

                Text(stateText)
                    .font(.body)
                    .foregroundStyle(.secondary)
            }

            ProgressView(value: Double(batteryLevel), total: 100)
                .progressViewStyle(.linear)
                .tint(progressColor)
                .frame(height: 10)
                .accessibilityLabel("Battery level")

            Text(isCharging ? "Power connected" : "On battery")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.top, 20)
        .padding(.bottom, 22)
        .frame(width: size.width, height: size.height, alignment: .top)
    }
}

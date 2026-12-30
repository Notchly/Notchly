//
//  ChargingPopView.swift
//  Notchly
//
//  Created by n0xbyte on 25.03.2026.
//

import SwiftUI

struct ChargingPopView: View {
    let batteryLevel: Int
    let symbolName: String
    let showsLabel: Bool
    let size: CGSize

    var body: some View {
        HStack {
            Image(systemName: symbolName)
                .font(.title3)
                .foregroundStyle(.green)

            Spacer()

            Text("\(batteryLevel)%")
                .font(.headline)
                .monospacedDigit()
        }
        .padding(.horizontal, 12)
        .frame(width: size.width, height: size.height)
        .overlay {
            if showsLabel {
                Text("Charging")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Charging, \(batteryLevel)%")
    }
}

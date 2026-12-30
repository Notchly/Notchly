//
//  SettingsToggleRow.swift
//  Notchly
//
//  Created by n0xbyte on 29.04.2026.
//

import SwiftUI

struct SettingsToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title)
            Text(subtitle)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

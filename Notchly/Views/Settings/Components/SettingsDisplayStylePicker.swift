//
//  SettingsDisplayStylePicker.swift
//  Notchly
//
//  Created by n0xbyte on 22.06.2026.
//

import SwiftUI

struct SettingsDisplayStylePicker: View {
    @Binding var selection: StatusDisplayStyle

    var body: some View {
        Picker("Display Style", selection: $selection) {
            ForEach(StatusDisplayStyle.allCases) { style in
                Text(style.title).tag(style)
            }
        }
        .pickerStyle(.segmented)
    }
}

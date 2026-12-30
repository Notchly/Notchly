//
//  AboutSettingsView.swift
//  Notchly
//
//  Created by n0xbyte on 29.04.2026.
//

import SwiftUI

struct AboutSettingsView: View {
    private let contactAddress = "hello@notchly.xyz"

    private var version: String {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
            return "Unknown"
        }
        if let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
            return "\(version) (\(build))"
        }
        return version
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 80, height: 80)
                        .accessibilityHidden(true)
                    Text("Notchly")
                        .font(.title.bold())
                    Text("Turn your MacBook notch into a useful, interactive space.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical)
            }

            Section {
                LabeledContent("Version") {
                    Text(version)
                        .textSelection(.enabled)
                }

                if let website = URL(string: "https://notchly.xyz") {
                    LabeledContent("Website") {
                        Link("notchly.xyz", destination: website)
                    }
                }

                if let email = URL(string: "mailto:\(contactAddress)") {
                    LabeledContent {
                        Link(contactAddress, destination: email)
                    } label: {
                        Text("Contact")
                        Text("Send feedback or report an issue.")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

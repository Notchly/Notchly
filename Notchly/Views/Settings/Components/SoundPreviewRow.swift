import SwiftUI

struct SoundPreviewRow: View {
    let title: String
    let subtitle: String
    @Binding var isEnabled: Bool
    let preview: () -> Void

    var body: some View {
        LabeledContent {
            Button("Preview \(title)", systemImage: "play.circle", action: preview)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Preview \(title)")
            Toggle(title, isOn: $isEnabled)
                .labelsHidden()
        } label: {
            Text(title)
            Text(subtitle)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

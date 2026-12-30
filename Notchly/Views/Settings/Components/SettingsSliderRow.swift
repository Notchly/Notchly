import SwiftUI

struct SettingsSliderRow: View {
    let title: String
    let subtitle: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let displayValue: String

    var body: some View {
        LabeledContent {
            Slider(value: $value, in: range, step: step) {
                Text(title)
            }
            .labelsHidden()
            .accessibilityValue(displayValue)
            .frame(minWidth: 110, maxWidth: 200)
            Text(displayValue)
                .monospacedDigit()
                .frame(minWidth: 45, alignment: .trailing)
                .accessibilityHidden(true)
        } label: {
            Text(title)
            Text(subtitle)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

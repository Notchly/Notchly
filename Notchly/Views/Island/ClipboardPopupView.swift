import SwiftUI

/// The panel and the picker use the same metrics. Reserve whole rows before
/// presenting the panel so small histories don't acquire a stray scrollbar.
enum ClipboardPopupLayout {
    static let width: CGFloat = 348
    static let cornerRadius: CGFloat = 16
    static let header: CGFloat = 40
    static let footer: CGFloat = 32
    static let message: CGFloat = 36
    static let emptyBottomPadding: CGFloat = 8
    static let row: CGFloat = 44
    static let maximumRows = 5

    static func rowCapacity(hasMessage: Bool, available: CGFloat) -> Int {
        let fixed = header + footer + (hasMessage ? message : 0)
        let space = ((available - fixed) / row).rounded(.down)
        return Int(min(CGFloat(maximumRows), max(1, space)))
    }

    static func height(count: Int, hasMessage: Bool, available: CGFloat = .infinity) -> CGFloat {
        let chrome = header + (hasMessage ? message : 0)
        guard count > 0 else {
            let empty = chrome + emptyBottomPadding
            return min(empty + 94, max(available, empty + 70))
        }
        let capacity = rowCapacity(hasMessage: hasMessage, available: available)
        return chrome + footer + CGFloat(min(count, capacity)) * row
    }
}

struct ClipboardPopupView: View {
    @ObservedObject var history: ClipboardHistory
    @ObservedObject var selection: ClipboardSelection
    var availableHeight: CGFloat = .infinity
    let close: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let motion = ShelfMotion(enabled: !reduceMotion)
        let capacity = ClipboardPopupLayout.rowCapacity(hasMessage: history.accessMessage != nil,
                                                       available: availableHeight)
        VStack(spacing: 0) {
            header
                .transaction { $0.animation = nil }
            ClipboardHistoryList(history: history, selection: selection, contentSwap: motion.contentSwap, close: close)
                // Rounding can make the list a fraction taller than the panel mid-resize.
                .scrollIndicators(history.entries.count > capacity ? .automatic : .never, axes: .vertical)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, history.entries.isEmpty ? ClipboardPopupLayout.emptyBottomPadding : 0)
            if !history.entries.isEmpty { shortcuts.transition(motion.contentSwap) }
        }
        .animation(motion.animation, value: history.entries.count)
        .background { backdrop }
        .environment(\.appearsActive, true)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("Clipboard").font(.headline)
            Text("\(history.entries.count) of \(ClipboardHistory.capacity)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                history.captureNow()
                selection.id = nil
            } label: {
                Label("Save Current Copy", systemImage: "doc.on.clipboard")
                    .frame(width: 24, height: 24)
            }
            .help("Save current copy (⌘V)")
            Button(action: close) {
                Label("Close Clipboard", systemImage: "xmark.circle.fill")
                    .symbolRenderingMode(.hierarchical)
                    .font(.title3)
                    .frame(width: 24, height: 24)
            }
            .help("Close (Esc)")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .frame(height: ClipboardPopupLayout.header)
    }

    private var shortcuts: some View {
        HStack(spacing: 12) {
            Label("Navigate", systemImage: "arrow.up.arrow.down")
            Spacer(minLength: 0)
            Label(selection.paste == nil ? "Copy" : "Paste", systemImage: "return")
            Spacer(minLength: 0)
            if selection.paste == nil {
                Text("⌘V to paste after closing")
            } else {
                Label("Close", systemImage: "escape")
            }
        }
        .labelStyle(.titleAndIcon)
        .lineLimit(1)
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 15)
        .frame(height: ClipboardPopupLayout.footer)
        .overlay(alignment: .top) { Divider().padding(.horizontal, 10) }
    }

    @ViewBuilder private var backdrop: some View {
        let shape = RoundedRectangle(cornerRadius: ClipboardPopupLayout.cornerRadius, style: .continuous)
        if reduceTransparency {
            shape.fill(Color(nsColor: .windowBackgroundColor))
                .overlay { shape.strokeBorder(.separator) }
        } else if #available(macOS 26.0, *) {
            shape.fill(Color(nsColor: .windowBackgroundColor).opacity(0.5))
                .glassEffect(.regular, in: shape)
        } else {
            shape.fill(.regularMaterial)
                .overlay { shape.strokeBorder(.separator) }
        }
    }
}

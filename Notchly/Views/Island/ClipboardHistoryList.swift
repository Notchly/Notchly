import Carbon.HIToolbox
import Combine
import SwiftUI

/// The two surfaces share the history but keep their own keyboard selection.
@MainActor
final class ClipboardSelection: ObservableObject {
    @Published var id: UUID?
    @Published var paste: (() -> Void)?

    func choose(_ entry: ClipboardHistory.Entry, in history: ClipboardHistory, close: () -> Void) {
        if history.restore(entry, thenPaste: paste) { close() }
    }

    func selected(in history: ClipboardHistory) -> ClipboardHistory.Entry? {
        history.entries.first { $0.id == id } ?? history.entries.first
    }

    func navigate(
        _ event: NSEvent, in history: ClipboardHistory, allowCommand: Bool = false,
        interacted: () -> Void = {}, close: () -> Void
    ) -> Bool {
        // The user may still be holding Command after opening history.
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags.isEmpty || (allowCommand && flags == .command),
              let selected = selected(in: history),
              let index = history.entries.firstIndex(where: { $0.id == selected.id }) else { return false }
        switch Int(event.keyCode) {
        case kVK_UpArrow, kVK_DownArrow:
            let delta = event.keyCode == kVK_UpArrow ? -1 : 1
            id = history.entries[min(max(0, index + delta), history.entries.count - 1)].id
            interacted()
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if !event.isARepeat { choose(selected, in: history, close: close) }
        default: return false
        }
        return true
    }
}

struct ClipboardHistoryList: View {
    @ObservedObject var history: ClipboardHistory
    @ObservedObject var selection: ClipboardSelection
    var addFiles: (([URL]) -> Void)?
    var contentSwap: AnyTransition = .opacity
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let message = history.accessMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(height: ClipboardPopupLayout.message)
            }
            if history.entries.isEmpty {
                VStack(spacing: 5) {
                    Image(systemName: "clipboard")
                        .font(.largeTitle).foregroundStyle(.secondary)
                    Text("No Copies Yet").font(.headline)
                    Text("Copy an item or press ⌘V to save the current one.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(contentSwap)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(history.entries) { entry in
                                ClipboardRow(
                                    entry: entry,
                                    selected: selection.selected(in: history)?.id == entry.id,
                                    directPaste: selection.paste != nil,
                                    choose: { selection.choose(entry, in: history, close: close) },
                                    remove: { history.remove(entry) },
                                    addFiles: addFiles
                                )
                                .id(entry.id)
                                .transition(ShelfMotion.Row(height: ClipboardPopupLayout.row))
                            }
                        }
                        // Lazy stacks can estimate offscreen sizes from a partially open row.
                        .frame(height: CGFloat(history.entries.count) * ClipboardPopupLayout.row, alignment: .top)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: selection.selected(in: history)?.id) { _, id in
                        if let id { reader.scrollTo(id) }
                    }
                }
                .transition(contentSwap)
            }
        }
    }
}

private struct ClipboardRow: View {
    let entry: ClipboardHistory.Entry
    let selected: Bool
    let directPaste: Bool
    let choose: () -> Void
    let remove: () -> Void
    let addFiles: (([URL]) -> Void)?
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Button(action: choose) {
                ClipboardEntryLabel(entry: entry, selected: selected)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .help(directPaste ? "Paste in the previous app (Return)" : "Copy and close (Return)")
            .accessibilityAddTraits(selected ? .isSelected : [])
            if let addFiles, case .files(let urls) = entry.content {
                iconButton("tray.and.arrow.down", "Add files to shelf") { addFiles(urls) }
            }
            iconButton("xmark.circle.fill", "Remove from history", action: remove)
        }
        .buttonStyle(.plain)
        .padding(.leading, 9)
        .padding(.trailing, 6)
        .frame(height: ClipboardPopupLayout.row)
        .foregroundStyle(selected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? Color(nsColor: .selectedContentBackgroundColor) :
                      Color.primary.opacity(hovering ? 0.075 : 0))
        }
        .onHover { hovering = $0 }
    }

    private func iconButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body)
                .symbolRenderingMode(.hierarchical)
                .opacity(hovering ? 1 : 0.65)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .help(label)
    }
}

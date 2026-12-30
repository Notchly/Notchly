import Carbon.HIToolbox
import SwiftUI

struct FileShelfLayout: Equatable {
    static let header: CGFloat = 29
    static let spacing: CGFloat = 7
    static let row: CGFloat = 46
    static let message: CGFloat = 14
    let count: Int
    let hasMessage: Bool

    private var headerHeight: CGFloat {
        Self.header + Self.spacing + (hasMessage ? Self.message + Self.spacing : 0)
    }

    var capacity: Int {
        Int((IslandLayout.toolContentHeight - headerHeight) / Self.row)
    }

    var height: CGFloat {
        let list = count == 0 ? 104 : CGFloat(min(count, capacity)) * Self.row + 2
        return headerHeight + list
    }
}

struct FileShelfPanel: View {
    @ObservedObject var shelf: FileShelf
    @ObservedObject var history: ClipboardHistory
    @Binding var historyEnabled: Bool
    @Binding var showsHistory: Bool
    var motion = ShelfMotion(enabled: true)
    let interacted: () -> Void
    let close: () -> Void
    @AppStorage("shelfSortOrder") private var sortOrder: FileShelf.SortOrder = .dateAdded
    @StateObject private var selection = ClipboardSelection()
    @State private var hoveredFile: URL?

    var body: some View {
        let tabs = IslandTabMotion(enabled: motion.enabled)
        VStack(spacing: FileShelfLayout.spacing) {
            header
                .transaction { $0.animation = nil }
            IslandModeContent(secondSelected: showsHistory, motion: tabs) {
                VStack(spacing: FileShelfLayout.spacing) {
                    if showsHistory { clipboard }
                    else { files }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .clipped()
        }
        .font(.body)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(ShelfPasteTarget(handle: handleKey))
        .onAppear { history.cancelPaste() }
        .task(id: showsHistory && historyEnabled) {
            selection.paste = nil
            guard showsHistory && historyEnabled,
                  let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  let paste = history.pasteAction(for: pid) else { return }
            let focus = await ClipboardCaret.focus(for: pid, includeBounds: false)
            if !Task.isCancelled && !focus.secure { selection.paste = paste }
        }
        .onChange(of: showsHistory) { _, _ in selection.id = nil }
        .onChange(of: historyEnabled) { _, _ in selection.id = nil }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Picker("Shelf", selection: Binding(
                get: { showsHistory },
                set: { showing in
                    if showing && historyEnabled { history.capturePendingChange() }
                    showsHistory = showing
                }
            )) {
                Text("Files \(shelf.files.count)").tag(false)
                Text(historyEnabled ? "Clipboard \(history.entries.count)" : "Clipboard").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            Spacer(minLength: 0)
            if showsHistory {
                if historyEnabled {
                    if history.accessMessage == nil {
                        Text(shelf.historyShortcutAvailable ? "⌃⌥V" : "⌘V")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .help(shelf.historyShortcutAvailable ? "Open from any app" : "Use ⌘V in the shelf.")
                    }
                    iconButton("doc.on.clipboard", "Save current copy (⌘V)") { history.captureNow() }
                    clearButton(disabled: history.entries.isEmpty) { history.clear() }
                }
            } else {
                let newest = sortOrder == .dateAdded
                Button {
                    sortOrder = newest ? .name : .dateAdded
                } label: {
                    Label(newest ? "Newest" : "Name", systemImage: newest ? "clock" : "textformat.abc")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.borderless)
                .help(newest ? "Sorted by date added. Click to sort by name." : "Sorted by name. Click for newest first.")
                iconButton("doc.on.clipboard", "Paste files (⌃V)") { pasteFiles() }
                clearButton(disabled: shelf.files.isEmpty) { shelf.clear() }
            }
        }
        .controlSize(.small)
        .lineLimit(1)
        .frame(height: FileShelfLayout.header)
    }

    private func clearButton(disabled: Bool, action: @escaping () -> Void) -> some View {
        Button("Clear", action: action)
            .disabled(disabled)
            .help(showsHistory ? "Clear history and keep the system clipboard" : "Clear shelf and keep the original files")
    }

    private func iconButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .help(label)
    }

    @ViewBuilder private var files: some View {
        let layout = FileShelfLayout(count: shelf.files.count, hasMessage: shelf.message != nil)
        if let message = shelf.message {
            Text(message).foregroundStyle(.secondary).font(.caption).lineLimit(1)
                .frame(height: FileShelfLayout.message)
                .transition(.opacity)
        }
        if shelf.files.isEmpty {
            VStack(spacing: 7) {
                Image(systemName: "tray").font(.largeTitle).foregroundStyle(.secondary)
                Text("Drop Files or Folders Here").font(.headline)
                Text("Paste with ⌃V. Files stay here until you clear them or quit.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .multilineTextAlignment(.center)
            .transition(motion.contentSwap)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shelf.sortedFiles(by: sortOrder), id: \.self) { file in
                        fileRow(file)
                            .transition(ShelfMotion.Row(height: FileShelfLayout.row))
                    }
                }
                .frame(height: CGFloat(layout.count) * FileShelfLayout.row, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(shelf.files.count > layout.capacity ? .automatic : .never, axes: .vertical)
            .transition(motion.contentSwap)
        }
    }

    private func fileRow(_ file: URL) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 9) {
                ShelfFilePreview(url: file, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    if let date = shelf.dateAdded(file) {
                        HStack(spacing: 4) {
                            Text(file.hasDirectoryPath ? "Folder" : file.pathExtension.isEmpty ? "File" : file.pathExtension.uppercased())
                            Text("·  Added")
                            Text(date, style: .time)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
            .onTapGesture { ShelfQuickLook.show(file) }
            .onDrag { NSItemProvider(object: file as NSURL) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { ShelfQuickLook.show(file) }
            .help("Click to preview or drag to another app\n\(file.path)")
            iconButton("magnifyingglass", "Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            iconButton("xmark.circle", "Remove from shelf") { shelf.remove(file) }
        }
        .padding(.horizontal, 6)
        .frame(height: FileShelfLayout.row)
        .background(hoveredFile == file ? Color.primary.opacity(0.09) : .clear, in: .rect(cornerRadius: 6))
        .onHover { hovering in
            if hovering { hoveredFile = file }
            else if hoveredFile == file { hoveredFile = nil }
        }
    }

    @ViewBuilder private var clipboard: some View {
        if !historyEnabled {
            VStack(spacing: 8) {
                Text("Clipboard History").font(.headline)
                Text("Keep up to 10 copies in memory while unlocked.\nTurning it off or quitting clears history.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Enable History") { historyEnabled = true }
                    .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ClipboardHistoryList(history: history, selection: selection, addFiles: { urls in
                shelf.add(urls)
                showsHistory = false
            }, close: close)
        }
    }

    private func pasteFiles() {
        showsHistory = false
        shelf.paste()
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        if let action = FileShelf.pasteAction(event.charactersIgnoringModifiers,
                                              modifiers: event.modifierFlags, historyEnabled: historyEnabled) {
            guard !event.isARepeat else { return true }
            interacted()
            switch action {
            case .files: pasteFiles()
            case .history:
                showsHistory = true
                selection.id = nil
                history.captureNow()
            }
            return true
        }
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        if event.keyCode == kVK_Escape { close(); return true }
        guard showsHistory, historyEnabled else { return false }
        return selection.navigate(event, in: history, interacted: interacted, close: close)
    }
}

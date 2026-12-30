import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

/// A temporary set of references. Clearing the shelf never changes the files.
@MainActor
final class FileShelf: ObservableObject {
    enum SortOrder: String {
        case dateAdded, name
    }

    static let capacity = 40
    let history: ClipboardHistory
    @Published var historyShortcutAvailable = false
    @Published private(set) var files: [URL] = []
    @Published private(set) var message: String?
    private var added: [URL: Date] = [:]
    private var generation = 0
    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        history = ClipboardHistory(pasteboard: pasteboard)
    }

    func dateAdded(_ file: URL) -> Date? { added[file] }

    func sortedFiles(by order: SortOrder) -> [URL] {
        // Swift's stable sort preserves Finder's order within a single drop.
        files.sorted { lhs, rhs in
            switch order {
            case .dateAdded: return (added[lhs] ?? .distantPast) > (added[rhs] ?? .distantPast)
            case .name: return lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
            }
        }
    }

    static func localFile(_ url: URL) -> URL? {
        guard url.isFileURL, (url.host ?? "").isEmpty || url.host == "localhost",
              url.path.hasPrefix("/"), !url.path.contains("\0") else { return nil }
        return url.standardizedFileURL
    }

    func clear() {
        generation &+= 1
        added.removeAll()
        files = []
        message = nil
    }

    func remove(_ file: URL) {
        added[file] = nil
        files.removeAll { $0 == file }
        message = nil
    }

    func add(_ urls: [URL], incomplete: Bool = false, at date: Date = Date()) {
        var next = files
        var rejected = incomplete
        var full = false
        for url in urls {
            guard let file = Self.localFile(url) else {
                rejected = true
                continue
            }
            guard !next.contains(file) else { continue }
            guard next.count < Self.capacity else { full = true; break }
            next.append(file)
            added[file] = date
        }
        if next != files { files = next }
        message = full ? "Shelf full · 40 item limit" : rejected ? "Some files couldn’t be added" : nil
    }

    enum PasteAction { case files, history }

    static func pasteAction(_ key: String?, modifiers: NSEvent.ModifierFlags, historyEnabled: Bool) -> PasteAction? {
        let flags = modifiers.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
        guard key?.lowercased() == "v" else { return nil }
        if flags == .command && historyEnabled { return .history }
        return flags == .control || flags == .command ? .files : nil
    }

    func paste() {
        paste(pasteboard.pasteboardItems ?? [])
    }

    func paste(_ items: [NSPasteboardItem]) {
        // Request only Finder file references, never text or image contents.
        let files = Array(items.lazy.filter { $0.types.contains(.fileURL) }.prefix(Self.capacity + 1))
        let urls = files.compactMap { item -> URL? in
            guard let value = item.string(forType: .fileURL) else { return nil }
            return URL(string: value)
        }
        guard !urls.isEmpty else {
            message = "No files to paste"
            return
        }
        add(urls, incomplete: urls.count < files.count)
    }

    @MainActor private final class Drop {
        var files: [URL?]
        var remaining: Int

        init(count: Int) {
            files = [URL?](repeating: nil, count: count)
            remaining = count
        }
    }

    func receive(_ providers: [NSItemProvider]) -> Bool {
        let type = UTType.fileURL.identifier
        let items = providers.filter { $0.hasItemConformingToTypeIdentifier(type) }
        guard !items.isEmpty else { return false }
        let epoch = generation
        let dropDate = Date()
        let count = min(items.count, Self.capacity)
        // Keep Finder's order even if providers finish out of order.
        let drop = Drop(count: count)
        let overflow = items.count > count
        for (index, item) in items.prefix(count).enumerated() {
            item.loadDataRepresentation(forTypeIdentifier: type) { [weak self] data, _ in
                let url = data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                Task { @MainActor [weak self] in
                    guard let self, self.generation == epoch else { return }
                    drop.files[index] = url
                    drop.remaining -= 1
                    if drop.remaining == 0 {
                        self.add(drop.files.compactMap { $0 }, incomplete: overflow || drop.files.contains(nil), at: dropDate)
                    }
                }
            }
        }
        return true
    }
}

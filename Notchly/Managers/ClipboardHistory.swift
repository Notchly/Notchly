import AppKit
import Carbon.HIToolbox
import Combine
import ImageIO

/// Session-only history. No clipboard contents or file paths go to disk.
@MainActor
final class ClipboardHistory: ObservableObject {
    static let capacity = 10
    private static let imageLimit = 8 * 1024 * 1024
    private static let historyImageLimit = 24 * 1024 * 1024
    private static let textLimit = 256 * 1024

    enum Content: Equatable {
        case text(String)
        case files([URL])
        case image(Data, NSPasteboard.PasteboardType)
    }

    struct Entry: Identifiable {
        let id: UUID
        let content: Content
        let copiedAt: Date
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var accessMessage: String?
    private let pasteboard: NSPasteboard
    private var monitor: Task<Void, Never>?
    private var pendingPaste: Task<Void, Never>?
    private var observedChange = 0
    private var consumedChange: Int?
    private var privateChange: Int?

    /// Never import this explicit local-only copy, including via Capture Now.
    func ignoreCurrentCopy() {
        privateChange = pasteboard.changeCount
    }

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    func setMonitoring(_ enabled: Bool, locked: Bool) {
        guard enabled, !locked else {
            cancelPaste()
            monitor?.cancel()
            monitor = nil
            if !enabled { clear() }
            return
        }
        guard monitor == nil else { return }
        // Ignore copies made before opting in or while the screen was locked.
        observedChange = pasteboard.changeCount
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .milliseconds(400), tolerance: .milliseconds(80))
                } catch { return }
                guard let self else { return }
                self.capture(explicit: false)
            }
        }
    }

    func clear() {
        cancelPaste()
        if monitor != nil { observedChange = pasteboard.changeCount }
        consumedChange = nil
        entries.removeAll()
        accessMessage = nil
    }

    func remove(_ entry: Entry) {
        if entries.first?.id == entry.id { consumedChange = nil }
        entries.removeAll { $0.id == entry.id }
    }

    /// Allow a deliberate paste gesture to capture a copy before the next poll.
    func captureNow() {
        capture(explicit: true)
    }

    // Include a copy made just before the shortcut, without re-reading a
    // cleared clipboard or prompting again when automatic access is restricted.
    func capturePendingChange() {
        capture(explicit: false)
    }

    private func capture(explicit: Bool) {
        guard monitor != nil else { return }
        let change = pasteboard.changeCount
        guard (explicit || change != observedChange), change != consumedChange, change != privateChange else { return }
        observedChange = change
        if #available(macOS 15.4, *) {
            let access = pasteboard.accessBehavior
            if access == .alwaysDeny || (access == .ask && !explicit) {
                accessMessage = "Allow clipboard access in System Settings for automatic history."
                return
            }
        }
        if accessMessage != nil { accessMessage = nil }
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else { return }
        let content = Self.read(items)
        // A provider can change ownership during a read. Never mix two copies.
        guard monitor != nil, pasteboard.changeCount == change else { return }
        consumedChange = change
        if let content { remember(content) }
    }

    private static func read(_ items: [NSPasteboardItem]) -> Content? {
        guard items.count <= FileShelf.capacity, ClipboardPrivacy.canRead(items) else { return nil }
        if items.contains(where: { $0.types.contains(.fileURL) }) {
            let files = items.compactMap { item -> URL? in
                guard let value = item.string(forType: .fileURL), value.utf8.count <= 16_384,
                      let url = URL(string: value) else { return nil }
                return FileShelf.localFile(url)
            }
            return files.count == items.count ? .files(files) : nil
        }
        guard items.count == 1, let item = items.first else { return nil }
        if let type = [NSPasteboard.PasteboardType.png, .tiff].first(where: item.types.contains) {
            guard let data = item.data(forType: type), data.count <= imageLimit,
                  validImage(data, type: type) else { return nil }
            return .image(data, type)
        }
        guard let text = item.string(forType: .string) ?? item.string(forType: .URL),
              text.utf8.count <= textLimit, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return .text(text)
    }

    private static func validImage(_ data: Data, type: NSPasteboard.PasteboardType) -> Bool {
        // Inspect only the header, never decode a full raster in the monitor.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == type.rawValue,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 32_000_000 / height else { return false }
        return true
    }

    private func remember(_ content: Content) {
        var next = entries
        let oldIndex = next.firstIndex { $0.content == content }
        let id = oldIndex.map { next.remove(at: $0).id } ?? UUID()
        next.insert(Entry(id: id, content: content, copiedAt: Date()), at: 0)
        var imageBytes = 0
        entries = Array(next.prefix(Self.capacity).prefix { entry in
            if case .image(let bytes, _) = entry.content { imageBytes += bytes.count }
            return imageBytes <= Self.historyImageLimit
        })
    }

    func cancelPaste() {
        pendingPaste?.cancel()
        pendingPaste = nil
    }

    func pasteAction(for pid: pid_t) -> (() -> Void)? {
        guard pasteboard.name == .general, pid > 1, pid != getpid(), ClipboardPaste.available,
              ClipboardPaste.keyCode != nil, !IsSecureEventInputEnabled() else { return nil }
        return { ClipboardPaste.send(to: pid) }
    }

    @discardableResult
    func restore(_ entry: Entry, thenPaste paste: (() -> Void)? = nil) -> Bool {
        guard monitor != nil, entries.contains(where: { $0.id == entry.id }) else { return false }
        cancelPaste()
        let objects: [NSPasteboardWriting]
        switch entry.content {
        case .text(let text):
            objects = [text as NSString]
        case .files(let urls):
            objects = urls.map { $0 as NSURL }
        case .image(let data, let type):
            let item = NSPasteboardItem()
            guard item.setData(data, forType: type) else { return false }
            objects = [item]
        }
        pasteboard.clearContents()
        guard pasteboard.writeObjects(objects) else {
            accessMessage = "Couldn’t copy this item."
            return false
        }
        observedChange = pasteboard.changeCount
        consumedChange = observedChange
        accessMessage = nil
        remember(entry.content)
        if let paste {
            let change = observedChange
            // Let the nonactivating panel give keyboard focus back to the editor.
            pendingPaste = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.pendingPaste = nil
                guard self.monitor != nil, self.pasteboard.changeCount == change,
                      self.consumedChange == change, !isScreenLocked() else { return }
                paste()
            }
        }
        return true
    }
}

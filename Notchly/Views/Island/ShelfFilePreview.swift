import AppKit
import ImageIO
import Quartz
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

struct ShelfFilePreview: View {
    let url: URL
    let size: CGFloat
    var cacheThumbnail = true
    @Environment(\.displayScale) private var scale
    @State private var preview: (url: URL, image: CGImage)?

    var body: some View {
        let pixels = max(1, Int((size * scale).rounded(.up)))
        Group {
            if let preview, preview.url == url {
                Image(decorative: preview.image, scale: scale)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: url.hasDirectoryPath ? "folder" : "doc")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: 5))
        .task(id: Request(url: url, pixels: pixels)) {
            let image = await ShelfThumbnails.load(url, pixels: pixels, cached: cacheThumbnail)
            guard !Task.isCancelled else { return }
            preview = image.map { (url, $0) }
        }
    }

    private struct Request: Equatable {
        let url: URL
        let pixels: Int
    }
}

private enum ShelfThumbnails {
    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 48
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    static func load(_ url: URL, pixels: Int, cached: Bool) async -> CGImage? {
        guard url.isFileURL, !Task.isCancelled, let file = await metadata(url) else { return nil }
        let key = "\(url.absoluteString)|\(file.modified)|\(file.bytes)|\(pixels)" as NSString
        if cached, let image = cache.object(forKey: key) { return image }
        guard let image = await generate(url, pixels: pixels, canPreview: file.canPreview),
              !Task.isCancelled else { return nil }
        if cached { cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height) }
        return image
    }

    // Check only the supplied reference. Never walk folders or download a cloud file for a row.
    @concurrent
    private static func metadata(_ url: URL) async -> (modified: TimeInterval, bytes: Int, canPreview: Bool)? {
        var file = url
        file.removeAllCachedResourceValues()
        guard let values = try? file.resourceValues(forKeys: [
            .contentModificationDateKey, .fileSizeKey, .isRegularFileKey, .ubiquitousItemDownloadingStatusKey
        ]) else { return nil }
        let available = values.isRegularFile == true && values.ubiquitousItemDownloadingStatus != .notDownloaded
        return (values.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0, values.fileSize ?? 0, available)
    }

    @concurrent
    private static func generate(_ url: URL, pixels: Int, canPreview: Bool) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let size = CGSize(width: pixels, height: pixels)
        if canPreview {
            if let thumbnail = await QuickLookRequest(url, size: size).thumbnail() { return thumbnail }
            guard !Task.isCancelled else { return nil }
            if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true,
               let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: pixels,
                    kCGImageSourceShouldCacheImmediately: true
                ]
                if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) { return image }
            }
        }
        var rect = CGRect(origin: .zero, size: size)
        return NSWorkspace.shared.icon(forFile: url.path).cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}

// Keep the non-Sendable request and its cancellation on the same actor.
private actor QuickLookRequest {
    private let request: QLThumbnailGenerator.Request

    init(_ url: URL, size: CGSize) {
        request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: 1, representationTypes: .thumbnail)
    }

    func thumbnail() async -> CGImage? {
        await withTaskCancellationHandler {
            guard !Task.isCancelled else { return nil }
            return await withCheckedContinuation { continuation in
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { thumbnail, _ in
                    continuation.resume(returning: thumbnail?.cgImage)
                }
            }
        } onCancel: {
            Task { await self.cancel() }
        }
    }

    private func cancel() { QLThumbnailGenerator.shared.cancel(request) }
}

/// Keep Quick Look alive when moving the pointer away collapses the shelf.
@MainActor
enum ShelfQuickLook {
    private static var current: PreviewPanel?

    static func show(_ url: URL) {
        guard url.isFileURL, !isScreenLocked(),
              let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        else { return }
        let area = screen.visibleFrame
        let size = CGSize(width: min(760, area.width * 0.85), height: min(540, area.height * 0.8))
        let panel = current ?? PreviewPanel(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false
        )
        if current == nil {
            guard let preview = QLPreviewView(frame: panel.contentLayoutRect, style: .normal) else { return }
            preview.autostarts = false
            preview.shouldCloseWithWindow = true
            panel.contentView = preview
            panel.isReleasedWhenClosed = false
            panel.isRestorable = false
            panel.hidesOnDeactivate = false
            panel.level = .floating
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
            current = panel
        }
        if !panel.isVisible || panel.screen != screen {
            panel.setContentSize(size)
            panel.setFrameOrigin(CGPoint(x: area.midX - panel.frame.width / 2, y: area.midY - panel.frame.height / 2))
        }
        panel.title = url.lastPathComponent
        (panel.contentView as? QLPreviewView)?.previewItem = url as NSURL
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    static func close() { current?.close() }

    private final class PreviewPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }

        override func sendEvent(_ event: NSEvent) {
            if event.type == .keyDown && event.keyCode == 53 {
                close()
                return
            }
            super.sendEvent(event)
        }

        override func close() {
            if current === self { current = nil }
            super.close()
        }
    }
}

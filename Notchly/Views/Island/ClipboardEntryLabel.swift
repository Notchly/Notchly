import ImageIO
import SwiftUI

struct ClipboardEntryLabel: View {
    let entry: ClipboardHistory.Entry
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            preview.frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 4) {
                    Text(kind)
                    Text("·")
                    Text(entry.copiedAt, style: .time)
                }
                .font(.caption)
                .foregroundStyle(selected ? Color(nsColor: .alternateSelectedControlTextColor).opacity(0.85) : Color(nsColor: .secondaryLabelColor))
            }
        }
    }

    private var title: String {
        switch entry.content {
        case .text(let text):
            return text.prefix(160).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        case .files(let urls):
            let name = urls.first?.lastPathComponent ?? "Files"
            return urls.count > 1 ? "\(name) + \(urls.count - 1) more" : name
        case .image(let bytes, _):
            return "Image  ·  " + ByteCountFormatter.string(fromByteCount: Int64(bytes.count), countStyle: .file)
        }
    }

    private var kind: String {
        switch entry.content {
        case .text: "Text"
        case .files(let urls): urls.count == 1 ? "File" : "\(urls.count) files"
        case .image(_, let type): type == .png ? "PNG" : "TIFF"
        }
    }

    @ViewBuilder private var preview: some View {
        switch entry.content {
        case .text:
            Image(systemName: "doc.plaintext")
                .font(.title2)
                .foregroundStyle(selected ? Color(nsColor: .alternateSelectedControlTextColor) : Color(nsColor: .secondaryLabelColor))
        case .files(let urls):
            if let file = urls.first { ShelfFilePreview(url: file, size: 28, cacheThumbnail: false) }
        case .image(let data, _):
            ClipboardThumbnail(data: data)
        }
    }
}

private struct ClipboardThumbnail: View {
    let data: Data
    @State private var thumbnail: CGImage?

    var body: some View {
        Group {
            if let thumbnail {
                Image(decorative: thumbnail, scale: 2)
                    .resizable().scaledToFit()
                    .clipShape(.rect(cornerRadius: 5))
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .task {
            let image = await Self.downsample(data)
            if !Task.isCancelled { thumbnail = image }
        }
    }

    @concurrent
    private static func downsample(_ data: Data) async -> CGImage? {
        guard !Task.isCancelled, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }
}

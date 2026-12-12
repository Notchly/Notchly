import Foundation
import CoreGraphics
import ImageIO

nonisolated enum WallpaperSnapshot {
    static func isTemporaryArtwork(_ url: URL, in directory: URL) -> Bool {
        guard url.isFileURL,
              url.standardizedFileURL.deletingLastPathComponent() == directory.standardizedFileURL else { return false }
        let name = url.lastPathComponent
        return name.hasPrefix("artwork-") || name.hasPrefix("transition-")
    }

    static func hasContent(_ image: CGImage) -> Bool {
        guard let pixels = sampledPixels(from: image) else { return false }
        var reference: Int?
        for index in stride(from: 0, to: pixels.count, by: 4) where pixels[index + 3] > 0 {
            if let reference {
                for channel in 0..<3 where abs(Int(pixels[index + channel]) - Int(pixels[reference + channel])) > 2 {
                    return true
                }
            } else {
                reference = index
            }
        }
        return false
    }

    static func canRestore(from url: URL, checkForPlaceholder: Bool = false) -> Bool {
        guard url.isFileURL,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 64
              ] as CFDictionary) else { return false }
        return !checkForPlaceholder || hasContent(image)
    }

    private static func sampledPixels(from image: CGImage) -> [UInt8]? {
        let sampleSide = 12
        let bytesPerRow = sampleSide * 4
        var pixels = [UInt8](
            repeating: 0,
            count: sampleSide * bytesPerRow
        )
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        let didDraw = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let address = bytes.baseAddress,
                  let context = CGContext(
                      data: address,
                      width: sampleSide,
                      height: sampleSide,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return false
            }

            context.interpolationQuality = .medium
            context.draw(
                image,
                in: CGRect(x: 0, y: 0, width: sampleSide, height: sampleSide)
            )
            return true
        }

        return didDraw ? pixels : nil
    }
}

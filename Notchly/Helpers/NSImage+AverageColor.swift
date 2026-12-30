//
//  NSImage+AverageColor.swift
//  DynamicIsland
//
//  Created by n0xbyte on 19.03.2026.
//

import AppKit
import ImageIO

struct PreparedArtworkImages: @unchecked Sendable {
    let displayImage: CGImage
    let wallpaperImage: CGImage
    let averageColor: ArtworkAverageColor?
}

struct ArtworkAverageColor: Sendable {
    let red: CGFloat
    let green: CGFloat
    let blue: CGFloat
}

nonisolated enum ArtworkImageProcessor {
    static func prepare(base64: String, requireSquare: Bool = false) -> PreparedArtworkImages? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        return prepare(data: data, requireSquare: requireSquare)
    }

    static func prepare(data: Data, requireSquare: Bool = false) -> PreparedArtworkImages? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        if requireSquare {
            // Check before downsampling. Cropping a video still in the view makes it look like a cover.
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  abs(width - height) <= max(width, height) / 10 else { return nil }
        }

        // Decode only the largest image we need, and finish decoding on the artwork queue.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let wallpaperImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let displayImage = resized(wallpaperImage, maximumPixelSize: 96)

        return PreparedArtworkImages(
            displayImage: displayImage,
            wallpaperImage: wallpaperImage,
            averageColor: averageColor(of: displayImage)
        )
    }

    private static func resized(_ sourceImage: CGImage, maximumPixelSize: CGFloat) -> CGImage {
        let sourceSize = CGSize(width: sourceImage.width, height: sourceImage.height)
        let longestSide = max(sourceSize.width, sourceSize.height)
        guard longestSide > maximumPixelSize else { return sourceImage }

        let scale = maximumPixelSize / longestSide
        let targetSize = CGSize(
            width: max(1, floor(sourceSize.width * scale)),
            height: max(1, floor(sourceSize.height * scale))
        )

        guard let context = CGContext(
            data: nil,
            width: Int(targetSize.width),
            height: Int(targetSize.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return sourceImage
        }

        context.interpolationQuality = .high
        context.draw(sourceImage, in: CGRect(origin: .zero, size: targetSize))
        return context.makeImage() ?? sourceImage
    }

    private static func averageColor(of image: CGImage) -> ArtworkAverageColor? {
        guard let context = CGContext(
            data: nil,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return withExtendedLifetime(context) {
            guard let bitmap = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
            return ArtworkAverageColor(
                red: CGFloat(bitmap[0]) / 255.0,
                green: CGFloat(bitmap[1]) / 255.0,
                blue: CGFloat(bitmap[2]) / 255.0
            )
        }
    }
}

extension NSColor {
    var boostedForWaveform: NSColor {
        guard let rgb = usingColorSpace(.deviceRGB) else { return self }

        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0

        rgb.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)

        if saturation < 0.12 {
            let white = min(max(brightness, 0.72), 0.92)
            return NSColor(white: white, alpha: 1)
        }

        return NSColor(
            hue: hue,
            saturation: max(0.55, saturation),
            brightness: max(0.75, brightness),
            alpha: 1
        )
    }

}

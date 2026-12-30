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

nonisolated enum AerialWallpaper {
    typealias Dictionary = [String: Any]

    static func store(_ data: Data) -> Dictionary? {
        (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? Dictionary
    }

    private static func configuration(_ desktop: Dictionary, provider: String) -> Dictionary? {
        guard let content = desktop["Content"] as? Dictionary,
              let choices = content["Choices"] as? [Dictionary], choices.count == 1,
              choices[0]["Provider"] as? String == "com.apple.wallpaper.choice." + provider,
              let data = choices[0]["Configuration"] as? Data else { return nil }
        return store(data)
    }

    static func asset(in desktop: Dictionary) -> String? {
        guard let id = configuration(desktop, provider: "aerials")?["assetID"] as? String,
              UUID(uuidString: id) != nil else { return nil }
        return id
    }

    static func desktop(in store: Dictionary, display: String) -> Dictionary? {
        let displays = store["Displays"] as? Dictionary
        for entry in [displays?[display], store["AllSpacesAndDisplays"], store["SystemDefault"]] {
            if let entry = entry as? Dictionary, let desktop = entry["Desktop"] as? Dictionary,
               desktop["Content"] != nil { return desktop }
        }
        return nil
    }

    static func image(in desktop: Dictionary) -> URL? {
        guard let config = configuration(desktop, provider: "image"),
              let url = config["url"] as? Dictionary,
              let relative = url["relative"] as? String else { return nil }
        return URL(string: relative)?.standardizedFileURL
    }

    static func restoring(_ current: Dictionary, from previous: Dictionary,
                          replacements: [URL: Dictionary]) -> Dictionary? {
        var result = current
        var changed = false
        for (key, value) in current {
            guard let item = value as? Dictionary else { continue }
            let old = previous[key] as? Dictionary
            if key == "Desktop" {
                guard let url = image(in: item), let fallback = replacements[url] else { continue }
                if let old, old["Content"] != nil {
                    result[key] = old
                } else {
                    result[key] = fallback
                }
                changed = true
            } else if key != "Idle", let restored = restoring(item, from: old ?? [:], replacements: replacements) {
                result[key] = restored
                changed = true
            }
        }
        return changed ? result : nil
    }
}

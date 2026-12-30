import ImageIO
import SwiftUI

@MainActor
func testArtworkBackdropCoverage() {
    for (width, height) in [(640, 480), (1024, 600), (1280, 720), (1512, 982), (2560, 1080), (900, 1600)] {
        let screen = CGSize(width: width, height: height)
        let layout = LockScreenPlayerLayout(screenSize: screen)
        let scale = layout.scale
        let panel = layout.panelSize
        let halfHeight = LockScreenPlayerLayout.playerSize.height * scale / 2
        let artAndGap = (layout.artworkSize + LockScreenPlayerLayout.artworkGap) * scale
        precondition(layout.topInset >= screen.height * 0.25)
        precondition(layout.topInset + panel.height <= screen.height * 0.85)
        precondition(layout.compactY >= halfHeight && layout.compactY <= layout.expandedY)
        precondition(layout.expandedY + halfHeight <= panel.height)
        precondition(layout.expandedY - halfHeight - artAndGap >= 0)
        precondition(layout.artworkSize > 0 && layout.artworkSize * scale <= panel.width)
        precondition(panel.width <= screen.width && LockScreenPlayerLayout.playerSize.width * scale <= panel.width)
    }

    func bitmap(width: Int, height: Int) -> CGContext {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
    }

    let source = bitmap(width: 96, height: 96)
    source.setFillColor(red: 0.9, green: 0.4, blue: 0.2, alpha: 1)
    source.fill(CGRect(x: 0, y: 0, width: 96, height: 96))

    func wallpaper(width: Int, height: Int) -> NSBitmapImageRep {
        let size = CGSize(width: width, height: height)
        guard let data = LockScreenBackdropRenderer.jpeg(artwork: source.makeImage()!, size: size),
              let jpeg = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(jpeg) as String? == "public.jpeg",
              let image = CGImageSourceCreateImageAtIndex(jpeg, 0, nil)
        else { preconditionFailure("Expected a decodable wallpaper JPEG") }
        return NSBitmapImageRep(cgImage: image)
    }

    for (width, height) in [(1512, 982), (1280, 720), (540, 960), (980, 360)] {
        let full = wallpaper(width: width, height: height)
        precondition(full.pixelsWide == width && full.pixelsHigh == height)
        for x in [0, width / 2, width - 1] {
            for y in [0, height / 2, height - 1] {
                let color = full.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                precondition(color.alphaComponent == 1 && color.redComponent > 0.6)
            }
        }

        let artwork = NSImage(cgImage: source.makeImage()!, size: .zero)
        let view = LockScreenArtworkBackdrop(artwork: artwork)
            .frame(width: CGFloat(width), height: CGFloat(height))
        guard let image = ImageRenderer(content: view).cgImage else {
            preconditionFailure("Unable to render lock screen fallback")
        }
        let fallback = NSBitmapImageRep(cgImage: image)
        func alpha(_ x: Int, _ y: Int) -> CGFloat { fallback.colorAt(x: x, y: y)!.alphaComponent }
        for x in [0, width / 2, width - 1] {
            precondition(alpha(x, 12) == 0 && alpha(x, height - 12) == 0)
            precondition(alpha(x, height / 2) == 1)
        }
        let layout = LockScreenPlayerLayout(screenSize: CGSize(width: width, height: height))
        precondition(alpha(width / 2, Int(layout.topInset) - 4) == 0)
        precondition(alpha(width / 2, Int(layout.topInset + layout.panelSize.height) + 4) == 0)
        let feather = alpha(width / 2, Int(layout.topInset + CGFloat(height) * 0.04))
        precondition(feather > 0.1 && feather < 0.9)
    }

    let large = wallpaper(width: 4096, height: 2160)
    precondition(large.pixelsWide == 2048 && large.pixelsHigh == 1080)
    precondition(LockScreenBackdropRenderer.jpeg(artwork: source.makeImage()!, size: .zero) == nil)

    // Transparent pixels inherit the cover color. A narrow edge stripe must
    // survive a landscape fill, proving that blur didn't add any extra zoom.
    source.clear(CGRect(x: 0, y: 0, width: 48, height: 96))
    let transparent = wallpaper(width: 755, height: 493)
    precondition(transparent.colorAt(x: 0, y: 246)!.usingColorSpace(.sRGB)!.redComponent > 0.5)
    source.setFillColor(red: 0.1, green: 0.3, blue: 1, alpha: 1)
    source.fill(CGRect(x: 0, y: 0, width: 6, height: 96))
    let striped = wallpaper(width: 755, height: 493)
    let left = striped.colorAt(x: 0, y: 246)!.usingColorSpace(.sRGB)!
    let right = striped.colorAt(x: 754, y: 246)!.usingColorSpace(.sRGB)!
    precondition(left.blueComponent > left.redComponent && right.redComponent > right.blueComponent)
    print("Full-screen JPEG, clamped blur, transparent edges and native UI clearance passed.")
}

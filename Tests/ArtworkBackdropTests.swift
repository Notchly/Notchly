import SwiftUI

@MainActor
func testArtworkBackdropCoverage() {
    func bitmap(width: Int, height: Int) -> CGContext {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
    }

    let source = bitmap(width: 96, height: 96)
    source.setFillColor(red: 0.9, green: 0.4, blue: 0.2, alpha: 1)
    source.fill(CGRect(x: 0, y: 0, width: 96, height: 96))

    func checkCoverage(width: Int, height: Int, expectColor: Bool) {
        let artwork = NSImage(cgImage: source.makeImage()!, size: NSSize(width: 96, height: 96))
        let view = LockScreenArtworkBackdrop(artwork: artwork)
            .frame(width: CGFloat(width), height: CGFloat(height))
        guard let image = ImageRenderer(content: view).cgImage else {
            preconditionFailure("Unable to render lock screen backdrop")
        }
        let context = bitmap(width: width, height: height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
        for offset in stride(from: 0, to: width * height * 4, by: 4) {
            precondition(pixels[offset + 3] == 255, "Transparent artwork background")
            if expectColor {
                precondition(pixels[offset] > 0, "Blank artwork region")
            }
        }
    }
    for (width, height) in [(756, 491), (960, 540), (540, 960), (980, 360)] {
        checkCoverage(width: width, height: height, expectColor: true)
    }
    source.clear(CGRect(x: 0, y: 0, width: 48, height: 96))
    checkCoverage(width: 755, height: 493, expectColor: false)
    print("Full-screen artwork coverage checks passed.")
}

import Accelerate
import ImageIO
import SwiftUI

/// Called from the wallpaper rendering queue. Keep work bounded on large displays
/// and avoid relying on a GPU context being available while the screen is locked.
nonisolated enum LockScreenBackdropRenderer {
    static func jpeg(artwork: CGImage, size: CGSize) -> Data? {
        guard size.width.isFinite, size.height.isFinite, size.width >= 1, size.height >= 1,
              !Task.isCancelled else { return nil }
        let outputScale = min(1, 2048 / max(size.width, size.height))
        let width = max(1, Int((size.width * outputScale).rounded()))
        let height = max(1, Int((size.height * outputScale).rounded()))
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        guard let source = bitmap(width: width, height: height),
              let target = bitmap(width: width, height: height),
              let swatch = bitmap(width: 1, height: 1),
              let pixel = swatch.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        // The pointers in the swatch and vImage buffers borrow the contexts' storage.
        defer { withExtendedLifetime((swatch, source, target)) {} }

        // Composite transparent margins over the cover's own average color.
        swatch.draw(artwork, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let alpha = max(1, CGFloat(pixel[3]))
        source.setFillColor(red: CGFloat(pixel[0]) / alpha, green: CGFloat(pixel[1]) / alpha,
                            blue: CGFloat(pixel[2]) / alpha, alpha: 1)
        source.fill(bounds)
        let scale = max(bounds.width / CGFloat(artwork.width), bounds.height / CGFloat(artwork.height))
        let w = CGFloat(artwork.width) * scale
        let h = CGFloat(artwork.height) * scale
        source.draw(artwork, in: CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2,
                                        width: w, height: h))

        // Three box passes approximate a Gaussian. Extend edges instead of
        // zooming in further to hide the blur's transparent border.
        let kernel = UInt32((min(bounds.width, bounds.height) * 0.055).rounded()) * 2 + 1
        var input = buffer(source)
        var output = buffer(target)
        for _ in 0..<3 {
            guard !Task.isCancelled,
                  vImageBoxConvolve_ARGB8888(&input, &output, nil, 0, 0, kernel, kernel, nil,
                                             vImage_Flags(kvImageEdgeExtend)) == kvImageNoError else { return nil }
            swap(&input, &output)
        }
        target.setFillColor(gray: 0, alpha: 0.18)
        target.fill(bounds)
        guard !Task.isCancelled, let result = target.makeImage(),
              let data = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, result, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private static func bitmap(width: Int, height: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        return context
    }

    private static func buffer(_ context: CGContext) -> vImage_Buffer {
        vImage_Buffer(data: context.data, height: vImagePixelCount(context.height),
                      width: vImagePixelCount(context.width), rowBytes: context.bytesPerRow)
    }
}

/// Used only when the original wallpaper cannot be safely restored. This layer
/// sits above macOS, so leave the native clock, status and login areas clear.
struct LockScreenArtworkBackdrop: View {
    let artwork: NSImage

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let scale = max(size.width, size.height, 320) / 320
            let width = size.width / scale
            let height = size.height / scale
            Image(nsImage: artwork)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipped()
                .background(Color.black)
                .blur(radius: min(width, height) * 0.055, opaque: true)
                .brightness(-0.10)
                .drawingGroup(opaque: true)
                .scaleEffect(scale)
                .frame(width: size.width, height: size.height)
                .mask { systemMask(size: size) }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func systemMask(size: CGSize) -> some View {
        let layout = LockScreenPlayerLayout(screenSize: size)
        let height = max(size.height, 1)
        let side = max(0.15, 0.5 - max(230, height * 0.26) / max(size.width, 1))
        let top = layout.topInset / height
        let bottom = (layout.topInset + layout.panelSize.height) / height
        return ZStack {
            verticalMask(top: top, bottom: bottom)
            LinearGradient(stops: [
                .init(color: .white, location: side - 0.12),
                .init(color: .clear, location: side),
                .init(color: .clear, location: 1 - side),
                .init(color: .white, location: 1 - side + 0.12)
            ], startPoint: .leading, endPoint: .trailing)
        }
        .mask { verticalMask(top: min(0.12, 48 / height), bottom: 1 - min(0.14, 64 / height)) }
    }

    private func verticalMask(top: CGFloat, bottom: CGFloat) -> LinearGradient {
        LinearGradient(stops: [
            .init(color: .clear, location: top),
            .init(color: .white, location: top + 0.08),
            .init(color: .white, location: bottom - 0.08),
            .init(color: .clear, location: bottom)
        ], startPoint: .top, endPoint: .bottom)
    }
}

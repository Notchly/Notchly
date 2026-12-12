import SwiftUI

struct LockScreenArtworkBackdrop: View {
    let artwork: NSImage

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let scale = max(size.width, size.height, 320) / 320
            let width = size.width / scale
            let height = size.height / scale
            let radius = min(width, height) * 0.08
            Image(nsImage: artwork)
                .resizable()
                .scaledToFill()
                .frame(width: width + 4 * radius, height: height + 4 * radius)
                .clipped()
                .background(Color.black)
                .blur(radius: radius, opaque: true)
                .brightness(-0.12)
                .frame(width: width, height: height)
                .clipped()
                .drawingGroup(opaque: true)
                .scaleEffect(scale)
                .frame(width: size.width, height: size.height)
        }
        .ignoresSafeArea()
    }
}

import Foundation
import CoreGraphics
import ImageIO

func testWallpaperSnapshots() throws {
    let context = CGContext(
        data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 48 * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let bounds = CGRect(x: 0, y: 0, width: 48, height: 48)
    context.clear(bounds)
    precondition(!WallpaperSnapshot.hasContent(context.makeImage()!))

    context.setFillColor(red: 45.0 / 255, green: 45.0 / 255, blue: 49.0 / 255, alpha: 1)
    context.fill(bounds)
    let placeholder = context.makeImage()!
    precondition(!WallpaperSnapshot.hasContent(placeholder))

    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    defer { try? FileManager.default.removeItem(at: url) }
    precondition(!WallpaperSnapshot.canRestore(from: url))
    let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, placeholder, nil)
    precondition(CGImageDestinationFinalize(destination))
    precondition(WallpaperSnapshot.canRestore(from: url))
    precondition(!WallpaperSnapshot.canRestore(from: url, checkForPlaceholder: true))

    context.setFillColor(gray: 0.06, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 24, height: 48))
    let wallpaper = context.makeImage()!
    precondition(WallpaperSnapshot.hasContent(wallpaper))
    let valid = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(valid, wallpaper, nil)
    precondition(CGImageDestinationFinalize(valid))
    precondition(WallpaperSnapshot.canRestore(from: url, checkForPlaceholder: true))
    let directory = url.deletingLastPathComponent().appendingPathComponent("LockScreenWallpaper", isDirectory: true)
    let managed = directory.appendingPathComponent("artwork-example.jpg")
    let personal = url.deletingLastPathComponent().appendingPathComponent("artwork-example.jpg")
    precondition(WallpaperSnapshot.isTemporaryArtwork(managed, in: directory))
    precondition(!WallpaperSnapshot.isTemporaryArtwork(personal, in: directory))
    precondition(!WallpaperSnapshot.isTemporaryArtwork(directory.appendingPathComponent("original-1.png"), in: directory))
    print("Legacy wallpaper recovery checks passed.")
}

@MainActor
func testLockScreenTransitions() {
    let model = LockScreenOverlayModel()
    model.state = .locked
    model.prefersExpandedArtwork = true
    model.syncExpandedArtwork(available: true)
    precondition(model.showsArtworkBackdrop)
    model.prefersExpandedArtwork = false
    model.syncExpandedArtwork(available: true)
    precondition(!model.showsArtworkBackdrop)

    model.prefersExpandedArtwork = true
    for _ in 0..<20 {
        model.state = .locked
        model.syncExpandedArtwork(available: false)
        precondition(!model.showsArtworkBackdrop)
        model.syncExpandedArtwork(available: true)
        precondition(model.showsArtworkBackdrop)
        model.state = .music
        precondition(!model.showsArtworkBackdrop)
        model.syncExpandedArtwork(available: false)
        precondition(model.isArtworkExpanded && !model.showsArtworkBackdrop)
        model.isArtworkExpanded = false
        model.syncExpandedArtwork(available: true)
        precondition(!model.isArtworkExpanded && !model.showsArtworkBackdrop)
    }
    print("Lock, collapse, unlock, late update and relock checks passed.")
}

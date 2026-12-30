import Foundation
import AppKit
import CoreGraphics
import ImageIO

func testTemporaryWallpaper() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folder = root.appendingPathComponent("wallpapers")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let source = root.appendingPathComponent("original.jpg")
    let other = root.appendingPathComponent("new.jpg")
    let color = NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 1)
    let bitmap = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let jpeg = LockScreenBackdropRenderer.jpeg(artwork: bitmap.makeImage()!, size: CGSize(width: 80, height: 60))!
    try jpeg.write(to: source)
    try jpeg.write(to: other)
    var wallpapers: [String: TemporaryWallpaper.Selection] = [:]
    let original = TemporaryWallpaper.Selection(url: source, options: [.allowClipping: false, .fillColor: color])
    var state = TemporaryWallpaper(directory: folder)
    func apply(_ display: String, supported: Bool = true) throws -> Bool {
        try state.apply(jpeg, display: display, current: wallpapers[display] ?? original, supportsImage: supported) { selection in
            precondition(fm.fileExists(atPath: folder.appendingPathComponent("active-wallpapers.json").path))
            wallpapers[display] = selection
        }
    }

    let dynamic = try apply("dynamic", supported: false)
    precondition(!dynamic && !state.pending && wallpapers.isEmpty)
    for display in ["one", "two"] {
        let applied = try apply(display)
        precondition(applied && wallpapers[display]?.url != source)
    }
    var images = Set<URL>()
    for _ in 0..<6 {
        _ = try apply("one")
        images.insert(wallpapers["one"]!.url)
    }
    precondition(images.count == 2)

    // macOS may still return the original on the first read after a rapid
    // collapse, then commit the pending wallpaper change a moment later.
    state.restore(confirm: false, current: { _ in source }) { _,_ in preconditionFailure("Premature restore") }
    precondition(state.pending && state.owns(wallpapers["one"]?.url, on: "one"))
    precondition(!state.owns(wallpapers["one"]?.url, on: "two"))

    // Simulate process exit with one disconnected display and one failed restore.
    state = TemporaryWallpaper(directory: folder)
    state.restore(current: { $0 == "two" ? nil : wallpapers[$0]?.url }) { _,_ in throw CocoaError(.fileWriteUnknown) }
    precondition(state.pending)
    state.restore(current: { $0 == "two" ? nil : wallpapers[$0]?.url }) { wallpapers[$0] = $1 }
    precondition(state.pending && wallpapers["one"]?.url == source.standardizedFileURL)
    precondition(wallpapers["one"]?.options[.allowClipping] as? Bool == false)
    precondition(wallpapers["one"]?.options[.fillColor] as? NSColor == color)
    precondition(images.allSatisfy { !fm.fileExists(atPath: $0.path) })
    state.restore(current: { wallpapers[$0]?.url }) { wallpapers[$0] = $1 }
    precondition(!state.pending && wallpapers["two"]?.url == source.standardizedFileURL)

    _ = try apply("one")
    wallpapers["one"] = .init(url: other, options: [:])
    let changed = try apply("one")
    precondition(!changed)
    state.restore(current: { wallpapers[$0]?.url }) { _,_ in preconditionFailure("Replaced a user-selected image") }
    precondition(!state.pending && wallpapers["one"]?.url == other)
    state.beginLock()
    _ = try apply("one")
    state.restore(current: { wallpapers[$0]?.url }) { wallpapers[$0] = $1 }
    precondition(!state.pending && wallpapers["one"]?.url == other.standardizedFileURL)
    print("Temporary wallpaper swaps, original settings, relaunch, reconnect and user changes passed.")
}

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

func testAerialWallpaperRestoration() throws {
    typealias Store = AerialWallpaper.Dictionary
    func desktop(_ provider: String, _ value: Store) throws -> Store {
        let config = try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        return ["Content": ["Choices": [["Provider": "com.apple.wallpaper.choice." + provider, "Configuration": config]]]]
    }
    let asset = UUID().uuidString
    let aerial = try desktop("aerials", ["assetID": asset])
    let file = URL(fileURLWithPath: "/tmp/Notchly Test/artwork-1-0.jpg")
    let artwork = try desktop("image", ["url": ["relative": file.absoluteString]])
    let userFile = URL(fileURLWithPath: "/tmp/Personal/artwork-1-0.jpg")
    let personal = try desktop("image", ["url": ["relative": userFile.absoluteString]])
    let original: Store = ["Displays": ["main": ["Desktop": aerial], "other": ["Desktop": aerial]]]
    let live: Store = ["Displays": ["main": ["Desktop": artwork, "Idle": personal], "other": ["Desktop": personal]],
                       "Spaces": ["one": ["Default": ["Desktop": artwork]]]]
    let replacements = [file: aerial]
    guard let updated = AerialWallpaper.restoring(live, from: original, replacements: replacements),
          let main = AerialWallpaper.desktop(in: updated, display: "main"),
          let other = AerialWallpaper.desktop(in: updated, display: "other"),
          let displays = updated["Displays"] as? Store,
          let mainDisplay = displays["main"] as? Store,
          let idle = mainDisplay["Idle"] as? Store else { preconditionFailure("Missing wallpaper entry") }
    precondition(AerialWallpaper.asset(in: main) == asset)
    precondition(AerialWallpaper.image(in: other) == userFile)
    precondition(AerialWallpaper.image(in: idle) == userFile)
    precondition(AerialWallpaper.restoring(updated, from: original, replacements: replacements) == nil)
    precondition(AerialWallpaper.restoring(live, from: original, replacements: [:]) == nil)
    precondition(AerialWallpaper.store(Data()) == nil)
    print("Aerial restoration, Space and unrelated wallpaper checks passed.")
}

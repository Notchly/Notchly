import AppKit
import Combine
import SkyLightWindow
import SwiftUI

@MainActor
final class LockScreenWallpaperManager {
    private lazy var temporary = TemporaryWallpaper(directory: directory)
    private var panels: [String: NSPanel] = [:]
    private var subscription: AnyCancellable?
    private var render: Task<Void, Never>?
    private var retry: Task<Void, Never>?

    func show(
        model: LockScreenOverlayModel,
        musicManager: MusicManager,
        settingsManager: SettingsManager
    ) {
        guard model.state == .locked else { return }
        if subscription == nil {
            temporary.beginLock()
            subscription = Publishers.CombineLatest4(
                model.$isArtworkExpanded, musicManager.$wallpaperArtworkRevision,
                settingsManager.$showMusic, musicManager.nowPlayingAvailability
            )
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.update(model: model, music: musicManager, settings: settingsManager)
            }
        } else {
            update(model: model, music: musicManager, settings: settingsManager)
        }
    }

    private func update(model: LockScreenOverlayModel, music: MusicManager, settings: SettingsManager) {
        guard subscription != nil, model.state == .locked else { return }
        render?.cancel()
        retry?.cancel()
        guard model.showsArtworkBackdrop, settings.showMusic, music.hasNowPlayingContent,
              let image = music.wallpaperArtworkImage else {
            clearArtwork()
            return
        }
        let revision = music.wallpaperArtworkRevision
        let identity = music.wallpaperArtworkIdentity
        guard identity == music.currentTrackIdentity else { return }

        let screens = NSScreen.screens
        let connected = Set(screens.compactMap(DisplayPlacement.identifier))
        for id in panels.keys.filter({ !connected.contains($0) }) {
            panels.removeValue(forKey: id)?.close()
        }
        render = Task { [weak self] in
            // A lock notification can precede the WindowServer lock flag.
            for _ in 0..<10 {
                if isScreenLocked() { break }
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
            }
            guard let self, !Task.isCancelled, model.showsArtworkBackdrop else { return }
            let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            let store = (try? Data(contentsOf: self.storeURL)).flatMap(AerialWallpaper.store)
            var applied: [(String, NSScreen)] = []
            for screen in screens {
                guard let id = DisplayPlacement.identifier(for: screen) else { continue }
                let desktop = store.flatMap { AerialWallpaper.desktop(in: $0, display: id) }
                // NSWorkspace cannot recreate an aerial, rotation or other dynamic provider.
                let supported = desktop == nil || desktop.flatMap(AerialWallpaper.image) != nil
                let pixels = CGSize(width: screen.frame.width * screen.backingScaleFactor,
                                    height: screen.frame.height * screen.backingScaleFactor)
                let jpeg = await Self.renderArtwork(source, size: pixels)
                guard !Task.isCancelled, model.showsArtworkBackdrop, settings.showMusic,
                      music.hasNowPlayingContent, music.wallpaperArtworkRevision == revision,
                      music.currentTrackIdentity == identity else { return }
                if isScreenLocked(), let jpeg, self.apply(jpeg, to: screen, display: id, supported: supported) {
                    applied.append((id, screen))
                    self.panels.removeValue(forKey: id)?.close()
                } else {
                    self.showFallback(image: image, on: screen, id: id)
                }
            }
            guard !applied.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, model.showsArtworkBackdrop, settings.showMusic,
                  music.hasNowPlayingContent, music.wallpaperArtworkRevision == revision,
                  music.currentTrackIdentity == identity else { return }
            for (id, screen) in applied where !self.temporary.owns(self.workspace.desktopImageURL(for: screen), on: id) {
                self.showFallback(image: image, on: screen, id: id)
            }
        }
    }

    @concurrent
    private static func renderArtwork(_ artwork: CGImage?, size: CGSize) async -> Data? {
        guard let artwork, !Task.isCancelled else { return nil }
        return LockScreenBackdropRenderer.jpeg(artwork: artwork, size: size)
    }

    private func apply(_ jpeg: Data, to screen: NSScreen, display: String, supported: Bool) -> Bool {
        guard let url = workspace.desktopImageURL(for: screen) else { return false }
        let current = TemporaryWallpaper.Selection(url: url, options: workspace.desktopImageOptions(for: screen) ?? [:])
        do {
            return try temporary.apply(jpeg, display: display, current: current, supportsImage: supported) { selection in
                try workspace.setDesktopImageURL(selection.url, for: screen, options: selection.options)
            }
        } catch {
            NSLog("[Notchly] Temporary wallpaper unavailable. Using the lock-screen overlay.")
            return false
        }
    }

    // Only unsupported wallpaper providers need a floating backdrop. Its alpha
    // mask leaves the system clock, menu bar and authentication controls exposed.
    private func showFallback(image: NSImage, on screen: NSScreen, id: String) {
        let view = LockScreenArtworkBackdrop(artwork: image).allowsHitTesting(false).accessibilityHidden(true)
        if let panel = panels[id], let host = panel.contentView as? NSHostingView<AnyView> {
            host.rootView = AnyView(view)
            panel.setFrame(screen.frame, display: true)
            return
        }
        let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.canBecomeVisibleWithoutLogin = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.fullScreenAuxiliary, .stationary, .canJoinAllSpaces, .ignoresCycle]
        panel.level = .init(rawValue: Int(Int32.max - 4))
        let host = NSHostingView(rootView: AnyView(view))
        host.sizingOptions = []
        panel.contentView = host
        SkyLightOperator.shared.delegateWindow(panel)
        panels[id] = panel
        panel.orderFrontRegardless()
        panel.setFrame(screen.frame, display: true)
    }

    func hide() {
        subscription = nil
        clearArtwork()
    }

    private func clearArtwork() {
        render?.cancel()
        render = nil
        for panel in panels.values { panel.close() }
        panels.removeAll()
        restore()
    }

    func recoverWhenIdle() {
        guard subscription == nil, temporary.pending else { return }
        restore()
    }

    private func restore() {
        retry?.cancel()
        guard temporary.pending else { return }
        restoreConnectedDisplays(confirm: false)
        retry = Task { [weak self] in
            for delay in [350, 800, 1800] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let self, self.temporary.pending else { return }
                self.restoreConnectedDisplays(confirm: delay >= 800)
            }
        }
    }

    private func restoreConnectedDisplays(confirm: Bool) {
        let screens = NSScreen.screens
        func screen(_ id: String) -> NSScreen? {
            screens.first { DisplayPlacement.identifier(for: $0) == id }
        }
        temporary.restore(confirm: confirm) { id in
            screen(id).flatMap { workspace.desktopImageURL(for: $0) }
        } set: { id, selection in
            guard let target = screen(id) else { throw CocoaError(.fileNoSuchFile) }
            try workspace.setDesktopImageURL(selection.url, for: target, options: selection.options)
        }
    }

    private func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    // Compatibility with recovery records from earlier releases.
    private let workspace = NSWorkspace.shared
    private let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Notchly/LockScreenWallpaper", isDirectory: true)
    private let wallpaperRoot = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("com.apple.wallpaper", isDirectory: true)
    private var storeURL: URL { wallpaperRoot.appendingPathComponent("Store/Index.plist") }
    private var recovery: URL { directory.appendingPathComponent("restore.json") }

    private func validOriginal(_ url: URL) -> Bool {
        !WallpaperSnapshot.isTemporaryArtwork(url, in: directory) &&
        WallpaperSnapshot.canRestore(
            from: url,
            checkForPlaceholder: url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL
        )
    }

    private func restoreAerials(_ records: [RecoveryRecord], original: Data) throws -> Bool {
        guard !isScreenLocked(), let previous = AerialWallpaper.store(original) else { return false }
        let data = try Data(contentsOf: storeURL)
        guard let current = AerialWallpaper.store(data) else { return false }
        var replacements: [URL: AerialWallpaper.Dictionary] = [:]
        for record in records {
            guard let display = record.aerialDisplay, let id = record.displayID,
                  let desktop = AerialWallpaper.desktop(in: previous, display: display),
                  AerialWallpaper.asset(in: desktop) != nil else { continue }
            let names = ["artwork-\(id)-0.jpg", "artwork-\(id)-1.jpg", "transition-\(id).jpg", "transition-\(id).png"]
            for name in names {
                replacements[directory.appendingPathComponent(name).standardizedFileURL] = desktop
            }
        }
        guard let merged = AerialWallpaper.restoring(current, from: previous, replacements: replacements) else {
            return true
        }
        let updated = try PropertyListSerialization.data(fromPropertyList: merged, format: .binary, options: 0)
        guard try Data(contentsOf: storeURL) == data else { return false }
        try updated.write(to: storeURL, options: .atomic)
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.wallpaper.agent").first?.terminate()
        return true
    }

    private struct RecoveryRecord: Decodable {
        let url: String
        let options: Data?
        let displayID: UInt32?
        var aerialDisplay: String?
    }

    private struct RecoveryState: Decodable {
        let wallpapers: [RecoveryRecord]
        let usesArtworkOverlay: Bool?
        let originalStore: Data?
    }

    func recoverSynchronously() {
        recoverWhenIdle()
        guard let data = try? Data(contentsOf: recovery) else { return }

        let decoder = JSONDecoder()
        let records: [RecoveryRecord]
        var savedStore: Data?
        if let state = try? decoder.decode(RecoveryState.self, from: data) {
            guard state.usesArtworkOverlay != true else {
                try? FileManager.default.removeItem(at: recovery)
                return
            }
            records = state.wallpapers
            savedStore = state.originalStore
        } else if let record = try? decoder.decode(RecoveryRecord.self, from: data) {
            records = [record]
        } else {
            return
        }

        var complete = true
        for record in records where record.aerialDisplay == nil {
            let target: NSScreen?
            if let id = record.displayID {
                target = NSScreen.screens.first { displayID($0) == id }
            } else {
                target = NSScreen.main
            }
            guard let screen = target else {
                complete = false
                continue
            }
            guard let selected = workspace.desktopImageURL(for: screen) else {
                complete = false
                continue
            }
            guard WallpaperSnapshot.isTemporaryArtwork(selected, in: directory) else { continue }
            guard let original = URL(string: record.url),
                  validOriginal(original) else {
                complete = false
                continue
            }
            do {
                try workspace.setDesktopImageURL(original, for: screen, options: decodeOptions(from: record.options))
            } catch {
                print("[LockScreenWallpaper] Recovery failed: \(error)")
                complete = false
            }
        }
        if let savedStore {
            guard (try? restoreAerials(records, original: savedStore)) == true else { return }
        }
        if complete { try? FileManager.default.removeItem(at: recovery) }
    }

    private func decodeOptions(from data: Data?) -> [NSWorkspace.DesktopImageOptionKey: Any] {
        guard let data,
              let dictionary = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil
              ) as? [String: Any] else { return [:] }
        return Dictionary(uniqueKeysWithValues: dictionary.map {
            (NSWorkspace.DesktopImageOptionKey(rawValue: $0.key), $0.value)
        })
    }
}

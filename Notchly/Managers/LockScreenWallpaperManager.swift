import AppKit
import SkyLightWindow
import SwiftUI

@MainActor
final class LockScreenWallpaperManager {
    private var panels: [CGDirectDisplayID: NSPanel] = [:]

    func show(
        model: LockScreenOverlayModel,
        musicManager: MusicManager,
        settingsManager: SettingsManager
    ) {
        guard model.state == .locked else { return }
        let screens = NSScreen.screens
        let connected = Set(screens.compactMap(displayID))
        for id in panels.keys.filter({ !connected.contains($0) }) {
            panels.removeValue(forKey: id)?.close()
        }

        for screen in screens {
            guard let id = displayID(screen) else { continue }
            if let panel = panels[id] {
                panel.setFrame(screen.frame, display: true)
                continue
            }

            let panel = NSPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.ignoresMouseEvents = true
            panel.canBecomeVisibleWithoutLogin = true
            panel.animationBehavior = .none
            panel.collectionBehavior = [.fullScreenAuxiliary, .stationary, .canJoinAllSpaces, .ignoresCycle]
            panel.level = .init(rawValue: Int(Int32.max - 3))
            let hostingView = NSHostingView(rootView: LockScreenBackdrop(
                model: model,
                musicManager: musicManager,
                settingsManager: settingsManager,
                onVisibilityChange: { [weak panel] visible in
                    panel?.ignoresMouseEvents = !visible
                }
            ))
            hostingView.sizingOptions = []
            hostingView.wantsLayer = true
            hostingView.layer?.backgroundColor = NSColor.clear.cgColor
            panel.contentView = hostingView
            SkyLightOperator.shared.delegateWindow(panel)
            panel.setFrame(screen.frame, display: true)
            panels[id] = panel
            panel.orderFrontRegardless()
            panel.setFrame(screen.frame, display: true)
        }
    }

    func hide() {
        for panel in panels.values {
            panel.orderOut(nil)
            panel.close()
        }
        panels.removeAll()
    }

    private func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private struct RecoveryRecord: Decodable {
        let url: String
        let options: Data?
        let displayID: UInt32?
    }

    private struct RecoveryState: Decodable {
        let wallpapers: [RecoveryRecord]
        let usesArtworkOverlay: Bool?
    }

    func recoverSynchronously() {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Notchly/LockScreenWallpaper", isDirectory: true)
        let recovery = directory.appendingPathComponent("restore.json")
        guard let data = try? Data(contentsOf: recovery) else { return }

        let decoder = JSONDecoder()
        let records: [RecoveryRecord]
        if let state = try? decoder.decode(RecoveryState.self, from: data) {
            guard state.usesArtworkOverlay != true else { return }
            records = state.wallpapers
        } else if let record = try? decoder.decode(RecoveryRecord.self, from: data) {
            records = [record]
        } else {
            return
        }

        let workspace = NSWorkspace.shared
        for record in records {
            let target: NSScreen?
            if let id = record.displayID {
                target = NSScreen.screens.first { displayID($0) == id }
            } else {
                target = NSScreen.main
            }
            guard let screen = target, let current = workspace.desktopImageURL(for: screen) else { return }
            guard WallpaperSnapshot.isTemporaryArtwork(current, in: directory) else { continue }
            guard let original = URL(string: record.url),
                  !WallpaperSnapshot.isTemporaryArtwork(original, in: directory),
                  WallpaperSnapshot.canRestore(
                    from: original,
                    checkForPlaceholder: original.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL
                  ) else { return }
            do {
                try workspace.setDesktopImageURL(original, for: screen, options: decodeOptions(from: record.options))
            } catch {
                print("[LockScreenWallpaper] Legacy recovery failed: \(error)")
                return
            }
        }
        try? FileManager.default.removeItem(at: recovery)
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

private struct LockScreenBackdrop: View {
    @ObservedObject var model: LockScreenOverlayModel
    @ObservedObject var musicManager: MusicManager
    @ObservedObject var settingsManager: SettingsManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onVisibilityChange: (Bool) -> Void

    private var displayedArtwork: NSImage? {
        guard model.showsArtworkBackdrop, settingsManager.showMusic,
              musicManager.hasNowPlayingContent else { return nil }
        return musicManager.wallpaperArtworkImage ?? musicManager.artworkImage
    }

    var body: some View {
        ZStack {
            Color.clear
            if let image = displayedArtwork {
                ZStack {
                    Color.black
                    LockScreenArtworkBackdrop(artwork: image)
                        .id(musicManager.wallpaperArtworkRevision)
                        .transition(.opacity)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    guard model.showsArtworkBackdrop else { return }
                    withAnimation(reduceMotion ? nil : LockScreenTransitionTiming.artworkAnimation) {
                        model.prefersExpandedArtwork = false
                        model.syncExpandedArtwork(available: true)
                    }
                }
                .transition(.opacity)
            }
        }
        .onChange(of: displayedArtwork != nil, initial: true) { _, visible in
            onVisibilityChange(visible)
        }
        .animation(reduceMotion ? nil : LockScreenTransitionTiming.artworkAnimation, value: model.showsArtworkBackdrop)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: musicManager.wallpaperArtworkRevision)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

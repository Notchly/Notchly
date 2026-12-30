import AppKit
import Combine
import SwiftUI

/// Shares one drag between the island and a nonactivating desktop panel.
@MainActor
final class CodexIndicatorController {
    let dashboardRequests = PassthroughSubject<Void, Never>()
    var hiddenForFullscreen = false {
        didSet { refresh() }
    }

    private let settings: SettingsManager
    private let present: @MainActor (NSPanel) -> Void
    private let island: () -> (CGPoint, CGFloat)?
    private var observation: AnyCancellable?
    private var position: CodexIndicatorPosition?
    private var panel: NSPanel?
    private var dragOffset: CGPoint?
    private var start: Date?
    private var count = 0
    private var unlocked = false

    init(
        settings: SettingsManager,
        present: @escaping @MainActor (NSPanel) -> Void = { $0.orderFrontRegardless() },
        island: @escaping () -> (CGPoint, CGFloat)?
    ) {
        self.settings = settings
        self.present = present
        self.island = island
    }

    func start(agents: AgentEventManager, lock: LockScreenOverlayModel) {
        observation = agents.$codexSessions
            .combineLatest(lock.$state, settings.$codexIndicatorPosition)
            .sink { [weak self] sessions, state, position in
                guard let self else { return }
                let start = sessions.oldestStart
                let changed = self.start != start || self.count != sessions.count
                self.start = start
                self.count = sessions.count
                self.unlocked = state == .music
                if self.position != position { self.dragOffset = nil }
                self.position = position
                if changed, let start, let host = self.panel?.contentView as? NSHostingView<FloatingCodexIndicator> {
                    host.rootView = FloatingCodexIndicator(
                        start: start, count: self.count, controller: self, willDock: host.rootView.willDock
                    )
                }
                self.refresh()
            }
    }

    func stop() {
        observation = nil
        unlocked = false
        hiddenForFullscreen = false
    }

    func refresh() {
        guard unlocked, !hiddenForFullscreen, let start else {
            dismiss()
            return
        }
        guard dragOffset == nil else { return }
        guard let position,
              let screen = NSScreen.screens.first(where: { DisplayPlacement.identifier(for: $0) == position.displayID })
                ?? NSScreen.main else {
            dismiss()
            return
        }
        let origin = position.origin(in: screen.visibleFrame, size: FloatingCodexIndicator.size)
        show(start: start, at: origin)
    }

    func drag(from down: CGPoint, to pointer: CGPoint, ended: Bool) {
        guard unlocked, !hiddenForFullscreen, let start,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? panel?.screen ?? NSScreen.main
        else {
            cancelDrag()
            return
        }
        let size = FloatingCodexIndicator.size
        if dragOffset == nil {
            if let frame = panel?.frame {
                dragOffset = CGPoint(x: down.x - frame.minX, y: down.y - frame.minY)
            } else {
                // Keep the icon under the pointer when pulling it out of the island.
                dragOffset = CGPoint(x: 18, y: size.height / 2)
            }
        }
        guard let dragOffset else { return }
        let origin = CodexIndicatorPosition.clampedOrigin(
            CGPoint(x: pointer.x - dragOffset.x, y: pointer.y - dragOffset.y),
            in: screen.visibleFrame, size: size
        )
        let willDock = island().map { center, height in
            CodexIndicatorPosition.shouldDock(
                pointer: pointer, islandTopCenter: center, islandWidth: CGFloat(settings.islandWidth), closedHeight: height
            )
        } ?? false
        guard ended else {
            show(start: start, at: origin, willDock: willDock)
            return
        }

        // Keep the source view mounted until it has received mouseUp.
        self.dragOffset = nil
        if willDock {
            settings.codexIndicatorPosition = nil
        } else {
            settings.codexIndicatorPosition = CodexIndicatorPosition(
                displayID: DisplayPlacement.identifier(for: screen) ?? "",
                origin: origin, visibleFrame: screen.visibleFrame, size: size
            )
        }
    }

    func cancelDrag() {
        guard dragOffset != nil else { return }
        dragOffset = nil
        refresh()
    }

    private func show(start: Date, at origin: CGPoint, willDock: Bool = false) {
        if let panel {
            if panel.ignoresMouseEvents != (position == nil) { panel.ignoresMouseEvents = position == nil }
            if let host = panel.contentView as? NSHostingView<FloatingCodexIndicator>, host.rootView.willDock != willDock {
                host.rootView.willDock = willDock
            }
            if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
            return
        }
        let panel = NSPanel(
            contentRect: CGRect(origin: origin, size: FloatingCodexIndicator.size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.ignoresMouseEvents = position == nil
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.animationBehavior = .none
        let host = NSHostingView(rootView: FloatingCodexIndicator(
            start: start, count: count, controller: self, willDock: willDock
        ))
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel
        present(panel)
    }

    private func dismiss() {
        dragOffset = nil
        panel?.close()
        panel = nil
    }
}

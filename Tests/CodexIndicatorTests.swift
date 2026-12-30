import AppKit
import Combine
import SwiftUI

func testCodexIndicatorPosition() {
    typealias Position = CodexIndicatorPosition
    let frame = CGRect(x: -1600, y: 120, width: 1560, height: 840)
    let size = CGSize(width: 160, height: 40)
    let point = CGPoint(x: -1250, y: 720)
    let saved = Position(displayID: "external", origin: point, visibleFrame: frame, size: size)
    precondition(saved.x == 0.25 && saved.y == 0.75)
    precondition(saved.origin(in: frame, size: size) == point)
    let resized = CGRect(x: 0, y: -1080, width: 1920, height: 1040)
    precondition(saved.origin(in: resized, size: size) == CGPoint(x: 440, y: -330))

    let outside = CGPoint(x: 500, y: 1500)
    let corner = Position(displayID: "external", origin: outside, visibleFrame: frame, size: size)
    precondition(Position.clampedOrigin(outside, in: frame, size: size) == CGPoint(x: -200, y: 920))
    let wider = CGSize(width: 240, height: 50)
    precondition(corner.origin(in: frame, size: wider) == CGPoint(x: -280, y: 910))
    let oversized = CGSize(width: 2000, height: 1100)
    precondition(Position.clampedOrigin(point, in: frame, size: oversized) == frame.origin)
    precondition(saved.origin(in: frame, size: oversized) == frame.origin)
    let invalid = CGPoint(x: CGFloat.nan, y: CGFloat.infinity)
    precondition(Position.clampedOrigin(invalid, in: frame, size: size) == frame.origin)
    precondition(Position(displayID: "", origin: invalid, visibleFrame: .zero, size: size).x == 0)
    precondition(saved.origin(in: .null, size: size) == .zero)

    let encoded = try! JSONEncoder().encode(saved)
    let decoded = try! JSONDecoder().decode(Position.self, from: encoded)
    precondition(decoded == saved)
    let bad = Data(#"{"displayID":"external","x":-2,"y":4}"#.utf8)
    let repaired = try! JSONDecoder().decode(Position.self, from: bad)
    precondition(repaired.origin(in: frame, size: size) == CGPoint(x: -1600, y: 920))

    let top = CGPoint(x: -820, y: 985)
    func docks(_ dx: CGFloat, _ down: CGFloat) -> Bool {
        Position.shouldDock(pointer: CGPoint(x: top.x + dx, y: top.y - down),
                            islandTopCenter: top, islandWidth: 320, closedHeight: 36)
    }
    precondition(docks(0, 0) && docks(-160, 36) && docks(166, 42))
    precondition(!docks(210, 0) && !docks(0, 60) && !docks(0, -20) && !docks(.nan, 0))
    print("Codex indicator placement, display changes, persistence and docking passed.")
}

@MainActor
func testCodexIndicatorInteraction() {
    _ = NSApplication.shared
    guard let screen = NSScreen.main else { return }
    let settings = SettingsManager()
    let previous = settings.codexIndicatorPosition
    defer { settings.codexIndicatorPosition = previous }
    settings.codexIndicatorPosition = nil
    let agents = AgentEventManager(settingsManager: settings)
    let lock = LockScreenOverlayModel()
    let top = CGPoint(x: screen.frame.midX, y: screen.frame.maxY)
    let drop = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
    var panels = [NSPanel]()
    let controller = CodexIndicatorController(settings: settings, present: { panels.append($0) }) { (top, 36) }
    controller.start(agents: agents, lock: lock)
    defer {
        controller.stop()
        agents.stop()
    }

    func send(_ type: String, _ session: String) {
        let line = #"{"source":"codex","type":"\#(type)","sessionID":"\#(session)","turnID":"one"}"#
        agents.decodeEvents(from: Data(line.utf8))
    }
    send("started", "a")
    let first = agents.codexSessions.oldestStart!
    precondition(panels.isEmpty)

    // Both targets receive first clicks in nonactivating panels. Keep every
    // window offscreen and route synthetic events through the actual hit views.
    let island = NSPanel(contentRect: CGRect(x: top.x - 150, y: top.y - 36, width: 300, height: 36),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    island.isReleasedWhenClosed = false
    defer { island.close() }
    let dock = NSHostingView(rootView: CodexRunningView(start: first, count: 1, controller: controller)
        .padding(.leading, 6).frame(width: 300, height: 36, alignment: .leading))
    island.contentView = dock
    dock.layoutSubtreeIfNeeded()
    let icon = CGPoint(x: 19, y: 18)
    var target = dock.hitTest(icon)!
    func mouse(_ type: NSEvent.EventType, _ point: CGPoint) {
        let window = target.window!
        let event = NSEvent.mouseEvent(with: type, location: window.convertPoint(fromScreen: point),
                                      modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                      context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        switch type {
        case .leftMouseDown:
            precondition(target.acceptsFirstMouse(for: event))
            target.mouseDown(with: event)
        case .leftMouseDragged: target.mouseDragged(with: event)
        default: target.mouseUp(with: event)
        }
    }
    mouse(.leftMouseDown, island.convertPoint(toScreen: icon))
    mouse(.leftMouseDragged, drop)
    precondition(panels.count == 1 && panels[0].ignoresMouseEvents && settings.codexIndicatorPosition == nil)
    mouse(.leftMouseUp, drop)
    let panel = panels[0]
    precondition(!panel.ignoresMouseEvents && panel.frame.contains(drop))
    let saved = settings.codexIndicatorPosition!
    precondition(SettingsManager().codexIndicatorPosition == saved)
    let host = panel.contentView as! NSHostingView<FloatingCodexIndicator>
    send("started", "b")
    precondition(host.rootView.count == 2 && host.rootView.start == first && panels.count == 1)
    send("clear", "a")
    precondition(host.rootView.count == 1 && host.rootView.start == agents.codexSessions.oldestStart)

    // Click with a little jitter, then drag from the text without recentering.
    host.layoutSubtreeIfNeeded()
    let grab = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
    target = host.hitTest(panel.convertPoint(fromScreen: grab))!
    var clicks = 0
    let observer = controller.dashboardRequests.sink { clicks += 1 }
    defer { observer.cancel() }
    mouse(.leftMouseDown, grab)
    mouse(.leftMouseDragged, CGPoint(x: grab.x + 2, y: grab.y))
    mouse(.leftMouseUp, grab)
    precondition(clicks == 1 && settings.codexIndicatorPosition == saved)
    let destination = CGPoint(x: grab.x - 80, y: grab.y + 50)
    mouse(.leftMouseDown, grab)
    mouse(.leftMouseDragged, top)
    host.layoutSubtreeIfNeeded()
    precondition(host.rootView.willDock && target.window === panel)
    mouse(.leftMouseDragged, destination)
    precondition(!host.rootView.willDock && panel.frame.midX == destination.x && panel.frame.midY == destination.y)
    mouse(.leftMouseUp, destination)
    precondition(clicks == 1 && settings.codexIndicatorPosition != saved)

    lock.state = .locked
    controller.drag(from: destination, to: top, ended: true)
    precondition(settings.codexIndicatorPosition != nil && panels.count == 1)
    lock.state = .music
    precondition(panels.count == 2 && panels.last?.frame == panel.frame)
    controller.drag(from: destination, to: top, ended: true)
    precondition(settings.codexIndicatorPosition == nil && SettingsManager().codexIndicatorPosition == nil)
    controller.drag(from: top, to: drop, ended: false)
    send("clear", "b")
    controller.drag(from: top, to: drop, ended: true)
    precondition(settings.codexIndicatorPosition == nil && panels.count == 3)
    print("Offscreen Codex click, drag, session changes, lock and redocking passed.")
}

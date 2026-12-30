import AppKit
import Combine
import SwiftUI

struct CodexRunningView: View {
    let start: Date
    let count: Int
    let controller: CodexIndicatorController
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        CodexActivityIcon(count: count)
            .overlay { CodexIndicatorTarget(controller: controller, count: count) }
            .onHover { hovered = $0 }
            .overlay(alignment: .leading) {
                if hovered {
                    CodexElapsedTime(start: start)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.primary)
                        .frame(width: IslandLayout.activityTimeWidth, height: 30)
                        .background(.black)
                        .offset(x: 26)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.13), value: hovered)
    }
}

struct FloatingCodexIndicator: View {
    static let size = CGSize(width: 198, height: 30)
    let start: Date
    let count: Int
    weak var controller: CodexIndicatorController?
    var willDock = false

    var body: some View {
        HStack(spacing: 4) {
            CodexActivityIcon(count: count)
            Text(willDock ? "Drop to dock" : "Codex running")
                .font(.callout.weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 2)
            CodexElapsedTime(start: start)
                .foregroundStyle(.secondary)
                .frame(width: 54, alignment: .trailing)
                .multilineTextAlignment(.trailing)
        }
        .padding(.leading, 5)
        .padding(.trailing, 12)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(.regularMaterial, in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).strokeBorder(
                willDock ? Color.accentColor : Color(nsColor: .separatorColor),
                lineWidth: willDock ? 2 : 0.5
            )
        }
        .overlay { CodexIndicatorTarget(controller: controller, count: count) }
    }
}

private struct CodexActivityIcon: View {
    let count: Int

    var body: some View {
        Image("CodexAgentIcon")
            .resizable()
            .scaledToFit()
            .frame(width: 18, height: 18)
            .overlay(alignment: .bottomTrailing) {
                if count > 1 {
                    Text(count > 9 ? "9+" : String(count))
                        .font(.system(size: 8, weight: .bold))
                        .fixedSize()
                        .foregroundStyle(.background)
                        .padding(.horizontal, 2)
                        .background(.primary, in: Capsule())
                        .offset(x: 4, y: 3)
                }
            }
            .frame(width: 26, height: 26)
            .accessibilityHidden(true)
    }
}

private struct CodexElapsedTime: View {
    let start: Date

    var body: some View {
        Text(start, style: .timer)
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

private struct CodexIndicatorTarget: NSViewRepresentable {
    weak var controller: CodexIndicatorController?
    let count: Int

    func makeNSView(context: Context) -> Target {
        let view = Target()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.button)
        view.setAccessibilityHelp("Open the agent dashboard or drag to move the indicator")
        return view
    }

    func updateNSView(_ view: Target, context: Context) {
        view.controller = controller
        view.setAccessibilityLabel("Codex running, \(count) active")
    }

    static func dismantleNSView(_ view: Target, coordinator: ()) {
        if view.dragging { view.controller?.cancelDrag() }
    }

    final class Target: NSView {
        weak var controller: CodexIndicatorController?
        private var down: CGPoint?
        private(set) var dragging = false

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        override func accessibilityPerformPress() -> Bool {
            guard let controller else { return false }
            controller.dashboardRequests.send(())
            return true
        }

        override func mouseDown(with event: NSEvent) {
            down = screenPoint(event)
            dragging = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let down else { return }
            let point = screenPoint(event)
            guard dragging || hypot(point.x - down.x, point.y - down.y) >= 4 else { return }
            dragging = true
            controller?.drag(from: down, to: point, ended: false)
        }

        override func mouseUp(with event: NSEvent) {
            guard let down else { return }
            self.down = nil
            if dragging {
                dragging = false
                controller?.drag(from: down, to: screenPoint(event), ended: true)
            } else {
                controller?.dashboardRequests.send(())
            }
        }

        private func screenPoint(_ event: NSEvent) -> CGPoint {
            event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
        }
    }
}

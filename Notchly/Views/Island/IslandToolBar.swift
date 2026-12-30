import SwiftUI

enum IslandTool: String, CaseIterable {
    case home = "Now playing"
    case timer = "Timer and Pomodoro"
    case agenda = "Upcoming meetings"
    case shelf = "File shelf"
    case agents = "Agent dashboard"

    var icon: String {
        switch self {
        case .home: "waveform"
        case .timer: "timer"
        case .agenda: "calendar"
        case .shelf: "tray"
        case .agents: "terminal"
        }
    }
}

struct IslandTabMotion {
    let enabled: Bool

    var animation: Animation? {
        enabled ? .smooth(duration: 0.24, extraBounce: 0) : nil
    }

    func offset(from previous: IslandTool, to next: IslandTool, direction: LayoutDirection) -> CGFloat {
        guard previous != next else { return 0 }
        let forward = IslandTool.allCases.prefix { $0 != next }.contains(previous)
        return offset(forward: forward, direction: direction)
    }

    func offset(forward: Bool, direction: LayoutDirection) -> CGFloat {
        guard enabled else { return 0 }
        return forward == (direction == .leftToRight) ? 12 : -12
    }

    func transition(offset x: CGFloat) -> AnyTransition {
        guard enabled else { return .identity }
        return .asymmetric(
            insertion: .offset(x: x).combined(with: .opacity)
                .animation(.easeOut(duration: 0.17).delay(0.07)),
            removal: .opacity.animation(.easeOut(duration: 0.10))
        )
    }
}

/// Only change the page beneath a two-segment picker. The picker and
/// keyboard targets keep their identities even during a quick reversal.
struct IslandModeContent<Content: View>: View {
    let secondSelected: Bool
    let motion: IslandTabMotion
    @ViewBuilder let content: Content
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        let x = motion.offset(forward: secondSelected, direction: direction)
        ZStack(alignment: .top) {
            content
                .geometryGroup()
                .id(secondSelected)
                .transition(motion.transition(offset: x))
        }
    }
}

/// Keep the outer frame and toolbar alive throughout a tab switch. Key only
/// the page so equal-sized tabs animate and inactive panels can be released.
struct IslandTabContent<Content: View>: View {
    let previous: IslandTool
    let selected: IslandTool
    let motion: IslandTabMotion
    let size: CGSize
    @ViewBuilder let content: Content
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        let x = motion.offset(from: previous, to: selected, direction: direction)
        ZStack(alignment: .top) {
            ZStack(alignment: .top) { content }
                .geometryGroup()
                .id(selected)
                .transition(motion.transition(offset: x))
        }
        // A taller outgoing page must not draw behind the moving toolbar.
        .frame(width: size.width, height: size.height - IslandToolBar.height, alignment: .top)
        .clipped()
    }
}

struct IslandToolBar: View {
    static let height: CGFloat = 36
    @Namespace private var highlight
    let selectedTool: IslandTool
    let hasPlayableMusic: Bool
    let hasBatteryPanel: Bool
    let hasAgentEvent: Bool
    let selectTool: (IslandTool) -> Void
    let closeIfOpened: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(IslandTool.allCases, id: \.self) { tab in
                if tab != .home || hasPlayableMusic || hasBatteryPanel {
                    let isBattery = tab == .home && !hasPlayableMusic
                    let name = isBattery ? "Battery" : tab.rawValue
                    let active = tab == selectedTool
                    Button { selectTool(tab) } label: {
                        Image(systemName: isBattery ? "battery.75" : tab.icon)
                            .font(.body.weight(active ? .semibold : .regular))
                            .foregroundStyle(active ? Color.primary : .secondary)
                            .frame(width: 32, height: 26)
                            .overlay(alignment: .topTrailing) {
                                if tab == .agents, hasAgentEvent {
                                    Circle().fill(.tint).frame(width: 6, height: 6)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(IslandControlButtonStyle())
                    .matchedGeometryEffect(id: tab, in: highlight)
                    .help(name)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            Divider().frame(height: 13).padding(.horizontal, 2)
            Button { closeIfOpened() } label: {
                Image(systemName: "chevron.up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IslandControlButtonStyle())
            .help("Close island")
            .accessibilityLabel("Close island")
        }
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(.quaternary)
                .matchedGeometryEffect(id: selectedTool, in: highlight, isSource: false)
                .allowsHitTesting(false)
        }
        .frame(height: Self.height, alignment: .top)
    }
}

import SwiftUI

/// The regular island can also appear on the login screen. Never attach the
/// translator's view tree to that window or register it with SkyLight.
@MainActor
final class TranslationPanelController {
    private var window: TranslationWindow?
    private weak var previousKeyWindow: NSWindow?

    func present(_ mode: TranslationManager.Presentation, manager: TranslationManager,
                 on screen: NSScreen, islandFrame: CGRect) {
        guard mode.usesPanel else { dismiss(); return }
        let inIsland = mode == .island
        let area = screen.visibleFrame
        let frame = inIsland ? islandFrame : CGRect(
            x: (area.midX - 214).rounded(), y: (area.midY - 124).rounded(), width: 428, height: 248
        )
        if let window {
            if window.frame != frame { window.setFrame(frame, display: true) }
            return
        }

        previousKeyWindow = NSApp.keyWindow
        let window = TranslationWindow(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
        self.window = window
        window.manager = manager
        window.isOpaque = false
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.hasShadow = !inIsland
        window.hidesOnDeactivate = false
        window.animationBehavior = .none
        window.isMovable = false
        window.canBecomeVisibleWithoutLogin = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.level = inIsland ? .init(rawValue: Int(Int32.max - 3)) : .floating
        window.title = "AI Translator"
        let host = NSHostingView(rootView: TranslationSurface(inIsland: inIsland, manager: manager))
        host.sizingOptions = []
        window.contentView = host
        window.orderFrontRegardless()
        window.makeKey()
    }

    func dismiss() {
        guard let window else { return }
        let restore = window.isKeyWindow
        self.window = nil
        window.orderOut(nil)
        window.contentView = nil
        if restore, let previousKeyWindow, previousKeyWindow.isVisible, previousKeyWindow.canBecomeKey {
            previousKeyWindow.makeKey()
        }
        previousKeyWindow = nil
    }
}

private struct TranslationSurface: View {
    let inIsland: Bool
    let manager: TranslationManager

    var body: some View {
        let panel = TranslatorPanel(manager: manager).frame(width: 408, height: 228)
        Group {
            if inIsland {
                IslandContainerView(size: CGSize(width: 420, height: 276), cornerRadius: 18, spacing: 10) {
                    panel.padding(.top, 38)
                }
                .frame(width: 456, height: 280, alignment: .top)
                .environment(\.colorScheme, .dark)
            } else {
                panel.padding(10).background(.regularMaterial, in: .rect(cornerRadius: 18))
            }
        }
        .environment(\.appearsActive, true)
    }
}

private final class TranslationWindow: NSPanel {
    weak var manager: TranslationManager?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown, .scrollWheel, .leftMouseDown, .rightMouseDown: manager?.touch()
        default: break
        }
        if event.type == .keyDown, let manager, manager.presentation.visible {
            if event.keyCode == 53, (firstResponder as? NSTextView)?.hasMarkedText() != true {
                manager.close()
                return
            }
            if manager.stage == .result, event.charactersIgnoringModifiers == "c",
               event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command {
                manager.copyResult()
                return
            }
        }
        super.sendEvent(event)
    }
}

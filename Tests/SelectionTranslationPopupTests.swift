import AppKit

private actor PopupTestEngine: TranslationEngine {
    func translate(_ request: TranslationRequest, onGenerating: @escaping @Sendable () -> Void) async throws -> String {
        onGenerating()
        return "Die Besprechung beginnt morgen um 14:30 Uhr."
    }
    func cancel(_ id: UUID) {}
    func unload() {}
}

@MainActor
func testSelectionTranslationPopup() {
    typealias Placement = SelectionTranslationPlacement
    let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let visible = CGRect(x: 0, y: 60, width: 1440, height: 810)
    let external = CGRect(x: -1600, y: 350, width: 1600, height: 970)
    func place(_ selection: CGRect) -> Placement? {
        Placement(bounds: selection, primaryTop: primary.maxY, visibleFrames: [visible, external])
    }

    let selection = CGRect(x: 450, y: 360, width: 140, height: 25)
    let center = place(selection)!
    precondition(center.above && center.frame.minY == 544 && center.frame.midX == selection.midX)
    precondition(center.pointerX == center.frame.width / 2)
    let nearTop = place(CGRect(x: 1300, y: 45, width: 115, height: 24))!
    precondition(!nearTop.above && nearTop.frame.maxY == 827 && visible.contains(nearTop.frame))
    precondition(nearTop.pointerX > nearTop.frame.width / 2)
    let lowerLeft = place(CGRect(x: 1, y: 800, width: 15, height: 22))!
    precondition(lowerLeft.above && visible.contains(lowerLeft.frame) && lowerLeft.pointerX == 24)
    let second = place(CGRect(x: -500, y: -140, width: 240, height: 18))!
    precondition(second.above && external.contains(second.frame) && second.frame.minY == 1044)
    let spanning = place(CGRect(x: -245, y: 200, width: 320, height: 18))!
    precondition(external.contains(spanning.frame))
    precondition(place(selection.offsetBy(dx: 8000, dy: 0)) == nil)
    precondition(place(.null) == nil && place(.infinite) == nil && place(.zero) == nil)

    // Neither edge-clamping nor an intermediate animation frame should move
    // the tip away from the original point on the selection.
    func checkExpansion(_ placement: Placement, on screen: CGRect) {
        let small = placement.frame
        let large = placement.expandedFrame
        precondition(screen.insetBy(dx: 8, dy: 8).contains(large))
        precondition(large.contains(small))
        precondition(placement.above ? small.minY == large.minY : small.maxY == large.maxY)
        for progress: CGFloat in [0, 0.25, 0.5, 0.75, 1] {
            let width = small.width + (large.width - small.width) * progress
            let x = small.minX + (large.minX - small.minX) * progress
            let pointer = placement.pointerX(forWidth: width)
            precondition(pointer >= 24 && pointer <= width - 24)
            precondition(abs(x + pointer - (small.minX + placement.pointerX)) < 0.001)
        }
    }
    for placement in [center, nearTop, lowerLeft, place(CGRect(x: 180, y: 460, width: 18, height: 20))!] {
        checkExpansion(placement, on: visible)
    }
    checkExpansion(second, on: external)
    checkExpansion(spanning, on: external)
    precondition(center.expandedFrame.width > center.frame.width && center.expandedFrame.height > center.frame.height)
    precondition(center.expandedFrame.maxY == visible.maxY - 8)
    let narrow = CGRect(x: 0, y: 0, width: 272, height: 620)
    let tall = Placement(bounds: CGRect(x: 96, y: 450, width: 20, height: 22),
                         primaryTop: narrow.maxY, visibleFrames: [narrow])!
    checkExpansion(tall, on: narrow)
    precondition(tall.expandedFrame.width == tall.frame.width && tall.expandedFrame.height > tall.frame.height)
    let tiny = CGRect(x: 0, y: 0, width: 272, height: 136)
    let constrained = Placement(bounds: CGRect(x: 96, y: 54, width: 20, height: 22),
                                primaryTop: tiny.maxY, visibleFrames: [tiny])!
    checkExpansion(constrained, on: tiny)
    precondition(constrained.frame == constrained.expandedFrame)

    // Intercept presentation to check panel lifecycle without showing a window.
    _ = NSApplication.shared
    guard let screen = NSScreen.screens.first, !isScreenLocked() else { return }
    let suite = "SelectionPopupTests-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    let root = URL.temporaryDirectory.appending(path: suite)
    let manager = TranslationManager(store: ModelStore(root: root), engine: PopupTestEngine(), defaults: defaults,
                                     requirements: { nil }, locked: { false }, copy: { _ in false })
    var presented: [NSPanel] = []
    let popup = SelectionTranslationPopup { presented.append($0) }
    defer {
        manager.shutdown()
        popup.dismiss(animated: false)
        defaults.removePersistentDomain(forName: suite)
    }
    let bounds = CGRect(x: screen.visibleFrame.midX, y: screen.frame.maxY - screen.visibleFrame.midY, width: 80, height: 20)
    popup.show(manager: manager, bounds: bounds)
    let first = presented[0]
    precondition(!first.canBecomeKey && !first.canBecomeMain && !first.canBecomeVisibleWithoutLogin)
    precondition(first.styleMask.contains(.nonactivatingPanel))
    precondition(popup.contains(CGPoint(x: first.frame.midX, y: first.frame.midY)))
    popup.dismiss(animated: true)
    precondition(!popup.contains(CGPoint(x: first.frame.midX, y: first.frame.midY)))
    popup.show(manager: manager, bounds: bounds)
    precondition(first.contentView == nil && presented[1].contentView != nil)
    popup.dismiss(animated: true)
    popup.dismiss(animated: false)
    precondition(presented[1].contentView == nil)
    print("Selection translation placement, anchored expansion, nonactivating panels and immediate privacy cleanup passed.")
}

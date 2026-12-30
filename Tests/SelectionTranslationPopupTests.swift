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
    print("Selection translation placement, nonactivating panels and immediate privacy cleanup passed.")
}

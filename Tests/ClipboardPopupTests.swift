import AppKit
import ApplicationServices
import Carbon.HIToolbox

// Exercise AX geometry decoding without access to any running app or field text.
private func testInputGeometry() {
    var origin = CGPoint(x: -600, y: 440)
    var size = CGSize(width: 520, height: 85)
    let expected = CGRect(origin: origin, size: size)
    var attrs: [String: AnyObject] = [
        kAXPositionAttribute: AXValueCreate(.cgPoint, &origin)!,
        kAXSizeAttribute: AXValueCreate(.cgSize, &size)!
    ]
    for role in [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole] {
        attrs[kAXRoleAttribute] = role as NSString
        let focus = ClipboardCaret.field(attrs)
        precondition(focus.inputBounds == expected && !focus.secure)
    }
    attrs[kAXRoleAttribute] = kAXGroupRole as NSString
    precondition(ClipboardCaret.field(attrs).inputBounds == nil)
    precondition(ClipboardCaret.field(attrs, editable: true).inputBounds == expected)
    attrs[kAXSubroleAttribute] = kAXSecureTextFieldSubrole as NSString
    precondition(ClipboardCaret.field(attrs).secure)
    attrs[kAXSizeAttribute] = NSNull()
    let missing = ClipboardCaret.field(attrs)
    precondition(missing.secure && missing.inputBounds == nil)
}

@MainActor
func testClipboardPopup() async throws {
    testInputGeometry()
    typealias Placement = ClipboardPopupPlacement
    let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let external = CGRect(x: -1600, y: 300, width: 1600, height: 1000)
    let screens = [primary, external]
    func target(_ focus: ClipboardCaret.Focus) -> CGRect {
        Placement.anchor(focus: focus, screens: screens, fallback: primary)
    }
    let raw = CGRect(x: -855, y: -70, width: 0, height: 20)
    let caret = target(.init(caretBounds: raw))
    precondition(caret == CGRect(x: -855, y: 950, width: 0, height: 20))
    let offscreen = raw.offsetBy(dx: 8000, dy: 0)
    for noCaret in [nil, offscreen] {
        let fallback = target(.init(caretBounds: noCaret))
        precondition(fallback == CGRect(x: primary.midX, y: 200, width: 0, height: 0))
    }

    // The full input stays anchored even when empty, when the insertion point
    // moves across a line or when an editor returns a stale caret on another screen.
    let input = CGRect(x: 260, y: 660, width: 740, height: 148)
    let field = CGRect(x: 260, y: 92, width: 740, height: 148)
    for location in [nil, raw, CGRect(x: 262, y: 705, width: 0, height: 19),
                     CGRect(x: 990, y: 756, width: 0, height: 19)] {
        let anchored = target(.init(inputBounds: input, caretBounds: location))
        precondition(anchored == field)
        for count in [0, 1, 2, 10] {
            let frame = Placement(near: anchored, visibleFrame: primary).frame(count: count, hasMessage: false)
            precondition(frame.midX == field.midX && frame.minY == field.maxY + 14)
        }
    }
    let top = target(.init(inputBounds: CGRect(x: 100, y: 35, width: 270, height: 24)))
    precondition(Placement(near: top, visibleFrame: primary).frame(count: 4, hasMessage: false).maxY == top.minY - 14)
    let secondaryWindow = CGRect(x: -1450, y: -240, width: 1080, height: 720)
    let backup = target(.init(inputBounds: offscreen, windowBounds: secondaryWindow))
    precondition(backup.midX == secondaryWindow.midX && backup.midY == 600 && external.contains(backup.origin))
    let clipped = target(.init(inputBounds: CGRect(x: -125, y: 0, width: 500, height: 40)))
    precondition(clipped == CGRect(x: 0, y: 860, width: 375, height: 40))
    precondition(target(.init(inputBounds: secondaryWindow, caretBounds: raw)) == caret)
    precondition(target(.init(inputBounds: .null, caretBounds: raw)) == caret)

    // AX can return only the geometry of the next or previous character.
    let range = CFRange(location: 4, length: 3)
    let exact = ClipboardCaret.resolve(selection: range) { $0.location == 7 && $0.length == 0 ? raw : nil }
    precondition(exact == raw)
    let next = ClipboardCaret.resolve(selection: range) {
        $0.location == 7 && $0.length == 1 ? CGRect(x: 50, y: 200, width: 8, height: 16) : nil
    }
    precondition(next == CGRect(x: 50, y: 200, width: 0, height: 16))
    let end = ClipboardCaret.resolve(selection: range) {
        $0.location == 6 && $0.length == 1 ? CGRect(x: 50, y: 200, width: 8, height: 16) : nil
    }
    precondition(end == CGRect(x: 58, y: 200, width: 0, height: 16))
    precondition(ClipboardCaret.resolve(selection: range) { _ in primary } == nil)
    precondition(ClipboardCaret.resolve(selection: CFRange(location: -1, length: 0)) { _ in raw } == nil)

    for screen in screens {
        let visible = screen.insetBy(dx: 0, dy: 40)
        for x in [visible.minX, visible.midX, visible.maxX - 1] {
            for y in [visible.minY, visible.midY, visible.maxY - 25] {
                let anchor = CGRect(x: x, y: y, width: 0, height: 18)
                for count in [0, 1, 2, 3, 5, 10] {
                    let frame = Placement(near: anchor, visibleFrame: visible).frame(count: count, hasMessage: true)
                    precondition(visible.contains(frame) && frame.width > 0 && frame.height > 0)
                    if y == visible.minY || y == visible.midY { precondition(frame.minY == anchor.maxY + 10) }
                    else { precondition(frame.maxY == anchor.minY - 10) }
                    if x == visible.midX { precondition(frame.midX == anchor.midX) }
                }
            }
        }
    }
    // Both rows in the user's short history fit, even if the space above the
    // insertion point only accommodates one row. Larger histories scroll.
    let compact = CGRect(x: 225, y: 765, width: 0, height: 18)
    let below = Placement(near: compact, visibleFrame: primary)
    let twoRows = below.frame(count: 2, hasMessage: false)
    let chrome = ClipboardPopupLayout.header + ClipboardPopupLayout.footer
    precondition(twoRows.height == chrome + 2 * ClipboardPopupLayout.row)
    precondition(twoRows.maxY < compact.minY)
    for count in 0...10 {
        let frame = below.frame(count: count, hasMessage: count.isMultiple(of: 2))
        precondition(frame.maxY == twoRows.maxY && frame.midX == twoRows.midX)
    }
    precondition(ClipboardPopupLayout.height(count: 10, hasMessage: false) == chrome + 5 * ClipboardPopupLayout.row)
    precondition(ClipboardPopupLayout.height(count: 10, hasMessage: true, available: twoRows.height + 40)
                 == twoRows.height + ClipboardPopupLayout.message)
    print("Clipboard field, editor, window fallback, multiple displays and edge placement passed.")

    // Use a private board and synthetic field. No window is ordered front.
    guard let screen = NSScreen.screens.first, !isScreenLocked() else { return }
    let board = NSPasteboard.withUniqueName()
    let history = ClipboardHistory(pasteboard: board)
    history.setMonitoring(true, locked: false)
    var anchor = CGRect(x: screen.visibleFrame.midX - 160, y: screen.visibleFrame.minY + 45, width: 320, height: 44)
    var panels = [NSPanel]()
    var pastes = [String]()
    var lookupPID: pid_t?
    var secure = false
    let controller = ClipboardPopupController(history: history, lookup: { pid in
        lookupPID = pid
        return ClipboardCaret.Focus(
            inputBounds: CGRect(x: anchor.minX, y: screen.frame.maxY - anchor.maxY,
                                width: anchor.width, height: anchor.height),
            secure: secure
        )
    }, pasteAction: { pid in
        precondition(pid == lookupPID)
        return { pastes.append(board.string(forType: .string) ?? "") }
    }, present: { panel in
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        precondition(panel.alphaValue == (reduceMotion ? 1 : 0))
        panels.append(panel)
    })
    defer {
        controller.dismiss()
        history.setMonitoring(false, locked: false)
        board.releaseGlobally()
    }
    for text in ["older", "newer"] {
        board.clearContents()
        precondition(board.writeObjects([text as NSString]))
        history.capturePendingChange()
    }
    func open() async throws -> NSPanel {
        let count = panels.count
        controller.toggle()
        let deadline = ContinuousClock.now + .seconds(2)
        while panels.count == count {
            precondition(ContinuousClock.now < deadline, "Popup didn't open")
            try await Task.sleep(for: .milliseconds(5))
        }
        let panel = panels[count]
        precondition(panel.canBecomeKey && !panel.canBecomeMain && panel.styleMask.contains(.nonactivatingPanel))
        return panel
    }
    func checkRows(_ count: Int, in panel: NSPanel) async throws {
        func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for child in view.subviews {
                if let scroll = scrollView(in: child) { return scroll }
            }
            return nil
        }
        // AppKit rounds the window to whole points before SwiftUI finishes
        // animating its document. Wait for both, including the last row removal.
        guard let host = panel.contentView else { preconditionFailure("Missing clipboard host") }
        let expected = Placement(near: anchor, visibleFrame: screen.visibleFrame).frame(count: count, hasMessage: false)
        let above = expected.minY >= anchor.maxY
        let deadline = ContinuousClock.now + .seconds(2)
        while true {
            host.layoutSubtreeIfNeeded()
            let edge = above ? panel.frame.minY - expected.minY : panel.frame.maxY - expected.maxY
            precondition(abs(edge) < 1 && abs(panel.frame.midX - expected.midX) < 1)
            let scroll = scrollView(in: host)
            let rows = CGFloat(count) * ClipboardPopupLayout.row
            let listReady = count == 0 ? scroll == nil :
                scroll?.bounds.height == expected.height - chrome && scroll?.documentView?.bounds.height == rows
            if panel.frame.height == expected.height && host.bounds.height == expected.height && listReady { return }
            precondition(ContinuousClock.now < deadline, "Popup didn't finish resizing to \(count) rows")
            try await Task.sleep(for: .milliseconds(5))
        }
    }
    func waitForOpacity(_ opacity: CGFloat, on panel: NSPanel) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while abs(panel.alphaValue - opacity) > 0.001 {
            precondition(ContinuousClock.now < deadline, "Popup didn't finish fading")
            try await Task.sleep(for: .milliseconds(5))
        }
    }
    func press(_ code: Int, on panel: NSPanel, flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                     windowNumber: panel.windowNumber, context: nil, characters: "",
                                     charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(code))!
        panel.sendEvent(event)
    }
    controller.toggle()
    controller.toggle()
    try await Task.sleep(for: .milliseconds(20))
    precondition(panels.isEmpty)
    let first = try await open()
    precondition(abs(first.frame.midX - anchor.midX) < 1 && abs(first.frame.minY - anchor.maxY - 14) < 1)
    try await checkRows(2, in: first)
    board.clearContents()
    precondition(board.writeObjects(["temporary" as NSString]))
    history.capturePendingChange()
    try await checkRows(3, in: first)
    history.remove(history.entries[0])
    try await checkRows(2, in: first)
    try await waitForOpacity(1, on: first)
    press(kVK_DownArrow, on: first)
    press(kVK_Return, on: first, flags: .command)
    precondition(board.string(forType: .string) == "older" && !controller.isOpen && pastes.isEmpty)
    precondition(first.ignoresMouseEvents && !first.canBecomeKey)
    try await Task.sleep(for: .milliseconds(90))
    precondition(pastes == ["older"])
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        try await waitForOpacity(0, on: first)
    }
    let second = try await open()
    press(kVK_DownArrow, on: second)
    press(kVK_Escape, on: second)
    precondition(board.string(forType: .string) == "older" && !controller.isOpen && !second.canBecomeKey)
    // Reopen while the old panel is fading. Its completion must leave the new one alone.
    secure = true
    let protected = try await open()
    try await waitForOpacity(1, on: protected)
    precondition(controller.isOpen && protected.canBecomeKey && !protected.ignoresMouseEvents)
    press(kVK_Return, on: protected)
    try await Task.sleep(for: .milliseconds(90))
    precondition(!controller.isOpen && pastes == ["older"])
    secure = false
    let third = try await open()
    press(kVK_ANSI_KeypadEnter, on: third)
    board.clearContents()
    precondition(board.writeObjects(["changed" as NSString]))
    try await Task.sleep(for: .milliseconds(90))
    precondition(pastes == ["older"])
    let fourth = try await open()
    press(kVK_Return, on: fourth)
    history.setMonitoring(true, locked: true)
    history.setMonitoring(true, locked: false)
    try await Task.sleep(for: .milliseconds(90))
    precondition(pastes == ["older"])
    _ = try await open()
    controller.toggle()
    _ = try await open()
    controller.dismiss()

    // Click and Return use the same path. A private test board never sends a real paste.
    let click = ClipboardSelection()
    precondition(history.pasteAction(for: getpid()) == nil)
    var closed = false
    click.paste = {
        precondition(closed)
        pastes.append(board.string(forType: .string) ?? "")
    }
    let entry = history.entries.last!
    click.choose(entry, in: history) { closed = true }
    try await Task.sleep(for: .milliseconds(90))
    precondition(closed && pastes == ["older", "newer"])

    history.clear()
    let empty = try await open()
    precondition(empty.hasShadow && !empty.isOpaque)
    precondition(empty.contentView?.layer?.masksToBounds == true)
    precondition(empty.contentView?.layer?.cornerRadius == ClipboardPopupLayout.cornerRadius)
    precondition(empty.contentView?.layer?.cornerCurve == .continuous)
    precondition(empty.frame.height == ClipboardPopupLayout.height(count: 0, hasMessage: false))
    for text in ["older", "newer"] {
        board.clearContents()
        precondition(board.writeObjects([text as NSString]))
        history.capturePendingChange()
        try await checkRows(history.entries.count, in: empty)
        precondition(empty.frame.origin == first.frame.origin)
        precondition(empty.contentView?.layer?.masksToBounds == true)
    }
    history.clear()
    try await checkRows(0, in: empty)
    controller.dismiss()

    // Exercise the fixed top edge, a reversal during growth and the five-row cap.
    anchor.origin.y = screen.visibleFrame.maxY - 220
    let growing = try await open()
    let pinnedEdge = growing.frame.maxY
    func addCopy(_ text: String) {
        board.clearContents()
        precondition(board.writeObjects([text as NSString]))
        history.capturePendingChange()
    }
    addCopy("one")
    try await checkRows(1, in: growing)
    let oneRow = growing.frame
    addCopy("temporary")
    try await Task.sleep(for: .milliseconds(75))
    precondition(growing.frame.maxY == pinnedEdge)
    precondition(growing.frame.height > oneRow.height && growing.frame.height <= twoRows.height)
    history.remove(history.entries[0])
    try await checkRows(1, in: growing)
    precondition(growing.frame == oneRow)
    for number in 2...5 { addCopy("item \(number)") }
    try await checkRows(5, in: growing)
    let capped = growing.frame
    addCopy("six")
    try await checkRows(6, in: growing)
    precondition(growing.frame == capped)
    history.clear()
    try await Task.sleep(for: .milliseconds(75))
    controller.toggle()
    let closingFrame = growing.frame
    try await Task.sleep(for: .milliseconds(250))
    precondition(!controller.isOpen && growing.frame == closingFrame)

    print("Popup fades, rapid reopening, Return and click delivery, Escape, lock and clipboard change checks passed.")
}

import SwiftUI

@MainActor
func testTranslationEditor() async throws {
    _ = NSApplication.shared
    let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 384, height: 140),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    defer { panel.close() }

    // Keep this test offscreen. Simulate both success and failure without
    // reading or writing the user's clipboard.
    var text = ""
    var copied = ""
    var allowCopy = true
    var submissions = 0
    var cancellations = 0
    let editor = TranslationEditor(text: Binding(get: { text }, set: { text = $0 }), copyInput: {
        guard allowCopy else { return false }
        copied = $0
        return true
    }, submit: { submissions += 1 }, cancel: { cancellations += 1 })
    let host = NSHostingView(rootView: editor.id(UUID()))
    panel.contentView = host

    func focusedInput(replacing old: NSTextView? = nil) async throws -> NSTextView {
        let deadline = ContinuousClock.now + .seconds(2)
        repeat {
            host.layoutSubtreeIfNeeded()
            if let input = panel.firstResponder as? NSTextView, input !== old { return input }
            try await Task.sleep(for: .milliseconds(5))
        } while ContinuousClock.now < deadline
        preconditionFailure("The translation editor did not take focus")
    }

    let input = try await focusedInput()
    precondition(!input.isRichText && !input.allowsUndo && !input.isContinuousSpellCheckingEnabled)
    precondition(input.inlinePredictionType == .no)
    func command(_ key: String, code: UInt16) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                     timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                     characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
        precondition(input.performKeyEquivalent(with: event))
    }

    input.insertText("Hallo 👋", replacementRange: NSRange(location: NSNotFound, length: 0))
    precondition(text == "Hallo 👋")
    command("\r", code: 36)
    precondition(submissions == 1)
    input.setSelectedRange(NSRange(location: 6, length: 2))
    command("c", code: 8)
    precondition(copied == "👋" && text == "Hallo 👋")
    input.setSelectedRange(NSRange(location: 0, length: 6))
    allowCopy = false
    command("x", code: 7)
    precondition(copied == "👋" && text == "Hallo 👋")
    allowCopy = true
    command("x", code: 7)
    precondition(copied == "Hallo " && text == "👋")
    input.cancelOperation(nil)
    precondition(cancellations == 1)

    text = ""
    host.rootView = editor.id(UUID())
    let replacement = try await focusedInput(replacing: input)
    precondition(input.string.isEmpty && replacement.string.isEmpty)
    print("Translator focus, keyboard controls, failed cut and session cleanup passed.")
}

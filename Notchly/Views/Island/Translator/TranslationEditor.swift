import SwiftUI

/// A plain-text editor for the nonactivating island. It has no document,
/// restoration identifier, shared undo history, or automatic text analysis.
struct TranslationEditor: NSViewRepresentable {
    @Binding var text: String
    let copyInput: (String) -> Bool
    let submit: () -> Void
    let cancel: () -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        let editor = Input(frame: .zero)
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isAutomaticDataDetectionEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.inlinePredictionType = .no
        if #available(macOS 15, *) { editor.writingToolsBehavior = .none }
        editor.drawsBackground = false
        editor.textColor = .labelColor
        editor.font = .preferredFont(forTextStyle: .body)
        editor.textContainerInset = NSSize(width: 5, height: 10)
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.containerSize = editor.maxSize
        editor.textContainer?.widthTracksTextView = true
        editor.setAccessibilityLabel("Text to translate")
        editor.setAccessibilityHelp("Type or paste text. Press Command Return to translate.")
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? Input else { return }
        editor.onEdit = { text = $0 }
        editor.copyInput = copyInput
        editor.submit = submit
        editor.cancel = cancel
        if editor.string != text {
            editor.string = text
            editor.setSelectedRange(NSRange(location: 0, length: 0))
            editor.scrollToBeginningOfDocument(nil)
        }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: ()) {
        guard let editor = scroll.documentView as? Input else { return }
        editor.onEdit = nil
        editor.copyInput = nil
        editor.submit = nil
        editor.cancel = nil
        editor.string = ""
    }

    private final class Input: NSTextView {
        var onEdit: ((String) -> Void)?
        var copyInput: ((String) -> Bool)?
        var submit: (() -> Void)?
        var cancel: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, submit != nil else { return }
                window?.makeFirstResponder(self)
            }
        }

        override func didChangeText() {
            super.didChangeText()
            onEdit?(string)
        }

        override func cancelOperation(_ sender: Any?) {
            if hasMarkedText() { super.cancelOperation(sender) }
            else { cancel?() }
        }

        // Use the same local-only writer for keyboard and context-menu edits.
        private func copySelection() -> Bool {
            guard selectedRange().length > 0 else { return false }
            let source = string as NSString
            let selection = selectedRanges.map { source.substring(with: $0.rangeValue) }.joined(separator: "\n")
            return copyInput?(selection) == true
        }

        override func copy(_ sender: Any?) {
            _ = copySelection()
        }

        override func cut(_ sender: Any?) {
            if copySelection() { delete(sender) }
        }

        // A menu-bar app may not have an Edit menu to route these shortcuts.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
            guard flags == .command, window?.firstResponder === self else {
                return super.performKeyEquivalent(with: event)
            }
            // Some input sources use a separate Latin layout while Command is held.
            switch (event.characters ?? event.charactersIgnoringModifiers)?.lowercased() {
            case "v": pasteAsPlainText(nil)
            case "a": selectAll(nil)
            case "c": copy(nil)
            case "x": cut(nil)
            case "\r", "\u{3}": if !event.isARepeat { submit?() }
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
    }
}

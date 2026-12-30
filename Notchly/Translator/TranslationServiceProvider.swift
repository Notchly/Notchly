import AppKit

@MainActor
final class TranslationServiceProvider: NSObject {
    private let manager: TranslationManager

    init(manager: TranslationManager) {
        self.manager = manager
    }

    // Only read the Services pasteboard, and only if the coordinator accepts
    // this invocation. The service has no return type, even on failure.
    @objc(translateInNotchly:userData:error:)
    func translateInNotchly(_ board: NSPasteboard, userData: String?,
                            error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        manager.receiveSelection { board.string(forType: .string) }
    }

    // Both the menu command and the opt-in double Copy gesture require
    // explicit user action. The automatic highlight reader never calls this.
    static func clipboardText(from board: NSPasteboard = .general) -> String? {
        let change = board.changeCount
        guard let items = board.pasteboardItems, items.count == 1, ClipboardPrivacy.canRead(items),
              let item = items.first, !item.types.contains(.fileURL),
              let text = item.string(forType: .string), board.changeCount == change else { return nil }
        return text
    }

    static func write(_ value: String, to board: NSPasteboard = .general) -> Bool {
        board.prepareForNewContents(with: .currentHostOnly)
        return board.setString(value, forType: .string)
    }
}

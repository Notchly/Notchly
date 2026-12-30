import ApplicationServices
import Foundation

/// Read input geometry on demand, without requesting field contents or
/// changing Accessibility permissions. AX uses top-left global coordinates.
nonisolated enum ClipboardCaret {
    struct Focus: Sendable {
        var inputBounds: CGRect?
        var caretBounds: CGRect?
        var windowBounds: CGRect?
        var secure = false

        var needsWindow: Bool { inputBounds == nil && caretBounds == nil && windowBounds == nil }
    }

    static let maximumFieldHeight: CGFloat = 280
    private static let timeout: Float = 0.04

    @concurrent
    static func focus(for pid: pid_t, includeBounds: Bool = true) async -> Focus {
        guard pid > 0, !Task.isCancelled else { return Focus() }
        var result = Focus()
        let deadline = ContinuousClock.now + .milliseconds(120)
        if AXIsProcessTrusted() {
            let application = AXUIElementCreateApplication(pid)
            if AXUIElementSetMessagingTimeout(application, timeout) == .success {
                if let element = child(application, kAXFocusedUIElementAttribute) {
                    result = input(element, includeBounds: includeBounds, deadline: deadline)
                }
                if includeBounds, result.needsWindow, !Task.isCancelled, ContinuousClock.now < deadline,
                   let window = child(application, kAXFocusedWindowAttribute) {
                    result.windowBounds = frame(attributes(of: window, names: [kAXPositionAttribute, kAXSizeAttribute]))
                }
            }
        }
        // Apps that don't expose Accessibility geometry can still have windows on
        // another display. Look up bounds only on demand, never on the main actor.
        if includeBounds, result.needsWindow, !Task.isCancelled {
            result.windowBounds = frontWindow(for: pid)
        }
        return result
    }

    private static func input(_ element: AXUIElement, includeBounds: Bool, deadline: ContinuousClock.Instant) -> Focus {
        guard !Task.isCancelled, ContinuousClock.now < deadline else { return Focus() }
        let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXPositionAttribute, kAXSizeAttribute]
        let values = attributes(of: element, names: includeBounds
            ? names + [kAXEditableAncestorAttribute, kAXHighestEditableAncestorAttribute, kAXParentAttribute]
            : [kAXSubroleAttribute])
        let editable = uiElement(values[kAXEditableAncestorAttribute])
            ?? uiElement(values[kAXHighestEditableAncestorAttribute])
        var result = field(values, editable: editable.map { CFEqual($0, element) } ?? false)
        guard includeBounds else { return result }

        // Web editors can focus a child inside the actual editable container.
        if result.inputBounds == nil, !Task.isCancelled, ContinuousClock.now < deadline,
           let parent = editable ?? uiElement(values[kAXParentAttribute]), !CFEqual(parent, element) {
            let container = field(attributes(of: parent, names: names), editable: editable != nil)
            result.inputBounds = container.inputBounds
            result.secure = result.secure || container.secure
        }
        // A document-sized editor has no nearby outside edge. Look up a line
        // only for that case or when the app has no usable field rectangle.
        if !result.secure, (result.inputBounds?.height ?? .infinity) > maximumFieldHeight,
           !Task.isCancelled, ContinuousClock.now < deadline {
            result.caretBounds = bounds(of: element, deadline: deadline)
        }
        return result
    }

    static func field(_ values: [String: AnyObject], editable: Bool = false) -> Focus {
        let role = values[kAXRoleAttribute] as? String
        let subrole = values[kAXSubroleAttribute] as? String
        let secure = subrole == kAXSecureTextFieldSubrole
        let isInput = editable || secure || subrole == kAXSearchFieldSubrole ||
            role == kAXTextFieldRole || role == kAXTextAreaRole || role == kAXComboBoxRole
        return Focus(inputBounds: isInput ? frame(values) : nil, secure: secure)
    }

    private static func child(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return uiElement(value)
    }

    private static func uiElement(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func attributes(of element: AXUIElement, names: [String]) -> [String: AnyObject] {
        var raw: CFArray?
        guard AXUIElementSetMessagingTimeout(element, timeout) == .success,
              AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &raw) == .success,
              let values = raw as? [AnyObject], values.count == names.count else { return [:] }
        return Dictionary(uniqueKeysWithValues: zip(names, values))
    }

    private static func frame(_ values: [String: AnyObject]) -> CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let position = values[kAXPositionAttribute], CFGetTypeID(position) == AXValueGetTypeID(),
              let dimensions = values[kAXSizeAttribute], CFGetTypeID(dimensions) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(dimensions as! AXValue, .cgSize, &size),
              origin.x.isFinite, origin.y.isFinite, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private static func frontWindow(for pid: pid_t) -> CGRect? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                kCGNullWindowID) as? [[String: Any]]
        for info in windows ?? [] {
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
                  info[kCGWindowLayer as String] as? Int == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  !rect.isEmpty else { continue }
            return rect
        }
        return nil
    }

    private static func bounds(of element: AXUIElement, deadline: ContinuousClock.Instant) -> CGRect? {
        var value: CFTypeRef?
        var selection = CFRange()
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cfRange, &selection) else { return nil }

        return resolve(selection: selection) { range in
            var range = range
            var result: CFTypeRef?
            var rect = CGRect.zero
            guard !Task.isCancelled, ContinuousClock.now < deadline,
                  let parameter = AXValueCreate(.cfRange, &range),
                  AXUIElementCopyParameterizedAttributeValue(
                    element, kAXBoundsForRangeParameterizedAttribute as CFString, parameter, &result
                  ) == .success,
                  let result, CFGetTypeID(result) == AXValueGetTypeID(),
                  AXValueGetValue(result as! AXValue, .cgRect, &rect), !Task.isCancelled else { return nil }
            return rect
        }
    }

    static func resolve(selection: CFRange, query: (CFRange) -> CGRect?) -> CGRect? {
        guard selection.location >= 0, selection.length >= 0,
              selection.location < Int.max - selection.length else { return nil }
        let end = selection.location + selection.length
        func bounds(_ index: Int, _ length: Int) -> CGRect? {
            guard let rect = query(CFRange(location: index, length: length)),
                  rect.origin.x.isFinite, rect.origin.y.isFinite,
                  (1...256).contains(rect.size.height), (0...128).contains(rect.size.width) else { return nil }
            return rect
        }
        // Some editors report only nonempty ranges. Prefer the character
        // following the insertion point so a wrapped line starts on the right row.
        if let caret = bounds(end, 0) { return caret }
        if let next = bounds(end, 1) {
            return CGRect(x: next.minX, y: next.minY, width: 0, height: next.height)
        }
        guard end > 0, let previous = bounds(end - 1, 1) else { return nil }
        return CGRect(x: previous.maxX, y: previous.minY, width: 0, height: previous.height)
    }
}

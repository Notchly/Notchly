import ApplicationServices
import Foundation

func testTranslationSelection() {
    typealias Selection = TranslationSelection
    let field: [String: AnyObject] = [kAXRoleAttribute: kAXTextFieldRole as NSString]
    precondition(Selection.permitsText(field))
    precondition(!Selection.permitsText([:]))
    let restricted: [String: AnyObject] = [kAXSubroleAttribute: kAXSecureTextFieldSubrole as NSString,
                                           "AXProtectedContent": true as NSNumber, "AXIsPassword": true as NSNumber]
    for (attribute, flag) in restricted {
        var protected = field
        protected[attribute] = flag
        precondition(!Selection.permitsText(protected))
    }
    precondition(Selection.valid(CFRange(location: 0, length: 1)))
    for range in [CFRange(location: -1, length: 5), CFRange(location: 2, length: 0),
                  CFRange(location: 0, length: 32_001), CFRange(location: .max, length: 1)] {
        precondition(!Selection.valid(range))
    }

    // AX counts UTF-16 code units, even for an emoji or a combining mark.
    let text = "Cafe\u{301} 👋\nПривет"
    let rect = CGRect(x: -640, y: -100, width: 120, height: 34)
    precondition(Selection.matches(rect, near: [])) // Keyboard gesture.
    precondition(Selection.matches(rect, near: [.zero, .init(x: -630, y: -102)]))
    precondition(!Selection.matches(rect, near: [.zero, .init(x: 200, y: 120)]))
    let selected = Selection.validated(text: text, length: text.utf16.count, bounds: rect)
    precondition(selected?.text == text && selected?.bounds == rect)
    precondition(Selection.validated(text: text, length: text.count, bounds: rect) == nil)
    precondition(Selection.validated(text: "••••", length: 4, bounds: rect) == nil)
    precondition(Selection.validated(text: String(repeating: "a", count: 4_001), length: 4_001, bounds: rect) == nil)
    for invalid in [CGRect.zero, CGRect.null, CGRect.infinite, CGRect(x: CGFloat.nan, y: 1, width: 12, height: 14),
                    CGRect(x: 0, y: 1, width: -5, height: 14)] {
        precondition(Selection.validated(text: text, length: text.utf16.count, bounds: invalid) == nil)
    }
    testAccessibilitySelectionLookup()
    testCopyAnchor()
    print("Selection privacy, Unicode, Accessibility geometry and native/web selection lookup passed.")
}

@MainActor
func testWebAccessibilityRetry() async {
    for invalidPID in [0, 1, getpid()] {
        let anchor = await TranslationSelection.copyAnchor(pid: invalidPID, near: [])
        precondition(anchor == nil)
    }
    let app = AXUIElementCreateApplication(.max)
    let field = AXUIElementCreateApplication(.max - 1)
    var position = CGPoint(x: 10, y: 10)
    var size = CGSize(width: 180, height: 24)
    let text = "Selected words"
    let values: TranslationSelection.Lookup.Values = [
        kAXRoleAttribute: kAXTextFieldRole as NSString,
        kAXPositionAttribute: AXValueCreate(.cgPoint, &position)!,
        kAXSizeAttribute: AXValueCreate(.cgSize, &size)!,
        kAXSelectedTextAttribute: text as NSString
    ]
    var visible = false
    var protected = false
    var front = true
    var manual: Bool? = false
    var writes: [Bool] = []
    var lookup = TranslationSelection.Lookup()
    lookup.secureInput = { false }
    lookup.fetch = { node, _ in
        if CFEqual(node, field) {
            if protected { return [kAXRoleAttribute: kAXSecureTextFieldSubrole as NSString] }
            return visible ? values : [kAXRoleAttribute: kAXGroupRole as NSString]
        }
        var state: TranslationSelection.Lookup.Values = [
            kAXFrontmostAttribute: front as NSNumber, kAXFocusedUIElementAttribute: field
        ]
        if let manual { state["AXManualAccessibility"] = manual as NSNumber }
        return state
    }
    func attempt(_ wait: () async throws -> Void) async -> TranslationSelection? {
        await lookup.selectionWithWebRetry(in: app, near: [], trusted: { true },
            setManual: { _, enabled in writes.append(enabled); return true }, wait: wait)
    }
    let selected = await attempt { visible = true }
    precondition(selected?.text == text && writes == [true, false])
    writes.removeAll()
    let regular = await attempt { preconditionFailure("An exposed tree needs no retry") }
    precondition(regular == selected && writes.isEmpty)
    visible = false
    let cancelled = await attempt { throw CancellationError() }
    precondition(cancelled == nil && writes == [true, false])
    writes.removeAll()
    let switched = await attempt { front = false; visible = true }
    precondition(switched == nil && writes == [true, false])
    writes.removeAll()
    visible = false
    front = true
    for existing in [true, nil] as [Bool?] {
        manual = existing
        let unavailable = await attempt { preconditionFailure("Unexpected accessibility change") }
        precondition(unavailable == nil && writes.isEmpty)
    }
    manual = false
    protected = true
    let skipped = await attempt { preconditionFailure("Unexpected retry in a protected field") }
    precondition(skipped == nil && writes.isEmpty)
}

/// Sealed synthetic nodes. All AX reads, hit tests and parameterized queries use
/// the fixture below. No process is contacted and no app needs to be running.
private func testAccessibilitySelectionLookup() {
    typealias Lookup = TranslationSelection.Lookup
    let app = AXUIElementCreateApplication(.max)
    let composer = AXUIElementCreateApplication(.max - 1)
    let leaf = AXUIElementCreateApplication(.max - 2)
    let article = AXUIElementCreateApplication(.max - 3)
    let text = "Where is the station?"
    var selected = CFRange(location: 12, length: text.utf16.count)
    var caret = CFRange(location: 0, length: 0)
    var rect = CGRect(x: 350, y: 241, width: 120, height: 22)
    var origin = CGPoint(x: 220, y: 180)
    var size = CGSize(width: 350, height: 200)
    let points = [CGPoint(x: 353, y: 250), CGPoint(x: 466, y: 252)]
    let area: Lookup.Values = [kAXRoleAttribute: "AXWebArea" as NSString,
                               kAXPositionAttribute: AXValueCreate(.cgPoint, &origin)!,
                               kAXSizeAttribute: AXValueCreate(.cgSize, &size)!]
    let selection = AXValueCreate(.cfRange, &selected)!
    let zero = AXValueCreate(.cfRange, &caret)!
    var editor: Lookup.Values = [kAXRoleAttribute: kAXTextAreaRole as NSString, kAXSelectedTextRangeAttribute: zero]
    var content = area
    var label: Lookup.Values = [kAXRoleAttribute: kAXStaticTextRole as NSString, kAXSelectedTextRangeAttribute: zero,
                                kAXParentAttribute: article]
    var focus = composer
    var hit: AXUIElement? = leaf
    var hasBounds = true
    var characterGeometry = false
    var stale = false
    var reads = 0
    var lookup = Lookup()
    lookup.secureInput = { false }
    lookup.hitTest = { _, _ in hit }
    lookup.query = { node, attribute, parameter in
        guard CFEqual(node, article) else { return nil }
        switch attribute {
        case kAXBoundsForRangeParameterizedAttribute, kAXBoundsForTextMarkerRangeParameterizedAttribute:
            if characterGeometry {
                var range = CFRange()
                guard AXValueGetValue(parameter as! AXValue, .cfRange, &range), range.length == 1 else { return nil }
                let index = range.location - selected.location
                precondition(index == 0 || index == selected.length - 1)
                var edge = CGRect(x: index == 0 ? rect.minX : rect.maxX - 6, y: rect.minY, width: 6, height: rect.height)
                return AXValueCreate(.cgRect, &edge)
            }
            return hasBounds ? AXValueCreate(.cgRect, &rect) : nil
        case kAXLengthForTextMarkerRangeParameterizedAttribute: return text.utf16.count as NSNumber
        case kAXStringForTextMarkerRangeParameterizedAttribute: return text as NSString
        default: return nil
        }
    }
    lookup.fetch = { node, keys in
        precondition(!keys.contains(kAXValueAttribute))
        if CFEqual(node, app) {
            return [kAXFrontmostAttribute: true as NSNumber, kAXFocusedUIElementAttribute: focus]
        }
        if CFEqual(node, leaf) { return label }
        if CFEqual(node, composer) { return editor }
        guard CFEqual(node, article) else { return nil }
        var values = content
        if keys.contains(kAXSelectedTextAttribute), content[kAXSelectedTextMarkerRangeAttribute] == nil {
            reads += 1
            values[kAXSelectedTextAttribute] = (stale && reads == 2 ? "another text" : text) as NSString
        }
        return values
    }

    content[kAXSelectedTextRangeAttribute] = selection
    // A drag on an article while focus remains in a different editor.
    precondition(lookup.selection(in: app, near: points)?.bounds == rect)
    // An empty child caret must not mask a non-empty selection on a parent.
    focus = leaf
    precondition(lookup.selection(in: app, near: [])?.text == text)
    // Browser providers can publish a marker range with no native selected string.
    content[kAXSelectedTextRangeAttribute] = zero
    content[kAXSelectedTextMarkerRangeAttribute] = AXTextMarkerRangeCreateWithBytes(nil, [0], 1, [21], 1)
    precondition(lookup.selection(in: app, near: [])?.text == text)
    content[kAXSelectedTextMarkerRangeAttribute] = nil
    content[kAXSelectedTextRangeAttribute] = selection
    hasBounds = false
    precondition(lookup.selection(in: app, near: points)?.bounds.contains(points[0]) == true)
    precondition(lookup.selection(in: app, near: []) == nil)
    // A provider exposing one selected range in an array and only single-character bounds.
    content = area
    content[kAXSelectedTextRangesAttribute] = [selection] as NSArray
    characterGeometry = true
    precondition(lookup.selection(in: app, near: [])?.bounds == rect)
    characterGeometry = false
    content[kAXSelectedTextRangesAttribute] = [selection, selection] as NSArray
    precondition(lookup.selection(in: app, near: points) == nil)

    // The label has a usable frame but only its parent exposes selected text.
    label = area
    label[kAXRoleAttribute] = kAXStaticTextRole as NSString
    label[kAXParentAttribute] = article
    content = area
    reads = 0
    precondition(lookup.selection(in: app, near: points)?.text == text && reads == 2)
    label[kAXRoleAttribute] = kAXButtonRole as NSString
    precondition(lookup.selection(in: app, near: points) == nil && reads == 2)
    label[kAXRoleAttribute] = kAXStaticTextRole as NSString

    // Keyboard selections can use a compact focused input, never a document or a pointer.
    focus = article
    content[kAXRoleAttribute] = kAXTextFieldRole as NSString
    precondition(lookup.selection(in: app, near: []) == nil)
    var compact = CGSize(width: 350, height: 34)
    content[kAXSizeAttribute] = AXValueCreate(.cgSize, &compact)
    precondition(lookup.selection(in: app, near: [])?.bounds == CGRect(origin: origin, size: compact))
    content[kAXSelectedTextRangeAttribute] = selection
    precondition(lookup.selection(in: app, near: [])?.text == text)
    focus = composer
    precondition(lookup.selection(in: app, near: []) == nil)
    content = area
    focus = leaf
    stale = true
    reads = 0
    precondition(lookup.selection(in: app, near: points) == nil)
    stale = false
    reads = 0
    hit = nil
    precondition(lookup.selection(in: app, near: points) == nil)
    hit = leaf
    precondition(lookup.selection(in: app, near: [.zero]) == nil)
    content[kAXSelectedTextRangeAttribute] = zero
    precondition(lookup.selection(in: app, near: points) == nil)
    content[kAXSelectedTextRangeAttribute] = selection
    content["AXProtectedContent"] = true as NSNumber
    precondition(lookup.selection(in: app, near: points) == nil)
    content["AXProtectedContent"] = nil
    focus = composer
    editor[kAXSubroleAttribute] = kAXSecureTextFieldSubrole as NSString
    precondition(lookup.selection(in: app, near: points) == nil && reads == 0)
}

/// Only geometry may be requested after a deliberate copy, including when
/// the source exposes an incomplete accessibility tree.
private func testCopyAnchor() {
    typealias Lookup = TranslationSelection.Lookup
    let app = AXUIElementCreateApplication(.max)
    let field = AXUIElementCreateApplication(.max - 1)
    let label = AXUIElementCreateApplication(.max - 2)
    let article = AXUIElementCreateApplication(.max - 3)
    let points = [CGPoint(x: 125, y: 845), CGPoint(x: 249, y: 845)]
    var bounds = CGRect(x: 120, y: 830, width: 140, height: 22)
    var selected = CFRange(location: 6, length: 10)
    let selection = AXValueCreate(.cfRange, &selected)!
    var origin = CGPoint(x: 115, y: 827)
    var size = CGSize(width: 350, height: 38)
    var focused: AXUIElement? = field
    var fieldValues: Lookup.Values = [kAXRoleAttribute: kAXTextFieldRole as NSString,
                                      kAXPositionAttribute: AXValueCreate(.cgPoint, &origin)!,
                                      kAXSizeAttribute: AXValueCreate(.cgSize, &size)!]
    var webValues: Lookup.Values = [kAXRoleAttribute: "AXWebArea" as NSString]
    var active = true
    var secure = false
    var hit: AXUIElement?
    var changeFocus = false
    var changeSelection = false
    var lookup = Lookup()
    lookup.secureInput = { secure }
    lookup.hitTest = { _, _ in hit }
    lookup.fetch = { node, names in
        precondition(!names.contains(kAXSelectedTextAttribute) && !names.contains(kAXValueAttribute))
        precondition(!names.contains("AXManualAccessibility"))
        if CFEqual(node, app) {
            var values: Lookup.Values = [kAXFrontmostAttribute: active as NSNumber]
            values[kAXFocusedUIElementAttribute] = focused
            return values
        }
        if CFEqual(node, field) { return fieldValues }
        if CFEqual(node, label) {
            return [kAXRoleAttribute: kAXStaticTextRole as NSString, kAXParentAttribute: article]
        }
        return CFEqual(node, article) ? webValues : nil
    }
    lookup.query = { _, name, _ in
        if name == kAXLengthForTextMarkerRangeParameterizedAttribute { return selected.length as NSNumber }
        precondition(name == kAXBoundsForRangeParameterizedAttribute || name == kAXBoundsForTextMarkerRangeParameterizedAttribute)
        if changeFocus { focused = label }
        if changeSelection { fieldValues[kAXSelectedTextRangeAttribute] = nil }
        return AXValueCreate(.cgRect, &bounds)
    }
    precondition(lookup.copyAnchor(in: app, near: []) == .approximate(CGRect(origin: origin, size: size)))
    fieldValues[kAXSelectedTextRangeAttribute] = selection
    precondition(lookup.copyAnchor(in: app, near: []) == .selection(bounds))
    let originalBounds = bounds
    bounds = .infinite
    precondition(lookup.copyAnchor(in: app, near: []) == .approximate(CGRect(origin: origin, size: size)))
    bounds = originalBounds
    changeFocus = true
    precondition(lookup.copyAnchor(in: app, near: []) == nil)
    changeFocus = false
    focused = field
    changeSelection = true
    precondition(lookup.copyAnchor(in: app, near: []) == nil)
    changeSelection = false
    hit = label
    webValues[kAXSelectedTextMarkerRangeAttribute] = AXTextMarkerRangeCreateWithBytes(nil, [0], 1, [10], 1)
    precondition(lookup.copyAnchor(in: app, near: points) == .selection(bounds))
    fieldValues[kAXSelectedTextRangesAttribute] = [selection, selection] as NSArray
    precondition(lookup.copyAnchor(in: app, near: points) == nil)
    fieldValues[kAXSelectedTextRangesAttribute] = nil
    webValues["AXProtectedContent"] = true as NSNumber
    precondition(lookup.copyAnchor(in: app, near: points) == nil)
    webValues["AXProtectedContent"] = nil
    fieldValues[kAXSubroleAttribute] = kAXSecureTextFieldSubrole as NSString
    precondition(lookup.copyAnchor(in: app, near: points) == nil)

    // Copy-only application, no selection API or text node.
    focused = nil
    hit = nil
    precondition(lookup.copyAnchor(in: app, near: []) == .unavailable)
    guard case .approximate(let area) = lookup.copyAnchor(in: app, near: points) else {
        preconditionFailure("Original copy gesture should be usable without an AX range")
    }
    precondition(points.allSatisfy(area.contains))
    secure = true
    precondition(lookup.copyAnchor(in: app, near: points) == nil)
    secure = false
    active = false
    precondition(lookup.copyAnchor(in: app, near: []) == nil)
}

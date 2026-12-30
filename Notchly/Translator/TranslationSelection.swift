import ApplicationServices
import Carbon.HIToolbox
import Foundation

/// A snapshot of one selection. Accessibility supplies global, top-left screen coordinates.
nonisolated struct TranslationSelection: Equatable, Sendable {
    let text: String
    let bounds: CGRect
    var pasteTarget: PasteTarget? = nil

    nonisolated enum CopyAnchor: Equatable, Sendable {
        case selection(CGRect)
        case editable(CGRect, PasteTarget)
        case approximate(CGRect)
        case unavailable
    }

    // UTF-16 offsets distinguish repeated phrases without reading the rest of the field.
    fileprivate struct PasteRange: Equatable, Sendable {
        let selection: NSRange
        let fieldLength: Int?
    }

    // AXUIElement has no Sendable conformance. The retained handle is used
    // only for identity comparison. Every AX operation uses a fresh lookup.
    nonisolated struct PasteTarget: Equatable, @unchecked Sendable {
        private let pid: pid_t
        private let field: AXUIElement
        fileprivate let range: PasteRange

        fileprivate init(pid: pid_t, field: AXUIElement, range: PasteRange) {
            self.pid = pid
            self.field = field
            self.range = range
        }

        func matchesLength(of text: String) -> Bool { text.utf16.count == range.selection.length }

        @concurrent
        func replace(_ original: String, with value: String) async -> Bool {
            Lookup().replace(self, in: AXUIElementCreateApplication(pid), original: original, with: value)
        }
    }

    /// The caller has already observed a deliberate Copy gesture. Use only
    /// accessibility metadata for positioning, never text or a web-tree retry.
    @concurrent
    static func copyAnchor(pid: pid_t, near points: [CGPoint]) async -> CopyAnchor? {
        guard pid > 1, pid != getpid(), !Task.isCancelled,
              AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { return nil }
        return Lookup().copyAnchor(in: AXUIElementCreateApplication(pid), near: points)
    }

    @concurrent
    static func read(pid: pid_t, near points: [CGPoint] = []) async -> Self? {
        guard pid > 1, pid != getpid(), !Task.isCancelled,
              AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { return nil }
        return await Lookup().selectionWithWebRetry(in: AXUIElementCreateApplication(pid), near: points)
    }

    // AX offsets are UTF-16. Bound the remote read before applying the translator's
    // Swift character limit, allowing space for combining characters and emoji.
    static func valid(_ range: CFRange) -> Bool {
        range.location >= 0 && (1...32_000).contains(range.length) && range.location <= Int.max - range.length
    }

    static func permitsText(_ values: [String: AnyObject]) -> Bool {
        guard let role = values[kAXRoleAttribute] as? String else { return false }
        let subrole = values[kAXSubroleAttribute] as? String
        return role != kAXSecureTextFieldSubrole && subrole != kAXSecureTextFieldSubrole
            && values["AXProtectedContent"] as? Bool != true && values["AXIsPassword"] as? Bool != true
    }

    static func validated(text: String, length: Int, bounds: CGRect) -> Self? {
        guard (1...32_000).contains(length), text.utf16.count == length, text.prefix(4001).count <= 4000,
              text.contains(where: \.isLetter), usable(bounds) else { return nil }
        return Self(text: text, bounds: bounds)
    }

    private static func usable(_ bounds: CGRect) -> Bool {
        bounds.minX.isFinite && bounds.minY.isFinite &&
            (1...32_768).contains(bounds.size.width) && (1...32_768).contains(bounds.size.height)
    }

    // A window drag or title-bar double-click may leave an older selection
    // intact elsewhere in the document. Reject it before requesting text.
    static func matches(_ bounds: CGRect, near points: [CGPoint]) -> Bool {
        let hitArea = bounds.insetBy(dx: -16, dy: -16)
        return points.isEmpty || points.contains(where: { hitArea.contains($0) })
    }

    // Approximate a mouse selection only when the original gesture was
    // hit-tested inside a text element. Never use the current pointer.
    static func gestureBounds(in field: CGRect, near points: [CGPoint]) -> CGRect? {
        guard !field.isInfinite, !field.isNull, !field.isEmpty,
              points.allSatisfy({ field.contains($0) }) else { return nil }
        return gestureRect(points)?.intersection(field)
    }

    private static func gestureRect(_ points: [CGPoint]) -> CGRect? {
        guard let first = points.first, let last = points.last,
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        let rect = CGRect(x: min(first.x, last.x) - 1, y: min(first.y, last.y) - 9,
                          width: abs(last.x - first.x) + 2, height: abs(last.y - first.y) + 18)
        return rect.width <= 32_768 && rect.height <= 32_768 ? rect : nil
    }

    struct Lookup {
        typealias Values = [String: AnyObject]
        // Keep AX calls injectable so selection behavior can be tested without
        // access to any real application or the user's Accessibility settings.
        var fetch: (AXUIElement, [String]) -> Values? = Self.attributes
        var query: (AXUIElement, String, CFTypeRef) -> CFTypeRef? = Self.parameterized
        var hitTest: (AXUIElement, CGPoint) -> AXUIElement? = { application, point in
            var node: AXUIElement?
            guard AXUIElementCopyElementAtPosition(application, Float(point.x), Float(point.y), &node) == .success
                else { return nil }
            return node
        }
        var secureInput: () -> Bool = { IsSecureEventInputEnabled() }
        var pasteAllowed: () -> Bool = {
            guard AXIsProcessTrusted(), let session = CGSessionCopyCurrentDictionary() as? [String: Any] else {
                return false
            }
            return session[kCGSessionOnConsoleKey as String] as? Bool == true
                && session[kCGSessionLoginDoneKey as String] as? Bool == true
                && session["CGSSessionScreenIsLocked"] as? Bool != true
        }
        var processID: (AXUIElement) -> pid_t? = { element in
            var pid: pid_t = 0
            return AXUIElementGetPid(element, &pid) == .success ? pid : nil
        }
        var writable: (AXUIElement) -> Bool = { field in
            var flag = DarwinBoolean(false)
            return AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &flag) == .success
                && flag.boolValue
        }
        var writeSelection: (AXUIElement, String) -> Bool = { field, value in
            guard !Task.isCancelled else { return false }
            return AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, value as CFString) == .success
        }
        private var deadline = ContinuousClock.now + .milliseconds(300)
        private var active: Bool { !Task.isCancelled && ContinuousClock.now < deadline }
        private let privacy = [kAXRoleAttribute, kAXSubroleAttribute, "AXProtectedContent", "AXIsPassword"]
        private let ranges = [kAXSelectedTextRangeAttribute, kAXSelectedTextRangesAttribute, kAXSelectedTextMarkerRangeAttribute]
        private let editor = [kAXEnabledAttribute, kAXNumberOfCharactersAttribute, "AXEditable"]

        private struct Node {
            let element: AXUIElement
            let values: Values
            var checkedAncestors = false
        }

        // Electron may expose only the window shell until a client requests
        // its accessibility tree. Balance our request even on cancellation.
        // https://www.electronjs.org/docs/latest/tutorial/accessibility
        nonisolated(nonsending) func selectionWithWebRetry(
            in app: AXUIElement, near points: [CGPoint],
            trusted: () -> Bool = { AXIsProcessTrusted() },
            setManual: (AXUIElement, Bool) -> Bool = { element, enabled in
                AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString,
                                             enabled ? kCFBooleanTrue : kCFBooleanFalse) == .success
            },
            wait: () async throws -> Void = { try await Task.sleep(for: .milliseconds(2250)) }
        ) async -> TranslationSelection? {
            var missingTree = false
            if let result = selection(in: app, near: points, missingTree: { missingTree = true }) {
                return result
            }
            guard missingTree, active, !secureInput(), trusted(),
                  let state = fetch(app, [kAXFrontmostAttribute, "AXManualAccessibility"]),
                  state[kAXFrontmostAttribute] as? Bool == true,
                  state["AXManualAccessibility"] as? Bool == false,
                  active, !secureInput(), setManual(app, true) else { return nil }
            defer { _ = setManual(app, false) }
            // Some Chromium builds wait two seconds before publishing the tree.
            do { try await wait() } catch { return nil }
            guard !Task.isCancelled, !secureInput(), trusted() else { return nil }
            var retry = self
            retry.deadline = ContinuousClock.now + .milliseconds(300)
            return retry.selection(in: app, near: points)
        }

        private func candidates(in app: AXUIElement, initial: Focus, near points: [CGPoint])
            -> (nodes: [Node], pointedCount: Int)? {
            // In web views the focused element can still be the message composer
            // while the actual selection is in a different part of the document.
            let hit = points.first.flatMap { hitTest(app, $0) }
            guard active, let focused = lineage(initial.element), !secureInput() else { return nil }
            let pointed: [Node]
            if let hit, let start = focused.firstIndex(where: { CFEqual($0.element, hit) }) {
                pointed = Array(focused[start...])
            } else {
                guard let nodes = lineage(hit) else { return nil }
                pointed = nodes
            }

            let remaining = focused.filter { focus in !pointed.contains { CFEqual(focus.element, $0.element) } }
            return (pointed + remaining, pointed.count)
        }

        // nil means abort the request. A valid foreground app with no usable
        // geometry returns .unavailable, allowing the caller's own positioning.
        func copyAnchor(in app: AXUIElement, near points: [CGPoint]) -> CopyAnchor? {
            guard active, !secureInput(), let initial = focus(in: app),
                  let path = candidates(in: app, initial: initial, near: points),
                  !path.nodes.contains(where: { multipleSelections($0.values) }) else { return nil }

            var target: (Node, RangeInfo)?
            for node in path.nodes {
                guard active, !secureInput() else { return nil }
                guard let range = rangeInfo(node.element, node.values) else { continue }
                if let bounds = range.bounds, usable(bounds) {
                    guard matches(bounds, near: points) else { continue }
                    target = (node, range)
                    break
                }
                if target == nil { target = (node, range) }
            }

            guard active, !secureInput(), focus(in: app) == initial, active, !secureInput() else { return nil }
            if let (node, range) = target {
                guard let values = fetch(node.element, privacy + ranges + editor), permitsText(values),
                      !multipleSelections(values), let after = values[range.attribute],
                      CFEqual(after, range.identity), active, !secureInput() else { return nil }
                // Some editors expose the selected range but omit its screen
                // rectangle. The focused field can still anchor a verified edit.
                let exact = range.bounds.flatMap { usable($0) ? $0 : nil }
                if let rect = exact ?? fallbackBounds(node.values, near: points) {
                    let target = pasteTarget(node, values: values, app: app, focus: initial)
                    guard active, !secureInput() else { return nil }
                    if let target { return .editable(rect, target) }
                    if let exact { return .selection(exact) }
                }
            }
            // Copy supplies the actual text independently. A recent drag can
            // still locate it in apps exposing only a window shell.
            if let drag = gestureRect(points) { return .approximate(drag) }
            if let focused = path.nodes.first(where: { $0.element == initial.element }),
               let frame = fallbackBounds(focused.values, near: []) { return .approximate(frame) }
            return .unavailable
        }

        func selection(in app: AXUIElement, near points: [CGPoint],
                       missingTree: () -> Void = {}) -> TranslationSelection? {
            guard active, !secureInput(), let initial = focus(in: app),
                  let (candidates, pointedCount) = candidates(in: app, initial: initial, near: points) else { return nil }
            // Ignore zero-length carets and continue to the containing web area.
            // Prefer a precise selection rectangle anywhere on the checked path.
            var fallback: (Node, RangeInfo, CGRect)?
            var textOnly: [(Node, CGRect)] = []
            if candidates.allSatisfy({ !textRole($0.values) && noRange($0.values) }) {
                missingTree()
                return nil
            }
            for (index, node) in candidates.enumerated() {
                guard active, !multipleSelections(node.values) else { return nil }
                let range = rangeInfo(node.element, node.values)
                if let range, let rect = range.bounds {
                    guard matches(rect, near: points) else { continue }
                    return snapshot(node, range: range, bounds: rect, app: app, initial: initial)
                }
                // A pointer fallback requires a hit on text. A keyboard fallback
                // is restricted to the small editor that actually has focus.
                if points.isEmpty {
                    guard node.element == initial.element else { continue }
                } else {
                    guard index < pointedCount, let first = candidates.first,
                          textRole(first.values) else { continue }
                }
                guard let rect = fallbackBounds(node.values, near: points) else { continue }
                if let range, fallback == nil {
                    fallback = (node, range, rect)
                } else if noRange(node.values) {
                    textOnly.append((node, rect))
                }
            }
            if let (node, range, rect) = fallback {
                return snapshot(node, range: range, bounds: rect, app: app, initial: initial)
            }
            return selectedTextOnly(textOnly, app: app, initial: initial)
        }

        private func lineage(_ start: AXUIElement?, forPaste: Bool = false) -> [Node]? {
            guard var node = start else { return [] }
            let metadata = privacy + ranges + [kAXParentAttribute, kAXEditableAncestorAttribute,
                                               kAXHighestEditableAncestorAttribute, kAXPositionAttribute, kAXSizeAttribute]
            var result: [Node] = []
            for _ in 0..<12 {
                let keys = forPaste && result.isEmpty ? metadata + editor : metadata
                guard active, let values = fetch(node, keys), permitsText(values) else { return nil }
                let role = values[kAXRoleAttribute] as? String
                if role == kAXWindowRole || role == kAXApplicationRole {
                    // A broken or truncated chain can never authorize a write.
                    for index in result.indices { result[index].checkedAncestors = true }
                    break
                }
                for name in [kAXEditableAncestorAttribute, kAXHighestEditableAncestorAttribute] {
                    guard let owner = element(values[name]), !CFEqual(node, owner) else { continue }
                    guard active, let info = fetch(owner, privacy), permitsText(info) else { return nil }
                }
                result.append(Node(element: node, values: values))
                guard let parent = element(values[kAXParentAttribute]), !CFEqual(node, parent) else { break }
                node = parent
            }
            return result
        }

        private func textRole(_ values: Values) -> Bool {
            guard let role = values[kAXRoleAttribute] as? String else { return false }
            return [kAXTextAreaRole, kAXTextFieldRole, kAXStaticTextRole, kAXComboBoxRole,
                    "AXWebArea", "AXLink", "AXHeading"].contains(role)
        }

        private func fallbackBounds(_ values: Values, near points: [CGPoint]) -> CGRect? {
            guard textRole(values) else { return nil }
            var origin = CGPoint.zero
            var size = CGSize.zero
            guard let position = values[kAXPositionAttribute], CFGetTypeID(position) == AXValueGetTypeID(),
                  let dimensions = values[kAXSizeAttribute], CFGetTypeID(dimensions) == AXValueGetTypeID(),
                  AXValueGetValue(position as! AXValue, .cgPoint, &origin),
                  AXValueGetValue(dimensions as! AXValue, .cgSize, &size) else { return nil }
            let frame = CGRect(origin: origin, size: size)
            if points.isEmpty {
                guard let role = values[kAXRoleAttribute] as? String,
                      [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role),
                      origin.x.isFinite, origin.y.isFinite, (1...128).contains(size.height),
                      (1...2048).contains(size.width) else { return nil }
                return frame
            }
            return gestureBounds(in: frame, near: points)
        }

        private func multipleSelections(_ values: Values) -> Bool {
            (values[kAXSelectedTextRangesAttribute] as? [AnyObject] ?? []).count > 1
        }

        private func noRange(_ values: Values) -> Bool {
            nativeRange(values[kAXSelectedTextRangeAttribute]) == nil &&
                (values[kAXSelectedTextRangesAttribute] as? [AnyObject] ?? []).isEmpty &&
                !isMarker(values[kAXSelectedTextMarkerRangeAttribute])
        }

        private func pasteRange(_ values: Values) -> PasteRange? {
            // AX returns per-attribute errors for unsupported optional keys.
            // Other failures must not be interpreted as permission to edit.
            func absent(_ value: AnyObject?) -> Bool {
                guard let value, !(value is NSNull) else { return true }
                var error = AXError.success
                return CFGetTypeID(value) == AXValueGetTypeID()
                    && AXValueGetValue(value as! AXValue, .axError, &error)
                    && (error == .attributeUnsupported || error == .noValue)
            }
            guard permitsText(values), let role = values[kAXRoleAttribute] as? String,
                  role == kAXTextFieldRole || role == kAXTextAreaRole,
                  values[kAXEnabledAttribute] as? Bool == true || absent(values[kAXEnabledAttribute]),
                  values["AXEditable"] as? Bool == true || absent(values["AXEditable"]) else { return nil }

            // Accept either native range attribute. When both are present they
            // must agree on exactly one nonempty selection.
            let single = values[kAXSelectedTextRangeAttribute]
            var selected = nativeRange(single)
            guard selected != nil || absent(single) else { return nil }
            if !absent(values[kAXSelectedTextRangesAttribute]) {
                guard let ranges = values[kAXSelectedTextRangesAttribute] as? [AnyObject],
                      ranges.count == 1, let only = nativeRange(ranges.first) else { return nil }
                if let selected, selected.location != only.location || selected.length != only.length { return nil }
                selected = only
            }
            guard let selected, valid(selected) else { return nil }
            let range = NSRange(location: selected.location, length: selected.length)
            let count = values[kAXNumberOfCharactersAttribute]
            if absent(count) { return PasteRange(selection: range, fieldLength: nil) }
            guard let length = count as? Int, range.upperBound <= length else { return nil }
            return PasteRange(selection: range, fieldLength: length)
        }

        private func pasteTarget(_ node: Node, values: Values, app: AXUIElement, focus: Focus) -> PasteTarget? {
            guard node.checkedAncestors, focus.element == node.element, let range = pasteRange(values),
                  let pid = processID(app), pid > 1, pid != getpid(), processID(node.element) == pid,
                  active, !secureInput(), pasteAllowed(), writable(node.element), active else { return nil }
            return PasteTarget(pid: pid, field: node.element, range: range)
        }

        func replace(_ target: PasteTarget, in app: AXUIElement, original: String, with value: String) -> Bool {
            guard active, !secureInput(), target.matchesLength(of: original),
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, pasteAllowed(),
                  let initial = focus(in: app), let field = initial.element,
                  let node = lineage(field, forPaste: true)?.first,
                  pasteTarget(node, values: node.values, app: app, focus: initial) == target,
                  active, !secureInput(), focus(in: app) == initial, active, !secureInput(),
                  let values = fetch(field, privacy + ranges + editor + [kAXSelectedTextAttribute]),
                  pasteRange(values) == target.range,
                  let text = values[kAXSelectedTextAttribute] as? String, text.utf16.elementsEqual(original.utf16),
                  active, focus(in: app) == initial, pasteAllowed(), !secureInput(), active,
                  let latest = fetch(field, privacy + ranges + editor), pasteRange(latest) == target.range,
                  active, !secureInput() else { return false }
            // Write the selection only, once. A timeout can follow a successful write.
            return writeSelection(field, value)
        }

        private func snapshot(_ node: Node, range: RangeInfo, bounds: CGRect,
                              app: AXUIElement, initial: Focus) -> TranslationSelection? {
            guard active, !secureInput(), focus(in: app) == initial, active, !secureInput(),
                  let values = fetch(node.element, privacy + ranges + editor + [kAXSelectedTextAttribute]),
                  permitsText(values), !multipleSelections(values), let after = values[range.attribute],
                  CFEqual(after, range.identity), active, !secureInput() else { return nil }
            var text = values[kAXSelectedTextAttribute] as? String
            if text?.isEmpty != false {
                text = query(node.element, range.stringAttribute, range.parameter) as? String
            }
            guard let text, active, !secureInput() else { return nil }
            guard var selection = validated(text: text, length: range.length, bounds: bounds) else { return nil }
            if let target = pasteTarget(node, values: values, app: app, focus: initial), target.matchesLength(of: text) {
                selection.pasteTarget = target
            }
            return active && !secureInput() ? selection : nil
        }

        private func selectedTextOnly(_ candidates: [(Node, CGRect)], app: AXUIElement,
                                      initial: Focus) -> TranslationSelection? {
            // A static label can report its frame but delegate selection to
            // the enclosing web area. Only continue on an absent selection.
            let names = privacy + ranges + [kAXSelectedTextAttribute]
            for (node, bounds) in candidates {
                guard active, !secureInput(), focus(in: app) == initial, active, !secureInput(),
                      let values = fetch(node.element, names), permitsText(values), noRange(values) else { return nil }
                guard let text = values[kAXSelectedTextAttribute] as? String, !text.isEmpty else { continue }
                // Never read AXValue or a document's full text. Require two stable
                // selection-only reads if there is no range for a cross-check.
                guard let selected = validated(text: text, length: text.utf16.count, bounds: bounds),
                      active, !secureInput(), let again = fetch(node.element, names), permitsText(again), noRange(again),
                      again[kAXSelectedTextAttribute] as? String == text, active, !secureInput() else { return nil }
                return selected
            }
            return nil
        }

        private struct RangeInfo {
            let parameter: CFTypeRef
            let identity: CFTypeRef
            let length: Int
            let attribute: String
            let bounds: CGRect?
            let stringAttribute: String
        }

        private func rangeInfo(_ node: AXUIElement, _ values: Values) -> RangeInfo? {
            var native: RangeInfo?
            for name in [kAXSelectedTextRangeAttribute, kAXSelectedTextRangesAttribute] {
                guard let identity = values[name] else { continue }
                let value = (identity as? [AnyObject])?.first ?? identity
                guard let range = nativeRange(value), valid(range) else { continue }
                let rect = bounds(node, kAXBoundsForRangeParameterizedAttribute, value)
                    ?? endpointBounds(node, range)
                native = RangeInfo(parameter: value, identity: identity, length: range.length, attribute: name,
                                   bounds: rect, stringAttribute: kAXStringForRangeParameterizedAttribute)
                if rect != nil { return native }
                break
            }
            guard let marker = values[kAXSelectedTextMarkerRangeAttribute], isMarker(marker), active,
                  let length = query(node, kAXLengthForTextMarkerRangeParameterizedAttribute, marker) as? Int,
                  valid(CFRange(location: 0, length: length)) else { return native }
            return RangeInfo(parameter: marker, identity: marker, length: length, attribute: kAXSelectedTextMarkerRangeAttribute,
                             bounds: bounds(node, kAXBoundsForTextMarkerRangeParameterizedAttribute, marker),
                             stringAttribute: kAXStringForTextMarkerRangeParameterizedAttribute)
        }

        // Some editors can locate individual characters but cannot return a
        // rectangle for an entire multi-line selection. Stay within its range.
        private func endpointBounds(_ node: AXUIElement, _ range: CFRange) -> CGRect? {
            guard range.length > 1 else { return nil }
            func character(at offset: Int) -> CGRect? {
                var part = CFRange(location: offset, length: 1)
                guard let parameter = AXValueCreate(.cfRange, &part) else { return nil }
                return bounds(node, kAXBoundsForRangeParameterizedAttribute, parameter)
            }
            guard let first = character(at: range.location),
                  let last = character(at: range.location + range.length - 1) else { return nil }
            return first.union(last)
        }

        private func bounds(_ node: AXUIElement, _ attribute: String, _ range: CFTypeRef) -> CGRect? {
            var rect = CGRect.zero
            guard active, let raw = query(node, attribute, range), CFGetTypeID(raw) == AXValueGetTypeID(),
                  AXValueGetValue(raw as! AXValue, .cgRect, &rect), !rect.isEmpty,
                  rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite else { return nil }
            return rect
        }

        private func nativeRange(_ value: CFTypeRef?) -> CFRange? {
            var range = CFRange()
            guard let value, CFGetTypeID(value) == AXValueGetTypeID(),
                  AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
            return range
        }

        private func isMarker(_ value: CFTypeRef?) -> Bool {
            guard let value else { return false }
            return CFGetTypeID(value) == AXTextMarkerRangeGetTypeID()
        }

        private struct Focus: Equatable {
            let element: AXUIElement?
        }

        private func focus(in app: AXUIElement) -> Focus? {
            guard let values = fetch(app, [kAXFrontmostAttribute, kAXFocusedUIElementAttribute]),
                  values[kAXFrontmostAttribute] as? Bool == true else { return nil }
            return Focus(element: element(values[kAXFocusedUIElementAttribute]))
        }

        private func element(_ value: CFTypeRef?) -> AXUIElement? {
            guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return (value as! AXUIElement)
        }

        private static func attributes(_ node: AXUIElement, _ names: [String]) -> [String: AnyObject]? {
            var raw: CFArray?
            guard AXUIElementSetMessagingTimeout(node, 0.08) == .success,
                  AXUIElementCopyMultipleAttributeValues(node, names as CFArray, [], &raw) == .success,
                  let values = raw as? [AnyObject], values.count == names.count else { return nil }
            return Dictionary(uniqueKeysWithValues: zip(names, values))
        }

        private static func parameterized(_ node: AXUIElement, _ name: String, _ parameter: CFTypeRef) -> CFTypeRef? {
            var value: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(
                node, name as CFString, parameter, &value) == .success else { return nil }
            return value
        }
    }
}

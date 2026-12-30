import AppKit

enum DisplayPlacement {
    // NSScreenNumber can change when a display is disconnected and reattached.
    static func identifier(for screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else {
            return nil
        }
        return CFUUIDCreateString(nil, uuid) as String
    }

    static func centerX(in frame: CGRect, panelWidth: CGFloat, hasCutout: Bool, position: Double) -> CGFloat {
        guard !hasCutout, position.isFinite else { return frame.midX }
        let travel = max(0, frame.width - panelWidth)
        return frame.midX + min(max(position, -1), 1) * travel / 2
    }
}

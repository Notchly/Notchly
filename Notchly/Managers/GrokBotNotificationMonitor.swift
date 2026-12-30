import AppKit
import ApplicationServices
import Combine

/// Opt-in mirror of new Grok Bot banners. The observer never requests permission,
/// enumerates notification history, or passes message contents to the app.
@MainActor
final class GrokBotNotificationMonitor {
    static let bundleID = "com.anysphere.sand"
    static var hasPermission: Bool { AXIsProcessTrusted() }
    private static let centerID = "com.apple.notificationcenterui"

    private let onNotification: () -> Void
    private var subscriptions = Set<AnyCancellable>()
    private var observer: AXObserver?
    private var observedPID: pid_t?
    private var generation = 0
    private var banners = GrokBotBannerFilter()
    private var scans: [UInt: Task<Void, Never>] = [:]
    var isObserving: Bool { observer != nil }

    init(onNotification: @escaping () -> Void) {
        self.onNotification = onNotification
    }

    func start() {
        if subscriptions.isEmpty {
            let workspace = NSWorkspace.shared.notificationCenter
            let distributed = DistributedNotificationCenter.default()
            let lifecycle = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            let centerChanged = workspace.publisher(for: NSWorkspace.didLaunchApplicationNotification)
                .merge(with: workspace.publisher(for: NSWorkspace.didTerminateApplicationNotification))
                .filter { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == Self.centerID }
            lifecycle.merge(with: centerChanged)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refresh() }
                .store(in: &subscriptions)
            // The session dictionary can still report locked at the instant
            // the authoritative unlock arrives. Recheck before any AX reads.
            distributed.publisher(for: .init("com.apple.screenIsUnlocked"))
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refresh(unlocking: true) }
                .store(in: &subscriptions)
            distributed.publisher(for: .init("com.apple.screenIsLocked"))
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.detach() }
                .store(in: &subscriptions)
        }
        refresh()
    }

    func stop() {
        subscriptions.removeAll()
        detach()
    }

    private func refresh(unlocking: Bool = false) {
        guard !subscriptions.isEmpty, Self.hasPermission, unlocking || !isScreenLocked(),
              let process = NSRunningApplication.runningApplications(withBundleIdentifier: Self.centerID)
                .first(where: { !$0.isTerminated }) else {
            detach()
            return
        }
        let pid = process.processIdentifier
        guard pid != observedPID else { return }
        detach()
        var candidate: AXObserver?
        let result = AXObserverCreate(pid, { observer, element, notification, context in
            guard let context else { return }
            // This run-loop source is installed exclusively on the main run loop.
            MainActor.assumeIsolated {
                let monitor = Unmanaged<GrokBotNotificationMonitor>.fromOpaque(context).takeUnretainedValue()
                guard monitor.observer === observer else { return }
                monitor.receive(element, notification: notification as String)
            }
        }, &candidate)
        guard result == .success, let candidate else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard AXObserverAddNotification(candidate, app, kAXWindowCreatedNotification as CFString, context) == .success else { return }
        observer = candidate
        observedPID = pid
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(candidate), .commonModes)
    }

    private func detach() {
        for task in scans.values { task.cancel() }
        scans.removeAll()
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        observedPID = nil
        generation &+= 1
        banners = GrokBotBannerFilter()
    }

    private func receive(_ element: AXUIElement, notification: String) {
        guard let observer, Self.hasPermission, !isScreenLocked() else { return }
        let key = CFHash(element)
        // A single layout pass often sends several callbacks for the same node.
        guard scans[key] == nil, scans.count < 16 else { return }
        let newWindow = notification == kAXWindowCreatedNotification
        if newWindow {
            // Additional banners can join the same window. Subscribe only to
            // windows created since opt-in, never to previously visible ones.
            AXUIElementSetMessagingTimeout(element, 0.1)
            AXObserverAddNotification(observer, element, kAXLayoutChangedNotification as CFString,
                                      Unmanaged.passUnretained(self).toOpaque())
        }
        let scan = GrokBotBannerScan(element: element, newWindow: newWindow)
        let current = generation
        scans[key] = Task { [weak self] in
            defer { if self?.generation == current { self?.scans[key] = nil } }
            // Give the new banner a single layout pass before inspecting its header.
            try? await Task.sleep(for: .milliseconds(90))
            guard self?.generation == current, !isScreenLocked(), Self.hasPermission else { return }
            let matches = await scan.grokHeaders()
            guard let self, self.generation == current, !matches.isEmpty,
                  Self.hasPermission, !isScreenLocked() else { return }
            for id in matches where self.banners.insert(id) {
                self.onNotification()
            }
        }
    }
}

nonisolated struct GrokBotBannerFilter {
    enum ID: Hashable {
        case banner(UUID)
        case header(UInt)
    }

    private var seen: [ID] = []

    static func isBanner(_ subrole: String?) -> Bool {
        switch subrole {
        case "AXNotificationCenterBanner", "AXNotificationCenterBannerWindow",
             "AXNotificationCenterAlert", "AXNotificationCenterAlertStack":
            return true
        default:
            return false
        }
    }

    static func isGrokHeader(identifier: String?, value: @autoclosure () -> String?) -> Bool {
        guard identifier == "header", let name = value()?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return name.caseInsensitiveCompare("Grok Bot") == .orderedSame || name.caseInsensitiveCompare("GrokBot") == .orderedSame
    }

    mutating func insert(_ id: ID) -> Bool {
        guard !seen.contains(id) else { return false }
        seen.append(id)
        if seen.count > 64 { seen.removeFirst() }
        return true
    }
}

/// Read the immutable AX reference off the UI thread, bounded to one new window
/// or one banner. Only the system's app-name field is eligible for a value read.
private nonisolated struct GrokBotBannerScan: @unchecked Sendable {
    let element: AXUIElement
    let newWindow: Bool

    @concurrent
    func grokHeaders() async -> [GrokBotBannerFilter.ID] {
        var matches: [GrokBotBannerFilter.ID] = []
        var remaining = 48
        func visit(_ node: AXUIElement, inBanner: Bool, bannerID: UUID?, depth: Int) {
            guard !Task.isCancelled, remaining > 0, depth < 10 else { return }
            remaining -= 1
            AXUIElementSetMessagingTimeout(node, 0.1)
            func attribute(_ name: String) -> CFTypeRef? {
                var value: CFTypeRef?
                guard !Task.isCancelled, AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success else { return nil }
                return value
            }
            let subrole = attribute(kAXSubroleAttribute) as? String
            let banner = inBanner || GrokBotBannerFilter.isBanner(subrole)
            guard depth > 0 || newWindow || banner else { return }
            var inheritedID = bannerID
            if banner {
                let id = attribute(kAXIdentifierAttribute) as? String
                if subrole != "AXNotificationCenterAlertStack", let id, let uuid = UUID(uuidString: id) { inheritedID = uuid }
                if GrokBotBannerFilter.isGrokHeader(identifier: id, value: attribute(kAXValueAttribute) as? String) {
                    matches.append(inheritedID.map(GrokBotBannerFilter.ID.banner) ?? .header(CFHash(node)))
                }
                if id == "header" || id == "title" || id == "body" || id == "subtitle" { return }
            }
            guard let children = attribute(kAXChildrenAttribute) as? [AXUIElement] else { return }
            for child in children.prefix(remaining) {
                visit(child, inBanner: banner, bannerID: inheritedID, depth: depth + 1)
            }
        }
        visit(element, inBanner: false, bannerID: nil, depth: 0)
        return matches
    }
}

import AppKit
import Combine

/// Sleep and inactive sessions can overlap a lock. A wake event alone must
/// never make translation available in a session that is still locked.
@MainActor
final class TranslationLifecycle {
    private let manager: TranslationManager
    private var observers = Set<AnyCancellable>()
    private var pressure: DispatchSourceMemoryPressure?
    private var blockedBy = Set<Notification.Name>()
    private var locked = false

    init(manager: TranslationManager) {
        self.manager = manager
    }

    func start(center: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        guard observers.isEmpty else { return }
        for (start, end) in [
            (NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
            (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
            (NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification)
        ] {
            center.publisher(for: start).merge(with: center.publisher(for: end))
                .sink { [weak self] notification in
                    guard let self else { return }
                    if notification.name == start { self.blockedBy.insert(start) }
                    else { self.blockedBy.remove(start) }
                    self.update()
                }.store(in: &observers)
        }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in self?.manager.releaseIdleModel() }
        pressure = source
        source.resume()
    }

    func setLocked(_ value: Bool) {
        locked = value
        update()
    }

    private func update() {
        manager.setBlocked(locked || !blockedBy.isEmpty)
    }

    func stop() {
        observers.removeAll()
        pressure?.cancel()
        pressure = nil
        manager.shutdown()
    }
}

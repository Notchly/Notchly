import Combine
import Foundation

@MainActor
final class FocusTimerManager: ObservableObject {
    @Published private(set) var timer: FocusTimer
    var isVisible: Bool { timer.state != .idle }
    var isFinished: Bool { timer.state == .finished }

    private let defaults: UserDefaults
    private let key = "focusTimer.v1"
    private var completion: Task<Void, Never>?
    private var clockChanges: AnyCancellable?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        timer = defaults.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(FocusTimer.self, from: $0) } ?? FocusTimer()
        reconcile()
        clockChanges = NotificationCenter.default.publisher(for: .NSSystemClockDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconcile() }
    }

    deinit { completion?.cancel() }

    func send(_ action: FocusTimer.Action) {
        var next = timer
        next.apply(action, at: Date())
        store(next)
        scheduleCompletion()
    }

    private func reconcile() {
        var next = timer
        next.reconcile(at: Date())
        store(next)
        scheduleCompletion()
    }

    private func store(_ next: FocusTimer) {
        guard next != timer else { return }
        timer = next
        if let data = try? JSONEncoder().encode(next) { defaults.set(data, forKey: key) }
    }

    private func scheduleCompletion() {
        completion?.cancel()
        guard let deadline = timer.deadline else { return }
        completion = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)), clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.reconcile()
        }
    }
}

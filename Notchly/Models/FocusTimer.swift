import Foundation

/// A deadline lets the countdown recover after sleep or a restart without storing individual ticks.
struct FocusTimer: Codable, Equatable {
    enum Phase: String, Codable {
        case countdown = "Timer"
        case focus = "Focus"
        case shortBreak = "Short break"
        case longBreak = "Long break"
    }

    enum State: Codable, Equatable {
        case idle
        case running(until: Date)
        case paused(remaining: TimeInterval)
        case finished
    }

    enum Action {
        case configure(minutes: Int)
        case pomodoro
        case start
        case pause
        case reset
    }

    static let limits = 1...180
    private(set) var minutes = 15
    private(set) var phase: Phase = .countdown
    private(set) var round = 1
    private(set) var state: State = .idle

    var duration: TimeInterval {
        switch phase {
        case .countdown: TimeInterval(minutes) * 60
        case .focus: 25 * 60
        case .shortBreak: 5 * 60
        case .longBreak: 15 * 60
        }
    }

    var nextPhase: Phase {
        switch phase {
        case .countdown: .countdown
        case .focus: round == 4 ? .longBreak : .shortBreak
        case .shortBreak, .longBreak: .focus
        }
    }

    var deadline: Date? {
        guard case let .running(until) = state else { return nil }
        return until
    }

    func remaining(at now: Date) -> TimeInterval {
        switch state {
        case .idle: duration
        case let .running(until): max(0, min(duration, until.timeIntervalSince(now)))
        case let .paused(seconds): seconds
        case .finished: 0
        }
    }

    func displayTime(at now: Date) -> String {
        let total = Int(remaining(at: now).rounded(.up))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    mutating func apply(_ action: Action, at now: Date) {
        switch action {
        case let .configure(minutes):
            guard state == .idle else { return }
            self.minutes = min(Self.limits.upperBound, max(Self.limits.lowerBound, minutes))
            phase = .countdown
        case .pomodoro:
            guard state == .idle else { return }
            phase = .focus
        case .start:
            guard deadline == nil else { return }
            if state == .finished {
                if phase == .shortBreak || phase == .longBreak { round = round % 4 + 1 }
                phase = nextPhase
                state = .idle
            }
            state = .running(until: now.addingTimeInterval(remaining(at: now)))
        case .pause:
            guard deadline != nil else { return }
            let seconds = remaining(at: now)
            state = seconds > 0 ? .paused(remaining: seconds) : .finished
        case .reset:
            if phase != .countdown { phase = .focus }
            round = 1
            state = .idle
        }
    }

    mutating func reconcile(at now: Date) {
        guard Self.limits.contains(minutes), (1...4).contains(round) else {
            self = FocusTimer()
            return
        }
        switch state {
        case .running(let until):
            if until <= now {
                state = .finished
            } else if until.timeIntervalSince(now) > duration {
                // A backwards clock adjustment must never extend the timer beyond its duration.
                state = .running(until: now.addingTimeInterval(duration))
            }
        case .paused(let seconds) where !(0...duration).contains(seconds):
            state = .idle
        default:
            break
        }
    }
}

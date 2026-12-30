import SwiftUI

struct TimerPanel: View {
    @ObservedObject var manager: FocusTimerManager
    let motion: IslandTabMotion
    private var timer: FocusTimer { manager.timer }
    private var isTimer: Bool { timer.phase == .countdown }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                if timer.state == .idle {
                    Picker("Timer mode", selection: Binding(
                        get: { isTimer },
                        set: { manager.send($0 ? .configure(minutes: timer.minutes) : .pomodoro) }
                    )) {
                        Text("Timer").tag(true)
                        Text("Pomodoro").tag(false)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    // Reserve space for the wider selected Pomodoro label.
                    .frame(width: 180, alignment: .leading)
                    .transaction { $0.animation = nil }
                } else {
                    Label(timer.phase.rawValue, systemImage: isTimer ? "timer" : "circle.dotted")
                        .font(.headline)
                        .foregroundStyle(timer.tint)
                }
                Spacer()
                if !isTimer {
                    Text("Round \(timer.round) of 4").foregroundStyle(.secondary)
                } else if let deadline = timer.deadline {
                    Text("Ends at \(deadline, style: .time)").foregroundStyle(.secondary)
                }
            }
            .frame(height: 32)

            IslandModeContent(secondSelected: !isTimer, motion: motion) {
                controls
            }
        }
        .lineLimit(1)
        .font(.callout)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(motion.animation, value: isTimer)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            TimerClock(timer: timer) { now in
                VStack(spacing: 9) {
                    HStack(spacing: 10) {
                        if isTimer && timer.state == .idle { adjust(by: -1) }
                        Text(timer.displayTime(at: now))
                            .font(.system(size: 38, weight: .medium).monospacedDigit())
                        if isTimer && timer.state == .idle { adjust(by: 1) }
                        Spacer(minLength: 0)
                        if manager.isVisible {
                            Button { manager.send(.reset) } label: {
                                Image(systemName: "arrow.counterclockwise").frame(width: 30, height: 30)
                            }
                            .buttonStyle(IslandControlButtonStyle())
                            .help("Reset timer")
                            .accessibilityLabel("Reset timer")
                        }
                        Button { manager.send(timer.deadline == nil ? .start : .pause) } label: {
                            Label(primaryTitle, systemImage: timer.deadline == nil ? "play.fill" : "pause.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .fixedSize()
                    }
                    ProgressView(value: timer.remaining(at: now), total: timer.duration)
                        .progressViewStyle(.linear)
                        .controlSize(.mini)
                        .tint(timer.tint)
                        .accessibilityLabel("Time remaining")
                        .accessibilityValue(timer.displayTime(at: now))
                }
            }

            footer.frame(height: 30)
        }
    }

    private func adjust(by delta: Int) -> some View {
        let next = timer.minutes + delta
        let label = delta < 0 ? "Subtract a minute" : "Add a minute"
        return Button { manager.send(.configure(minutes: next)) } label: {
            Image(systemName: delta < 0 ? "minus.circle" : "plus.circle")
                .font(.title)
                .frame(width: 26, height: 26)
        }
        .disabled(!FocusTimer.limits.contains(next))
        .buttonStyle(IslandControlButtonStyle())
        .buttonRepeatBehavior(.enabled)
        .help(label)
        .accessibilityLabel(label)
    }

    private var primaryTitle: String {
        switch timer.state {
        case .idle: "Start"
        case .running: "Pause"
        case .paused: "Resume"
        case .finished: isTimer ? "Restart" : "Start \(timer.nextPhase.rawValue.lowercased())"
        }
    }

    @ViewBuilder private var footer: some View {
        if timer.state == .idle && isTimer {
            HStack(spacing: 8) {
                ForEach([5, 15, 30, 60], id: \.self) { minutes in
                    let selected = minutes == timer.minutes
                    Button { manager.send(.configure(minutes: minutes)) } label: {
                        Text("\(minutes) min")
                            .fontWeight(selected ? .semibold : .regular)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(selected ? .accentColor : nil)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        } else if manager.isFinished {
            Label("\(timer.phase.rawValue) complete", systemImage: "checkmark.circle.fill")
                .foregroundStyle(timer.tint)
        } else if case .paused = timer.state {
            Text("Paused").foregroundStyle(.secondary)
        } else if !isTimer {
            Text("25 min focus  ·  5 min break  ·  15 min after round 4").foregroundStyle(.secondary)
        } else {
            Text("\(timer.minutes) minute countdown").foregroundStyle(.secondary)
        }
    }
}

struct TimerIndicator: View {
    @ObservedObject var manager: FocusTimerManager

    var body: some View {
        if manager.isVisible {
            let timer = manager.timer
            HStack(spacing: 6) {
                Image(systemName: manager.isFinished ? "checkmark.circle.fill" :
                    (timer.deadline == nil ? "pause.fill" : "timer"))
                    .foregroundStyle(timer.tint)
                Text(timer.phase.rawValue)
                if manager.isFinished {
                    Text("complete").foregroundStyle(timer.tint)
                } else {
                    TimerClock(timer: timer) { now in
                        Text(timer.displayTime(at: now)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .fixedSize()
            .background(.black, in: Capsule())
            .accessibilityElement(children: .combine)
        }
    }
}

private extension FocusTimer {
    var tint: Color {
        if state == .finished { return .green }
        return phase == .focus ? .orange : .accentColor
    }
}

/// Only the visible countdown redraws once per second. The island itself stays idle.
private struct TimerClock<Content: View>: View {
    let timer: FocusTimer
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        if let deadline = timer.deadline {
            TimelineView(.periodic(from: deadline.addingTimeInterval(-timer.duration), by: 1)) { context in
                content(context.date)
            }
        } else {
            content(Date())
        }
    }
}

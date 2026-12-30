import SwiftUI

struct AgendaPanel: View {
    @ObservedObject var manager: AgendaManager
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack {
            switch manager.status {
            case .connect:
                message("Connect Calendar",
                        "macOS requires full access to show your upcoming events. Notchly only reads them on this Mac.",
                        action: "Allow Calendar Access", perform: manager.connect)
            case .denied:
                message("Calendar access is off",
                        "Enable full access for Notchly in Privacy & Security → Calendars.",
                        action: "Open System Settings") {
                    let settings = "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"
                    if let url = URL(string: settings) { openURL(url) }
                }
            case .unavailable:
                message("Calendar unavailable", "Couldn’t load your calendar.",
                        action: "Try Again", perform: manager.open)
            case .requesting, .loading:
                ProgressView().controlSize(.small)
            case .ready(let items):
                list(items)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear(perform: manager.open)
        .onDisappear(perform: manager.close)
    }

    private func message(
        _ title: String, _ detail: String, action: String, perform: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "calendar").font(.largeTitle).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(detail)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 305)
                .fixedSize(horizontal: false, vertical: true)
            Button(action, action: perform)
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
        }
    }

    private func list(_ items: [AgendaItem]) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text("Today and Tomorrow").font(.headline)
                Spacer()
                Button(action: manager.openCalendar) {
                    Label("Open Calendar", systemImage: "arrow.up.right")
                        .frame(height: 24)
                }
                .buttonStyle(.borderless)
            }
            if items.isEmpty {
                Label("No upcoming events", systemImage: "calendar.badge.checkmark")
                    .foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(items) { item in
                            row(item)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ item: AgendaItem) -> some View {
        let ongoing = !item.allDay && item.start <= Date()
        return HStack(spacing: 10) {
            Capsule()
                .fill(ongoing ? Color.accentColor : Color(nsColor: .separatorColor))
                .frame(width: 3, height: 29)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.body.weight(.medium))
                Text(timeRange(for: item, ongoing: ongoing))
                    .foregroundStyle(ongoing ? Color.accentColor : .secondary)
            }
            Spacer(minLength: 0)
            if let url = item.meeting, let host = url.host {
                Button { openURL(url) } label: {
                    Label("Join", systemImage: "video.fill")
                }
                .fixedSize()
                .buttonStyle(.bordered)
                .tint(ongoing ? .accentColor : nil)
                .help("Join meeting on \(host)")
                .accessibilityLabel("Join \(item.title) on \(host)")
            }
        }
        .lineLimit(1)
        .frame(height: 46)
        .padding(.trailing, 10)
    }

    private func timeRange(for item: AgendaItem, ongoing: Bool) -> String {
        let day = Calendar.current.isDateInTomorrow(item.start) ? "Tomorrow" : "Today"
        if item.allDay { return "\(day) · All day" }
        let start = item.start.formatted(date: .omitted, time: .shortened)
        let end = item.end.formatted(date: .omitted, time: .shortened)
        return "\(ongoing ? "Now" : day) · \(start) – \(end)"
    }
}

import KipKit
import SwiftUI

/// A reminder or task Kip set, in the conversation: what, when, and Cancel while it's still
/// waiting. The newest card also asks for notifications the first time (Todd's flow): it says
/// why, and only Turn On Notifications brings up the system's question. With notifications
/// turned off in Settings, it says so and offers Open Settings.
struct ScheduleCard: View {
    @Environment(ChatStore.self) private var store
    @Environment(Notifications.self) private var notifications
    /// The item as it was set; the store's copy says what became of it.
    let item: ScheduledItem
    /// The newest card in the conversation, which carries the notification ask.
    var asks = false

    @State private var working = false

    /// The item as it is now. Once the list has been read and no longer has it (it ended
    /// more than a week ago), an old card doesn't look active again or offer Cancel.
    private var current: ScheduledItem {
        if let now = store.scheduledItem(item.id) { return now }
        guard store.scheduleLoaded, item.isActive else { return item }
        var ended = item
        ended.state = .done
        ended.next = nil
        ended.upcoming = []
        return ended
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(current.isActive ? Color.accentColor : Color.secondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(current.text)
                        .font(.headline)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .strikethrough(current.state == .cancelled)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                if current.isActive {
                    Button("Cancel", role: .destructive) {
                        working = true
                        Task {
                            await store.cancel(current)
                            working = false
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(working)
                    .accessibilityLabel("Cancel \(current.text)")
                }
            }
            if asks, current.isActive, let offer = notifications.cardOffer {
                Divider()
                NotificationOffer(offer: offer)
            }
            if current.isActive {
                SailStrip(item: current)
                    .padding(.horizontal, -14)
                    .padding(.bottom, -14)
            }
        }
        .padding(14)
        .frame(maxWidth: 560, alignment: .leading)
        .background(.background.secondary)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var symbol: String {
        switch current.kind {
        case .reminder: return current.isRepeating ? "bell.badge" : "bell"
        case .task: return "clock.arrow.circlepath"
        }
    }

    private var detail: String {
        let what = current.kind == .reminder ? String(localized: "Reminder") : String(localized: "Scheduled task")
        switch current.state {
        case .active:
            if let repeats = current.repeats, let when = current.when {
                return String(localized: "\(what) \u{00B7} \(repeats) \u{00B7} Next: \(when)")
            }
            return "\(what) \u{00B7} \(current.schedule)"
        case .cancelled:
            return String(localized: "\(what) \u{00B7} Cancelled")
        case .done:
            // Yours to say, for a reminder; a task is done once Kip has done it.
            if current.kind == .reminder, current.checked == nil, current.lastFired != nil {
                return String(localized: "\(what) \u{00B7} Went off")
            }
            return String(localized: "\(what) \u{00B7} Done")
        }
    }
}

/// The ask itself, under a reminder's card.
private struct NotificationOffer: View {
    @Environment(ChatStore.self) private var store
    @Environment(Notifications.self) private var notifications
    @Environment(\.openURL) private var openURL
    let offer: Notifications.Permission

    @State private var asking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(offer == .denied
                 ? "Notifications for Kip are turned off, so this will only show here in the conversation. Turn them on in Settings to be reminded on this device."
                 : "To remind you on time, even when Kip is closed, Kip needs to send you notifications.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button {
                    notifications.decline()
                } label: {
                    Text("Not Now").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                if offer == .denied {
                    Button {
                        if let url = Notifications.settingsURL { openURL(url) }
                    } label: {
                        Text("Open Settings").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button {
                        asking = true
                        Task {
                            await notifications.turnOn()
                            asking = false
                        }
                    } label: {
                        Text("Turn On Notifications").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(asking)
                }
            }
            .controlSize(.large)
        }
    }
}

/// The water at the foot of a reminder's card: Kip sails toward a flag as the time gets close.
/// In the last hour it counts down; before that it's still, with nothing to redraw.
struct SailStrip: View {
    let item: ScheduledItem

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Changes when the last hour begins, so a card left open starts to count.
    @State private var now = Date.now

    static let height: CGFloat = 50

    var body: some View {
        Group {
            switch ReminderSail.phase(of: item, now: now) {
            case .sailing(let end):
                TimelineView(.periodic(from: .now, by: reduceMotion ? 60 : 1)) { context in
                    water(at: ReminderSail.progress(of: item, now: context.date), rung: false) {
                        // Past its time, until the news of it comes: no count of zero.
                        if end > context.date {
                            Text("in \(Text(timerInterval: context.date...end, countsDown: true))")
                        }
                    }
                }
            case .rung:
                water(at: 1, rung: true) { EmptyView() }
            case .waiting, .over:
                water(at: 0, rung: false) { EmptyView() }
            }
        }
        .task(id: item.next) {
            now = .now
            guard let next = item.next else { return }
            let wait = next.addingTimeInterval(-ReminderSail.lastStretch).timeIntervalSinceNow
            guard wait > 0 else { return }
            try? await Task.sleep(for: .seconds(wait + 0.5))
            if !Task.isCancelled { now = .now }
        }
    }

    private func water<Words: View>(at progress: Double, rung: Bool, @ViewBuilder words: () -> Words) -> some View {
        let words = words()
        return GeometryReader { geometry in
            let width = geometry.size.width
            let x = width * (0.1 + 0.72 * progress)
            ZStack(alignment: .bottomLeading) {
                Rectangle()
                    .fill(Color.accentColor.opacity(0.18))
                    .frame(height: 17)
                Flag(waves: rung && !reduceMotion)
                    .offset(x: width * 0.92 - 4, y: -12)
                words
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    // On the side of the boat with more room.
                    .frame(width: max(0, progress < 0.5 ? width * 0.86 - x - 26 : x - 38), alignment: progress < 0.5 ? .leading : .trailing)
                    .offset(x: progress < 0.5 ? x + 26 : 12, y: -20)
                KipMark(size: 40, showsTile: false)
                    .offset(x: x - 20, y: -6)
                    .animation(reduceMotion ? nil : .linear(duration: 1), value: progress)
            }
            .frame(width: width, height: geometry.size.height, alignment: .bottomLeading)
        }
        .frame(height: Self.height)
    }
}

/// Where the boat is going. It waves a few times when it's time.
private struct Flag: View {
    let waves: Bool

    @State private var angle: Double = 0

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Triangle()
                .fill(Color.red)
                .frame(width: 14, height: 11)
            Capsule()
                .fill(.secondary)
                .frame(width: 2.5, height: 30)
        }
        .rotationEffect(.degrees(angle), anchor: .bottomTrailing)
        .task(id: waves) {
            guard waves else { return }
            for _ in 0..<5 {
                withAnimation(.easeInOut(duration: 0.2)) { angle = -9 }
                try? await Task.sleep(for: .milliseconds(200))
                withAnimation(.easeInOut(duration: 0.2)) { angle = 6 }
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { break }
            }
            withAnimation(.easeOut(duration: 0.2)) { angle = 0 }
        }
        .accessibilityHidden(true)
    }

    /// Points left, from the pole.
    private struct Triangle: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            path.closeSubpath()
            return path
        }
    }
}

/// A reminder going off, in the conversation. The newest one waits for you: Done, or ten more
/// minutes. After that, and for older ones, it's a bell and its words.
struct ReminderLine: View {
    @Environment(ChatStore.self) private var store
    let message: ChatMessage
    /// The last time this reminder went off, so what you say is about this one.
    var isNewest = false

    @State private var working = false

    private var item: ScheduledItem? {
        guard isNewest, let id = message.about else { return nil }
        return store.scheduledItem(id)
    }

    var body: some View {
        if let item, item.rang != nil, store.canAnswerReminders {
            card(item)
        } else {
            line
        }
    }

    private func card(_ item: ScheduledItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(late ? "It\u{2019}s time, a little late" : "It\u{2019}s time")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(message.text)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons(item) }
                VStack(spacing: 8) { buttons(item) }
            }
            .controlSize(.large)
            .disabled(working)
            SailStrip(item: item)
                .padding(.horizontal, -14)
                .padding(.bottom, -14)
        }
        .padding(14)
        .frame(maxWidth: 560, alignment: .leading)
        .background(.background.secondary)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func buttons(_ item: ScheduledItem) -> some View {
        Button { answer { await store.remindAgain(item.id) } } label: {
            Text("In 10 Minutes").frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        Button { answer { await store.finish(reminder: item.id) } } label: {
            Text("Done").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
    }

    private func answer(_ tell: @escaping () async -> Bool) {
        working = true
        Task {
            _ = await tell()
            working = false
        }
    }

    /// What became of it, on the newest one.
    private var outcome: String? {
        guard let item else { return nil }
        if item.checked != nil { return String(localized: "Done") }
        if item.isActive, !item.isRepeating, let when = item.when { return String(localized: "Moved to \(when)") }
        return nil
    }

    private var late: Bool {
        if case .reminder(let late) = message.kind { return late }
        return false
    }

    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: item?.checked != nil ? "checkmark.circle.fill" : "bell.fill")
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(outcome ?? (late ? String(localized: "Reminder, a little late") : String(localized: "Reminder")))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(message.text)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    #if os(macOS)
                    .textSelection(.enabled)
                    #endif
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Settings › Reminders: what's waiting, with Cancel, and whether this device gets
/// notifications for them.
struct RemindersSection: View {
    @Environment(ChatStore.self) private var store
    @Environment(Notifications.self) private var notifications
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            if store.upcoming.isEmpty {
                Text("None yet")
                    .foregroundStyle(.secondary)
            }
            ForEach(store.upcoming) { item in
                HStack {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.text).lineLimit(2)
                            Text(item.repeats.map { r in item.when.map { "\(r) \u{00B7} Next: \($0)" } ?? r } ?? item.schedule)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: item.kind == .reminder ? "bell" : "clock.arrow.circlepath")
                    }
                    Spacer()
                    Button("Cancel", role: .destructive) {
                        Task { await store.cancel(item) }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Cancel \(item.text)")
                }
            }
        } header: {
            Text("Reminders")
        } footer: {
            Text("Ask Kip to remind you of something or to do something later, once or on a schedule. Your Mac keeps them and they go off even when Kip is closed.")
        }
        Section {
            switch notifications.permission {
            case .allowed:
                Label("Notifications are on", systemImage: "checkmark.circle")
            case .notAsked:
                Button("Turn On Notifications") {
                    Task { await notifications.turnOn() }
                }
            case .denied:
                HStack {
                    Text("Notifications are off")
                    Spacer()
                    Button("Open Settings") {
                        if let url = Notifications.settingsURL { openURL(url) }
                    }
                    .buttonStyle(.borderless)
                }
            case .unknown:
                EmptyView()
            }
        } header: {
            Text("This Device")
        } footer: {
            Text("With notifications on, this device rings for each reminder even when it can\u{2019}t reach your Mac.")
        }
        .task {
            await notifications.refresh()
            await store.refreshSchedule()
        }
    }
}

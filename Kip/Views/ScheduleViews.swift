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
        }
        .padding(14)
        .frame(maxWidth: 560, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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

/// A reminder going off, in the conversation: a bell and its words, from Kip.
struct ReminderLine: View {
    let message: ChatMessage

    private var late: Bool {
        if case .reminder(let late) = message.kind { return late }
        return false
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "bell.fill")
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(late ? "Reminder, a little late" : "Reminder")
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

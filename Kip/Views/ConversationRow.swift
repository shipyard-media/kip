import KipKit
import SwiftUI

/// One conversation in the sidebar, laid out like a mail or message list row.
struct ConversationRow: View {
    @Environment(ChatStore.self) private var store
    let conversation: ConversationSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(conversation.title ?? String(localized: "New Message"))
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let date = conversation.updated {
                    Text(RelativeDay.string(for: date))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            status
                .font(.subheadline)
                .lineLimit(2)
        }
        // Room to breathe between rows, as in Mail and Messages.
        .padding(.vertical, 7)
        .padding(.horizontal, 2)
    }

    @ViewBuilder
    private var status: some View {
        let waiting = store.approvals(in: conversation.id).count
        if waiting > 0 {
            Label(waiting == 1 ? String(localized: "Waiting for your OK") : String(localized: "\(waiting) requests waiting for your OK"),
                  systemImage: "hand.raised.fill")
                .foregroundStyle(Color("Sunset"))
        } else if store.isWorking(in: conversation.id) {
            Text(store.currentStep(in: conversation.id).map { "\($0.present)\u{2026}" } ?? String(localized: "Kip is on it\u{2026}"))
                .foregroundStyle(.tint)
        } else if let last = store.messages[conversation.id]?.last {
            Text(verbatim: PlainText.preview(last.text))
                .foregroundStyle(.secondary)
        }
    }
}

/// Dates the way list rows show them: a time today, "Yesterday", a weekday this week, then a date.
enum RelativeDay {
    static func string(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) {
            return String(localized: "Yesterday")
        }
        if let days = calendar.dateComponents([.day], from: date, to: now).day, days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(date: .numeric, time: .omitted)
    }
}

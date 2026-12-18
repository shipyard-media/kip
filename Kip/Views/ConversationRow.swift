import KipKit
import SwiftUI

/// One conversation in the sidebar, laid out like a row in Messages: the title and time, a gray
/// preview under them, and a dot in the leading margin when something in it waits for you.
struct ConversationRow: View {
    @Environment(ChatStore.self) private var store
    let conversation: ConversationSummary

    /// The width the dot sits in, left of the text on every row, so titles line up.
    static let dotColumn: CGFloat = 10

    var body: some View {
        let waiting = store.approvals(in: conversation.id)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle()
                .fill(waiting.isEmpty ? Color.clear : Color("Sunset"))
                .frame(width: Self.dotColumn, height: Self.dotColumn)
                .accessibilityHidden(waiting.isEmpty)
                .accessibilityLabel(Text("Needs your approval"))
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
                Text(preview(waiting: waiting))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2, reservesSpace: true)
            }
            // The separator starts where the text does, as in Messages.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
        // Room to breathe between rows, as in Mail and Messages.
        .padding(.vertical, 7)
        .padding(.horizontal, 2)
        .task(id: conversation.id) {
            // Loads the messages behind the preview once; opening the conversation reuses them.
            await store.open(conversation.id)
        }
    }

    /// What waits for you, else what the agent is doing, else the last message.
    private func preview(waiting: [Approval]) -> String {
        if let first = waiting.first {
            let what = first.title
            return waiting.count == 1 ? what : String(localized: "\(what), and \(waiting.count - 1) more")
        }
        if store.isWorking(in: conversation.id) {
            return store.currentStep(in: conversation.id).map { "\($0.present)\u{2026}" } ?? String(localized: "Kip is on it\u{2026}")
        }
        if let last = store.messages[conversation.id]?.last(where: { !$0.text.isEmpty }) {
            return PlainText.preview(last.text)
        }
        return ""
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

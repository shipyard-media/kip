import KipKit
import SwiftUI

/// "While you were away": one card with what came back, what needs you on top (kip#160). Above
/// the list on iPhone, and on the New Message screen on the Mac and iPad.
struct AwayCard: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(AwayWatch.self) private var watch
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let news: AwayNews
    /// The New Message screen already says good evening.
    var greets = true

    @State private var showsAll = false

    var body: some View {
        let page = news.page(all: showsAll)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    if greets {
                        Text(Greeting.now)
                            .font(.headline)
                    }
                    Text(news.heading())
                        .font(greets ? .subheadline : .headline)
                        .foregroundStyle(greets ? .secondary : .primary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { watch.seen() }
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(.fill.tertiary, in: Circle())
                        #if os(iOS)
                        .padding(8)
                        .contentShape(Rectangle())
                        .padding(-8)
                        #endif
                }
                .buttonStyle(.plain)
                .help("Close")
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 6)

            ForEach(page.rows) { row in
                Divider().padding(.leading, 46)
                Button {
                    // Opening it takes the card away (see `KipApp`).
                    navigator.show(.conversation(row.conv))
                } label: {
                    AwayRow(row: row)
                }
                .buttonStyle(.plain)
            }
            if page.more > 0 {
                Divider().padding(.leading, 46)
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { showsAll = true }
                } label: {
                    Text("\(page.more) more")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(maxWidth: .infinity, minHeight: AwayRow.height, alignment: .leading)
                        .padding(.leading, 46)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, 4)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6))
        }
        .accessibilityElement(children: .contain)
    }
}

private struct AwayRow: View {
    let row: AwayNews.Row

    #if os(iOS)
    static let height: CGFloat = 44
    #else
    static let height: CGFloat = 32
    #endif

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title)
                    .font(.body.weight(row.kind == .needsYou ? .medium : .regular))
                    .lineLimit(1)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .frame(minHeight: Self.height)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch row.kind {
        case .needsYou: return "hand.raised.fill"
        case .unfinished: return "exclamationmark.circle.fill"
        case .finished: return "checkmark.circle.fill"
        case .reminder: return "bell.fill"
        }
    }

    private var tint: Color {
        switch row.kind {
        case .needsYou: return Color("Sunset")
        case .unfinished: return .red
        case .finished: return .green
        case .reminder: return .accentColor
        }
    }

    private var detail: String {
        switch row.kind {
        case .needsYou:
            return row.ask.map { String(localized: "Needs you: \($0)") } ?? String(localized: "Needs you")
        case .unfinished:
            return at(String(localized: "Couldn\u{2019}t finish"))
        case .finished:
            return at(String(localized: "Finished"))
        case .reminder:
            return at(String(localized: "Reminder"))
        }
    }

    private func at(_ what: String) -> String {
        guard let date = row.date else { return what }
        return "\(what) \u{00B7} \(RelativeDay.string(for: date))"
    }
}

/// "Good morning", by the clock.
enum Greeting {
    static var now: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return String(localized: "Good morning")
        case 12..<17: return String(localized: "Good afternoon")
        case 17..<22: return String(localized: "Good evening")
        default: return String(localized: "Hello")
        }
    }
}

extension ChatStore {
    /// What came back since you last looked, when the card for it is due. nil: no card.
    func awayNews(_ watch: AwayWatch) -> AwayNews? {
        guard let since = watch.since else { return nil }
        return AwayNews(since: since, conversations: conversations, approvals: pendingApprovals, scheduled: scheduled,
                        working: Set(conversations.map(\.id).filter { isWorking(in: $0) }), open: watch.open,
                        title: title(of:))
    }
}

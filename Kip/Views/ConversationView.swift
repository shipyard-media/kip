import KipKit
import SwiftUI

/// One conversation: the messages, what the agent is doing, anything waiting for your OK,
/// and the field you write in. With no `conv`, it's a new message.
struct ConversationView: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    let conv: String?

    @State private var draft = ""
    @FocusState private var composing: Bool

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    // A short conversation sits at the bottom, as in Messages. The content fills the
                    // pane, so the scroll view's top edge (and on the Mac, the line drawn there) stays
                    // under the toolbar instead of crossing the pane where the messages start.
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { row in
                                rowView(row)
                            }
                            if let conv {
                                footer(for: conv)
                            }
                            Color.clear
                                .frame(height: 1)
                                .id(Self.bottom)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                    .frame(minHeight: geometry.size.height)
                }
                .defaultScrollAnchor(.bottom)
                #if os(iOS)
                .scrollDismissesKeyboard(.interactively)
                #endif
                .onChange(of: scrollKey) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(Self.bottom, anchor: .bottom)
                    }
                }
            }
        }
        .overlay {
            if conv == nil, draft.isEmpty {
                ContentUnavailableView("New Message", systemImage: "square.and.pencil",
                                       description: Text("Ask your agent anything."))
                    .allowsHitTesting(false)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Composer(text: $draft, isWorking: conv.map(store.isWorking(in:)) ?? false, focus: $composing) {
                send()
            } onStop: {
                guard let conv else { return }
                Task { await store.stopRun(in: conv) }
            }
            .disabled(!store.isSetUp)
        }
        .navigationTitle(conv.map(store.title(of:)) ?? String(localized: "New Message"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: conv) {
            if let conv { await store.open(conv) }
        }
        .onAppear {
            if conv == nil { composing = true }
        }
    }

    // MARK: Rows

    private static let bottom = "bottom"

    private enum Row: Identifiable {
        case time(Date)
        case message(ChatMessage, groupedWithNext: Bool)

        var id: String {
            switch self {
            case .time(let date): return "time-\(date.timeIntervalSince1970)"
            case .message(let m, _): return m.id
            }
        }
    }

    /// Messages with a time between any two that are more than 15 minutes apart, as Messages does.
    /// A question still waiting for you shows as its card below, not here.
    private var rows: [Row] {
        guard let conv, var messages = store.messages[conv] else { return [] }
        let waiting = Set(store.approvals(in: conv).map(\.id))
        messages.removeAll { $0.kind == .question && waiting.contains($0.about ?? "") }
        var rows: [Row] = []
        var lastDate: Date?
        for (i, message) in messages.enumerated() {
            if let date = message.date, lastDate.map({ date.timeIntervalSince($0) > 15 * 60 }) ?? true {
                rows.append(.time(date))
            }
            if let date = message.date { lastDate = date }
            let next = i + 1 < messages.count ? messages[i + 1] : nil
            let grouped = message.isBubble && next?.isBubble == true && next?.role == message.role
            rows.append(.message(message, groupedWithNext: grouped))
        }
        return rows
    }

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        switch row {
        case .time(let date):
            Text(date, format: Date.FormatStyle(date: .abbreviated, time: .shortened))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 14)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity)
        case .message(let message, let grouped):
            if case .record(let record) = message.kind {
                RecordLine(record: record)
                    .padding(.bottom, 10)
            } else {
                MessageBubble(message: message) {
                    guard let conv else { return }
                    Task { await store.retry(message, in: conv) }
                }
                .padding(.bottom, grouped ? 2 : 10)
            }
        }
    }

    @ViewBuilder
    private func footer(for conv: String) -> some View {
        if store.isThinking(in: conv) {
            TypingIndicator(activity: store.activity[conv])
                .padding(.bottom, 10)
        } else if let tool = store.activity[conv] {
            ActivityCaption(tool: tool)
                .padding(.bottom, 10)
        }
        if let error = store.runErrors[conv] {
            Label(error, systemImage: "exclamationmark.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .padding(.vertical, 8)
        }
        ForEach(store.approvals(in: conv)) { approval in
            ApprovalCard(approval: approval)
                .padding(.vertical, 6)
        }
    }

    /// Changes whenever something new should scroll into view.
    private var scrollKey: [Int] {
        guard let conv else { return [] }
        let messages = store.messages[conv] ?? []
        return [
            messages.count,
            messages.last?.text.count ?? 0,
            store.isThinking(in: conv) ? 1 : 0,
            store.approvals(in: conv).count,
        ]
    }

    // MARK: Sending

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        let current = conv
        Task {
            if let sentTo = await store.send(text, in: current), current == nil {
                navigator.selection = .conversation(sentTo)
            } else if current == nil {
                draft = text
            }
        }
    }
}

/// The agent is working but hasn't started its reply: an incoming bubble with an animated
/// ellipsis, and what it's doing underneath.
struct TypingIndicator: View {
    var activity: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "ellipsis")
                .font(.title2.weight(.semibold))
                .symbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeating)
                .foregroundStyle(.secondary)
                .frame(width: 56, height: 36)
                .background(Color("IncomingBubble"), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if let activity {
                ActivityCaption(tool: activity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(activity.map { ToolLabel.describe($0) } ?? String(localized: "Your agent is writing"))
    }
}

/// "Reading a web page", under the agent's side of the conversation. Never the tool's own name.
struct ActivityCaption: View {
    let tool: String

    var body: some View {
        Label {
            Text(ToolLabel.describe(tool))
        } icon: {
            Image(systemName: "gearshape.2")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 4)
    }
}

/// What became of something that waited for you, kept where it happened in the conversation:
/// one centered line, the way Messages notes a change to a group.
struct RecordLine: View {
    let record: Record

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }

    /// "Reading a file, README.md", or nothing for a question (its text is just above).
    private var subject: String? {
        guard let title = record.title, !title.isEmpty else { return nil }
        guard let target = record.target, !target.isEmpty else { return title }
        return "\(title), \(target)"
    }

    private var text: LocalizedStringKey {
        switch (record.outcome, subject) {
        case (.allowed, let subject?): return "Allowed: \(subject)"
        case (.allowed, nil): return "Allowed"
        case (.denied, let subject?): return "Didn\u{2019}t allow: \(subject)"
        case (.denied, nil): return "Didn\u{2019}t allow"
        case (.declined, _): return "Declined to answer"
        case (.unanswered, let subject?): return "Not answered, so it didn\u{2019}t go ahead: \(subject)"
        case (.unanswered, nil): return "Not answered"
        }
    }

    private var symbol: String {
        switch record.outcome {
        case .allowed: return "checkmark.circle"
        case .denied, .declined: return "xmark.circle"
        case .unanswered: return "clock"
        }
    }
}

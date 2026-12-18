import KipKit
import SwiftUI

/// One conversation: the messages, what the agent is doing, anything waiting for your OK,
/// and the field you write in. With no `conv`, it's a new message.
struct ConversationView: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    let conv: String?
    /// The viewer on iPhone and iPad, and the share link sheet on the Mac.
    @State private var opener = PreviewOpener()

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
        .environment(opener)
        #if os(iOS)
        .fullScreenCover(item: $opener.presented) { preview in
            NavigationStack {
                PreviewViewer(preview: preview)
            }
            .environment(store)
        }
        #else
        .sheet(item: $opener.sharing) { preview in
            ShareLinkSheet(preview: preview)
                .environment(store)
        }
        #endif
        .onAppear {
            if conv == nil { composing = true }
        }
    }

    // MARK: Rows

    private static let bottom = "bottom"

    private enum Row: Identifiable {
        case time(Date)
        case message(ChatMessage, groupedWithNext: Bool)
        /// Something the agent made, just before what it said about it.
        case preview(AgentPreview)

        var id: String {
            switch self {
            case .time(let date): return "time-\(date.timeIntervalSince1970)"
            case .message(let m, _): return m.id
            case .preview(let p): return "preview-\(p.id)"
            }
        }
    }

    /// Messages with a time between any two that are more than 15 minutes apart, as Messages does.
    /// What the agent showed in a run comes just before its last reply in that run.
    private var rows: [Row] {
        guard let conv, let messages = store.messages[conv] else { return [] }
        var lastReply: [String: Int] = [:]
        for (i, message) in messages.enumerated() where message.role == .assistant {
            if let run = message.run { lastReply[run] = i }
        }
        var rows: [Row] = []
        var lastDate: Date?
        for (i, message) in messages.enumerated() {
            if let date = message.date, lastDate.map({ date.timeIntervalSince($0) > 15 * 60 }) ?? true {
                rows.append(.time(date))
            }
            if let date = message.date { lastDate = date }
            if let run = message.run, lastReply[run] == i {
                for preview in store.previews(in: conv, run: run) {
                    rows.append(.preview(preview))
                }
            }
            let next = i + 1 < messages.count ? messages[i + 1] : nil
            rows.append(.message(message, groupedWithNext: next?.role == message.role))
        }
        // Shown while the agent is still working, before it says anything about it.
        for preview in store.previewsWithoutReply(in: conv) {
            rows.append(.preview(preview))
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
            MessageBubble(message: message) {
                guard let conv else { return }
                Task { await store.retry(message, in: conv) }
            }
            .padding(.bottom, grouped ? 2 : 10)
        case .preview(let preview):
            PreviewCard(preview: preview)
                .padding(.bottom, 4)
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
            store.previews[conv]?.count ?? 0,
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

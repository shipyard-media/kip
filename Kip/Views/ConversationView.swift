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
    @State private var attachments: [OutgoingAttachment] = []
    @State private var dropping = false
    @FocusState private var composing: Bool
    /// A new conversation's first message, shown while the conversation is being made.
    @State private var pending: String?
    /// The photos and files that go with it.
    @State private var pendingFiles: [OutgoingAttachment] = []
    /// Whether you're reading the latest messages. Only then does the conversation follow new
    /// messages, the keyboard and a growing field; scroll up and it stays where you are.
    @State private var atBottom = true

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
                .modifier(TrackBottom(atBottom: $atBottom))
                .onChange(of: scrollKey) {
                    guard atBottom else { return }
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(Self.bottom, anchor: .bottom)
                    }
                }
                // The keyboard coming up, or the field growing a line, makes the pane shorter.
                // Without this the newest messages would end up behind them. Only when it gets
                // shorter: while the keyboard goes away (above all when you swipe it down) the
                // pane grows every frame, and scrolling then fights your finger and can leave the
                // keyboard stuck part of the way down. A taller pane keeps the bottom in view anyway.
                .onChange(of: geometry.size.height) { old, new in
                    guard atBottom, new < old else { return }
                    proxy.scrollTo(Self.bottom, anchor: .bottom)
                }
            }
        }
        .overlay {
            if conv == nil, draft.isEmpty, attachments.isEmpty, pending == nil {
                ContentUnavailableView("New Message", systemImage: "square.and.pencil",
                                       description: Text("Ask your agent anything."))
                    .allowsHitTesting(false)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Composer(text: $draft, attachments: $attachments, canAttach: store.canAttach,
                     isWorking: conv.map(store.isWorking(in:)) ?? false, focus: $composing) {
                send()
            } onStop: {
                guard let conv else { return }
                Task { await store.stopRun(in: conv) }
            } onAttach: { items in
                attach(items)
            }
            .environment(\.dictationOwner, conv ?? "new")
            .disabled(!store.isSetUp)
        }
        // Drop photos and files anywhere in the conversation to add them to your message.
        .onDrop(of: [.fileURL, .image, .movie], isTargeted: $dropping) { providers in
            guard store.canAttach, store.isSetUp else { return false }
            attach(providers.map(IncomingItem.provider))
            return true
        }
        .overlay {
            if dropping, store.canAttach {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .modifier(ConversationNaming(conv: conv))
        // The steps the agent is working through, pinned under the title so you can always
        // see where it is, however far you scroll.
        .safeAreaInset(edge: .top, spacing: 0) {
            if let conv {
                PlanBar(conv: conv)
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if store.canChooseModels {
                #if os(iOS)
                ToolbarItem(placement: .principal) {
                    ConversationTitle(title: title, conv: conv)
                }
                #else
                ToolbarItem(placement: .automatic) {
                    ModelMenu(conv: conv)
                }
                #endif
            }
        }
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

    private var title: String {
        conv.map(store.title(of:)) ?? String(localized: "New Message")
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
    /// A question still waiting for you shows as its card below, not here. What the agent showed
    /// in a run comes just before its last reply in that run.
    private var rows: [Row] {
        if conv == nil, let pending {
            let message = ChatMessage(id: "pending", role: .user, text: pending, status: .sending,
                                      attachments: pendingFiles.map(\.attachment))
            return [.message(message, groupedWithNext: false)]
        }
        guard let conv, var messages = store.messages[conv] else { return [] }
        let waiting = Set(store.approvals(in: conv).map(\.id))
        messages.removeAll { $0.kind == .question && waiting.contains($0.about ?? "") }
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
            let grouped = message.isBubble && next?.isBubble == true && next?.role == message.role
            rows.append(.message(message, groupedWithNext: grouped))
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
            if case .record(let record) = message.kind {
                RecordLine(record: record)
                    .padding(.bottom, 10)
            } else {
                MessageBubble(message: message, conv: conv) {
                    guard let conv else { return }
                    Task { await store.retry(message, in: conv) }
                }
                .padding(.bottom, grouped ? 2 : 10)
                if message.role == .assistant, message.status == .sent {
                    ForEach(Array(PullRequestRef.find(in: message.text).prefix(3))) { ref in
                        PullRequestCard(ref: ref)
                            .padding(.bottom, 10)
                    }
                }
            }
        case .preview(let preview):
            PreviewCard(preview: preview)
                .padding(.bottom, 4)
        }
    }

    @ViewBuilder
    private func footer(for conv: String) -> some View {
        if store.isThinking(in: conv) {
            TypingIndicator(activity: store.activity[conv], agent: store.activityAgent[conv])
                .padding(.bottom, 10)
        } else if let tool = store.activity[conv] {
            ActivityCaption(tool: tool, agent: store.activityAgent[conv])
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
        ForEach(store.modelOffers(in: conv)) { offer in
            ModelOfferCard(offer: offer)
                .padding(.vertical, 6)
        }
        ForEach(store.timedOut(in: conv)) { approval in
            TimedOutCard(approval: approval)
                // Its own identity, so SwiftUI doesn't reuse the waiting card it replaces.
                .id("timed-out-\(approval.id)")
                .padding(.vertical, 6)
        }
    }

    /// Changes whenever something new should scroll into view.
    private var scrollKey: [Int] {
        guard let conv else { return [pending == nil ? 0 : 1] }
        let messages = store.messages[conv] ?? []
        return [
            messages.count,
            messages.last?.text.count ?? 0,
            store.previews[conv]?.count ?? 0,
            store.isThinking(in: conv) ? 1 : 0,
            store.approvals(in: conv).count,
            store.modelOffers(in: conv).count,
            store.timedOut(in: conv).count,
        ]
    }

    // MARK: Sending

    /// Clears the field and shows the message straight away; the agent hears about it after.
    /// Sending always brings you back to the newest messages, as in Messages.
    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = attachments
        // While a new conversation is being made, a second Send would make a second one.
        guard !text.isEmpty || !files.isEmpty, pending == nil else { return }
        draft = ""
        attachments = []
        atBottom = true
        let current = conv
        if current == nil {
            pending = text
            pendingFiles = files
        }
        Task {
            let sentTo = await store.send(text, attachments: files, in: current)
            guard current == nil else { return }
            pending = nil
            pendingFiles = []
            if let sentTo {
                navigator.selection = .conversation(sentTo)
            } else if draft.isEmpty {
                draft = text
                attachments = files
            }
        }
    }

    /// Adds photos and files to the message you're writing, and says why any couldn't be.
    private func attach(_ items: [IncomingItem]) {
        Task {
            if let problem = await AttachmentIntake.add(items, to: $attachments) {
                store.alert = problem.localizedDescription
            }
            composing = true
        }
    }
}

/// Keeps `atBottom` up to date from where you scroll (macOS 15 and iOS 18 onwards; before that
/// the conversation always follows new messages, as it used to). Only your own scrolling counts:
/// the conversation's own animated scrolls, the keyboard and a growing field don't make it think
/// you've scrolled away.
private struct TrackBottom: ViewModifier {
    @Binding var atBottom: Bool

    @State private var userScrolling = false
    @State private var distanceFromEnd: CGFloat = 0

    /// How close to the end still counts as reading the latest messages.
    private static let slack: CGFloat = 60

    private struct Edge: Equatable {
        var paneHeight: CGFloat
        var distanceFromEnd: CGFloat
    }

    func body(content: Content) -> some View {
        if #available(iOS 18, macOS 15, *) {
            content
                .onScrollGeometryChange(for: Edge.self, of: { geometry in
                    Edge(paneHeight: geometry.containerSize.height,
                         distanceFromEnd: geometry.contentSize.height - geometry.visibleRect.maxY)
                }) { old, new in
                    distanceFromEnd = new.distanceFromEnd
                    // A change of the pane's height is the keyboard or the field, not you.
                    if old.paneHeight == new.paneHeight, userScrolling {
                        atBottom = distanceFromEnd <= Self.slack
                    }
                }
                .onScrollPhaseChange { _, phase in
                    switch phase {
                    case .tracking, .interacting, .decelerating:
                        userScrolling = true
                    case .idle:
                        if userScrolling { atBottom = distanceFromEnd <= Self.slack }
                        userScrolling = false
                    default:
                        userScrolling = false
                    }
                }
        } else {
            content
        }
    }
}

/// The conversation's name as the title. Like a document's, it's a menu with Rename, which
/// edits the title in place, and Delete. A new message has a plain title until it's sent.
private struct ConversationNaming: ViewModifier {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    let conv: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let conv {
            content
                .navigationTitle(Binding(
                    get: { store.title(of: conv) },
                    set: { name in Task { await store.rename(conv, to: name) } }
                ))
                .toolbarTitleMenu {
                    RenameButton()
                    Divider()
                    Button("Delete Conversation…", systemImage: "trash", role: .destructive) {
                        navigator.delete(conv, in: store)
                    }
                }
        } else {
            content
                .navigationTitle(String(localized: "New Message"))
        }
    }
}

/// The agent is working but hasn't started its reply: an incoming bubble with an animated
/// ellipsis, and what it's doing underneath.
struct TypingIndicator: View {
    var activity: String?
    var agent: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "ellipsis")
                .font(.title2.weight(.semibold))
                .symbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeating)
                .foregroundStyle(.secondary)
                .frame(width: 56, height: 36)
                .background(Color("IncomingBubble"), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if let activity {
                ActivityCaption(tool: activity, agent: agent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(activity.map { ToolLabel.describe($0, agent: agent) } ?? String(localized: "Your agent is writing"))
    }
}

/// "Reading a web page", under the agent's side of the conversation. Never the tool's own name.
struct ActivityCaption: View {
    let tool: String
    var agent: String?

    var body: some View {
        Label {
            Text(ToolLabel.describe(tool, agent: agent))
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

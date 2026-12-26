import KipKit
import SwiftUI

/// Which of a chat's replies you're pointing at, and whose steps are open. Kept by the
/// conversation, because a reply's words and its buttons are rows of their own.
@MainActor
@Observable
final class ReplyFocus {
    struct Reply: Identifiable, Equatable {
        let conv: String
        let run: String
        var id: String { run }
    }

    /// The row under the pointer, on the Mac, and the reply it's part of.
    var pointed: (row: String, run: String)?
    /// The reply whose steps are open.
    var steps: Reply?
}

/// What's known about Kip's work for one finished reply.
@MainActor
struct FinishedReply {
    let rows: [WorkOutline.Row]
    let plan: AgentPlan?
    /// "Worked for 8 seconds, 1 step". Nil when nothing is known.
    let title: String?

    var hasSteps: Bool { !rows.isEmpty || plan != nil }

    init(run: String, conv: String, store: ChatStore) {
        let messages = store.messages[conv] ?? []
        let steps = store.work(in: conv, run: run)
        rows = WorkOutline.rows(steps, records: messages.compactMap { message in
            guard message.run == run, case .record(let record) = message.kind else { return nil }
            return DatedRecord(record, date: message.date, step: message.about)
        })
        // A checklist with something left on it stays within reach, on the newest reply.
        let isNewest = store.activeRuns[conv] == nil && messages.last { $0.role == .assistant && $0.run != nil }?.run == run
        plan = isNewest ? store.visiblePlan(in: conv) : nil
        title = FinishedWork.menuTitle(rows: rows, steps: steps, time: store.runTimes[run], plan: plan)
    }
}

/// Under Kip's reply to a request: Copy, Try Again, a thumbs up or down, and three dots with how
/// long it took and its steps (kip#231).
///
/// The thumbs are kept on this device, so you can mark what worked; nothing is sent.
struct ReplyActions: View {
    @Environment(ReplyFocus.self) private var focus
    /// The reply's last words. Without any there's nothing to copy or to mark.
    let message: ChatMessage?
    let conv: String
    let run: String

    var body: some View {
        HStack(spacing: 0) {
            if let message {
                ReplyButtons(message: message, conv: conv, run: run)
            }
            ReplyDots(conv: conv, run: run)
                #if os(macOS)
                .popover(isPresented: Binding(
                    get: { focus.steps?.run == run },
                    set: { if !$0 { focus.steps = nil } }
                ), arrowEdge: .bottom) {
                    ReplySteps(conv: conv, run: run)
                }
                #endif
        }
        #if os(iOS)
        .font(.callout)
        #else
        .font(.footnote)
        #endif
        .foregroundStyle(.secondary)
    }
}

private struct ReplyButtons: View {
    @Environment(ChatStore.self) private var store
    let message: ChatMessage
    let conv: String
    let run: String
    @AppStorage private var rating: Int
    @State private var copied = false

    init(message: ChatMessage, conv: String, run: String) {
        self.message = message
        self.conv = conv
        self.run = run
        _rating = AppStorage(wrappedValue: 0, "rating.\(message.id)")
    }

    var body: some View {
        HStack(spacing: 0) {
            // Its left edge is the words' left edge.
            button(copied ? "Copied" : "Copy", symbol: copied ? "checkmark" : "doc.on.doc", isFirst: true) {
                store.copyReply(run: run, in: conv)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            }
            if store.canTryAgain(run: run, in: conv) {
                button("Try Again", symbol: "arrow.clockwise") {
                    Task { await store.tryAgain(run: run, in: conv) }
                }
            }
            button("Good Reply", symbol: rating == 1 ? "hand.thumbsup.fill" : "hand.thumbsup") {
                rating = rating == 1 ? 0 : 1
            }
            button("Bad Reply", symbol: rating == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown") {
                rating = rating == -1 ? 0 : -1
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: rating)
        #endif
    }

    private func button(_ title: LocalizedStringKey, symbol: String, isFirst: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .contentTransition(.symbolEffect(.replace))
                .modifier(ReplyButtonShape(isFirst: isFirst))
        }
        .buttonStyle(.borderless)
        .help(title)
        .accessibilityLabel(title)
    }
}

/// Room to hit around a small symbol.
private struct ReplyButtonShape: ViewModifier {
    var isFirst = false

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .frame(width: isFirst ? 28 : 38, height: 44, alignment: isFirst ? .leading : .center)
            .contentShape(Rectangle())
        #else
        content
            .frame(width: isFirst ? 22 : 28, height: 24, alignment: isFirst ? .leading : .center)
            .contentShape(Rectangle())
        #endif
    }
}

/// The three dots: how long the reply took and how many steps, which opens them. Not there when
/// nothing is known about it, as in a chat from before Kip kept the time.
private struct ReplyDots: View {
    @Environment(ChatStore.self) private var store
    let conv: String
    let run: String

    var body: some View {
        let reply = FinishedReply(run: run, conv: conv, store: store)
        if reply.title != nil {
            Menu {
                ReplyWorkItem(reply: reply, conv: conv, run: run)
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Color.secondary)
                    .modifier(ReplyButtonShape())
            }
            #if os(macOS)
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            #endif
            .help("Time and Steps")
            .accessibilityLabel("Time and Steps")
        }
    }
}

/// "Worked for 8 seconds, 1 step", in a menu. Tapping it opens the steps, when there are any.
private struct ReplyWorkItem: View {
    @Environment(ReplyFocus.self) private var focus
    let reply: FinishedReply
    let conv: String
    let run: String

    var body: some View {
        if let title = reply.title {
            if reply.hasSteps {
                Button(title, systemImage: "list.bullet") { focus.steps = ReplyFocus.Reply(conv: conv, run: run) }
            } else {
                Text(title)
            }
        }
    }
}

/// What you get when you touch and hold Kip's words, or click them with the other button on the
/// Mac: the same as under the newest reply. Until Kip is done there's only Copy.
struct ReplyHold: ViewModifier {
    let message: ChatMessage
    let conv: String?

    func body(content: Content) -> some View {
        content.contextMenu { ReplyMenu(message: message, conv: conv) }
    }
}

private struct ReplyMenu: View {
    @Environment(ChatStore.self) private var store
    let message: ChatMessage
    let conv: String?

    var body: some View {
        if let conv, let run = message.run, store.activeRuns[conv] != run,
           let last = ReplySegments.lastWords(run: run, in: store.messages[conv] ?? []) {
            ReplyMenuItems(last: last, conv: conv, run: run)
        } else {
            Button("Copy", systemImage: "doc.on.doc") { Clipboard.copy(message.text) }
        }
    }
}

private struct ReplyMenuItems: View {
    @Environment(ChatStore.self) private var store
    let conv: String
    let run: String
    @AppStorage private var rating: Int

    init(last: ChatMessage, conv: String, run: String) {
        self.conv = conv
        self.run = run
        _rating = AppStorage(wrappedValue: 0, "rating.\(last.id)")
    }

    var body: some View {
        Button("Copy", systemImage: "doc.on.doc") { store.copyReply(run: run, in: conv) }
        if store.canTryAgain(run: run, in: conv) {
            Button("Try Again", systemImage: "arrow.clockwise") {
                Task { await store.tryAgain(run: run, in: conv) }
            }
        }
        Button("Good Reply", systemImage: rating == 1 ? "hand.thumbsup.fill" : "hand.thumbsup") { rating = rating == 1 ? 0 : 1 }
        Button("Bad Reply", systemImage: rating == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown") { rating = rating == -1 ? 0 : -1 }
        let reply = FinishedReply(run: run, conv: conv, store: store)
        if reply.title != nil {
            Divider()
            ReplyWorkItem(reply: reply, conv: conv, run: run)
        }
    }
}

private extension ChatStore {
    func copyReply(run: String, in conv: String) {
        Clipboard.copy(ReplySegments.replyText(run: run, in: messages[conv] ?? []))
    }

    func canTryAgain(run: String, in conv: String) -> Bool {
        request(for: run, in: conv) != nil && !isWorking(in: conv)
    }
}

/// The steps behind a finished reply: a sheet on iPhone and iPad, a popover on the Mac.
struct ReplySteps: View {
    @Environment(ChatStore.self) private var store
    #if os(iOS)
    @Environment(\.dismiss) private var dismiss
    #endif
    let conv: String
    let run: String

    var body: some View {
        let reply = FinishedReply(run: run, conv: conv, store: store)
        #if os(iOS)
        NavigationStack {
            ScrollView {
                steps(of: reply)
                    .padding(.horizontal, 20)
            }
            .navigationTitle(Text(reply.title ?? ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        #else
        VStack(alignment: .leading, spacing: 8) {
            Text(reply.title ?? "")
                .font(.headline)
            // As tall as its steps, up to a point.
            ViewThatFits(in: .vertical) {
                steps(of: reply)
                ScrollView { steps(of: reply) }
            }
            .frame(maxHeight: 360)
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
        #endif
    }

    private func steps(of reply: FinishedReply) -> some View {
        StepsDone(plan: reply.plan, isWorking: false, rows: reply.rows, run: run)
    }
}

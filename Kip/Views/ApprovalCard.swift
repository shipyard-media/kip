import KipKit
import SwiftUI

/// Something the agent wants your OK for, or a question it asked you.
struct ApprovalCard: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    let approval: Approval
    /// In the Approvals list, a link back to the conversation it came from.
    var showsConversation = false

    @State private var answer = ""
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label(kindTitle, systemImage: kindSymbol)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let expires = approval.expires, expires > .now {
                    TimeLeft(until: expires)
                } else if let created = approval.created {
                    Text(created, format: .relative(presentation: .named))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: approval.title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                if let target = approval.target, !target.isEmpty {
                    Text(verbatim: target)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
            }
            .accessibilityElement(children: .combine)
            if let detail = approval.detail, !detail.isEmpty {
                Text(detail)
                    .font(.callout.monospaced())
                    .lineLimit(8)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    #if os(macOS)
                    .textSelection(.enabled)
                    #endif
            }

            if approval.kind == .question {
                HStack(spacing: 8) {
                    TextField("Answer", text: $answer, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)
                        .onSubmit(sendAnswer)
                    Button("Send", action: sendAnswer)
                        .buttonStyle(.borderedProminent)
                        .disabled(answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working)
                }
                Button("Decline to Answer", role: .destructive) { decide(approve: false) }
                    .buttonStyle(.borderless)
                    .font(.callout)
                    .disabled(working)
            } else {
                HStack(spacing: 10) {
                    Button(role: .destructive) { decide(approve: false) } label: {
                        Text("Don't Allow").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button { decide(approve: true) } label: {
                        Text("Allow").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .controlSize(.large)
                .disabled(working)
            }

            if showsConversation, let conv = approval.conv {
                Button {
                    navigator.show(.conversation(conv))
                } label: {
                    Label("Open \u{201C}\(store.title(of: conv))\u{201D}", systemImage: "bubble.left.and.bubble.right")
                        .lineLimit(1)
                }
                .buttonStyle(.borderless)
                .font(.callout)
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6))
        }
    }

    private var kindTitle: LocalizedStringKey {
        switch approval.kind {
        case .tool: return "Wants your OK"
        case .question: return "Asks you"
        case .sandbox: return "Wants access"
        }
    }

    private var kindSymbol: String {
        switch approval.kind {
        case .tool: return "hand.raised"
        case .question: return "questionmark.bubble"
        case .sandbox: return "lock.open"
        }
    }

    private func decide(approve: Bool) {
        working = true
        Task {
            if approve {
                await store.approve(approval)
            } else {
                await store.deny(approval)
            }
            working = false
        }
    }

    private func sendAnswer() {
        let text = answer
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        working = true
        Task {
            await store.answer(approval, with: text)
            working = false
        }
    }
}

/// How long you have to answer, counting down: "9:41 left". The agent waits this long, and
/// nothing it asked about happens in the meantime.
struct TimeLeft: View {
    let until: Date

    var body: some View {
        Text("\(Text(timerInterval: Date.now...max(until, .now), countsDown: true)) left")
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityLabel(Text("Time left to answer"))
            .accessibilityValue(Text(until, format: .relative(presentation: .numeric)))
    }
}

/// An approval or question nobody answered in time. Nothing was allowed; Try Again asks the
/// agent to take the step again, which asks for your OK again.
struct TimedOutCard: View {
    @Environment(ChatStore.self) private var store
    let approval: Approval

    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Timed Out", systemImage: "clock.badge.xmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: approval.title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                if let target = approval.target, !target.isEmpty {
                    Text(verbatim: target)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                Text(approval.kind == .question
                     ? "Nobody answered in time, so your agent went on without an answer."
                     : "Nobody answered in time, so it wasn\u{2019}t allowed.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            .accessibilityElement(children: .combine)

            Button {
                working = true
                Task {
                    await store.tryAgain(approval)
                    working = false
                }
            } label: {
                Text("Try Again").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(working || !store.canTryAgain(approval))

            if !store.canTryAgain(approval) {
                Text("Finishing the last step\u{2026}")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6))
        }
    }
}

/// Everything waiting for your OK, across conversations.
struct ApprovalsView: View {
    @Environment(ChatStore.self) private var store

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(store.pendingApprovals) { approval in
                    ApprovalCard(approval: approval, showsConversation: true)
                }
            }
            .padding()
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .overlay {
            if store.pendingApprovals.isEmpty {
                ContentUnavailableView("No Approvals", systemImage: "checkmark.shield",
                                       description: Text("When your agent needs your OK, it shows up here."))
            }
        }
        .navigationTitle("Approvals")
        .refreshable { await store.refresh() }
    }
}

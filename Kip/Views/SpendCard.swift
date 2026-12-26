import KipKit
import SwiftUI

/// A request near the amount set for it (kip#219). Kip holds it where it is until you say how
/// to go on: as much again, no limit for this request, a total of your own, or finish now.
struct SpendCard: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    let approval: Approval
    let spend: SpendAsk
    /// In the Approvals list, a link back to the conversation it came from.
    var showsConversation = false

    @State private var working = false
    @State private var choosing = false
    @State private var total: Double?
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label {
                    Text("Paused")
                } icon: {
                    Image(systemName: "pause.circle")
                        .foregroundStyle(Color("Sunset"))
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                Spacer()
                if let expires = approval.expires, expires > .now {
                    TimeLeft(until: expires)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("This request has used about \(UsageWords.amount(spend.used))")
                    .font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)

            if choosing {
                chooser
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { choices }
                    VStack(spacing: 8) { choices }
                }
                .controlSize(.large)
                .disabled(working)
                Button("Finish Now") { send(.finish) }
                    .buttonStyle(.borderless)
                    .font(.callout)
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

    private var detail: String {
        let limit = UsageWords.amount(spend.limit)
        let first = String(localized: "Its limit is \(limit). Kip carries on from here once you choose.")
        return spend.guessed
            ? first + " " + String(localized: "The amount is a rough guess, since this model\u{2019}s price isn\u{2019}t known.")
            : first
    }

    @ViewBuilder private var choices: some View {
        Button { send(.add) } label: {
            Text("Add \(UsageWords.amount(spend.add))").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        Button { send(.removeLimit) } label: {
            Text("Remove Limit").frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .accessibilityHint(Text("For this request only"))
        Button {
            withAnimation(.snappy) { choosing = true }
            typing = true
        } label: {
            Text("Set a Limit\u{2026}").frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
    }

    /// Your own total for this request.
    private var chooser: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Limit for This Request", value: $total, format: .currency(code: "USD"), prompt: Text(UsageWords.amount(spend.limit * 2)))
                    .textFieldStyle(.roundedBorder)
                    .focused($typing)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .onSubmit(setTotal)
                // Not disabled while the amount is off: a number field on iPhone keeps what you
                // type until it loses focus, which tapping this does.
                Button("Set", action: setTotal)
                    .buttonStyle(.borderedProminent)
                    .disabled(working)
                Button("Cancel") {
                    typing = false
                    withAnimation(.snappy) { choosing = false }
                }
                .buttonStyle(.borderless)
            }
            Text("The most this request may use in all, above \(UsageWords.amount(spend.used)).")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func setTotal() {
        typing = false
        // The field hands over what you typed as it loses focus.
        Task {
            await Task.yield()
            guard let total, spend.allows(total: total) else {
                typing = true
                return
            }
            send(.total(total))
        }
    }

    private func send(_ answer: SpendAsk.Answer) {
        working = true
        Task {
            await store.answer(approval, with: spend.words(for: answer))
            working = false
        }
    }
}

import KipKit
import SwiftUI

/// Under an answer that isn't finished: why Kip stopped, in plain words, and the one step that
/// helps (kip#219). Today's usage limit has a card of its own, `LimitReachedCard`.
struct EarlyStopCard: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif
    let why: EarlyStop.Why
    let run: String
    let conv: String

    @State private var sending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol)
                    .foregroundStyle(Color("Sunset"))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(EarlyStopWords.title(why))
                        .font(.subheadline.weight(.semibold))
                    Text(EarlyStopWords.detail(why, isOwner: store.isMacOwner))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                Button(action: act) {
                    Text(actionTitle)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(sending)
                if why == .spend, store.isMacOwner, store.canManageUsage {
                    Button("Change Limit\u{2026}", action: showUsage)
                        .buttonStyle(.borderless)
                        .font(.footnote)
                }
            }
            .padding(.leading, 28)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var symbol: String {
        switch why {
        case .usage, .spend: "gauge.with.dots.needle.100percent"
        case .memory: "tray.full"
        case .repeating: "arrow.triangle.2.circlepath"
        case .other: "pause.circle"
        }
    }

    private var actionTitle: String {
        switch why {
        case .memory: String(localized: "Continue in a New Chat")
        case .repeating: String(localized: "Try Another Way")
        case .usage, .spend, .other: String(localized: "Keep Going")
        }
    }

    private func act() {
        switch why {
        case .memory:
            navigator.newMessage(startingWith: EarlyStopWords.newChat(
                asked: store.request(for: run, in: conv)?.text ?? "",
                answer: store.answer(of: run, in: conv)
            ))
        case .repeating:
            send(EarlyStopWords.anotherWay)
        case .usage, .spend, .other:
            send(EarlyStopWords.carryOn)
        }
    }

    private func send(_ text: String) {
        sending = true
        Task {
            await store.send(text, in: conv)
            sending = false
        }
    }

    private func showUsage() {
        navigator.settingsTab = .usage
        #if os(macOS)
        openSettings()
        #else
        navigator.showingSettings = true
        #endif
    }
}

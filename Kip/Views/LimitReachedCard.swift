import KipKit
import SwiftUI

/// When a request stopped because Kip reached today's usage limit: what happened in plain
/// words, when it starts again, and a way to raise the limit for today and carry on.
struct LimitReachedCard: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif
    let hit: UsageLimitHit
    let conv: String

    @State private var confirming = false
    @State private var raising = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "gauge.with.dots.needle.100percent")
                    .foregroundStyle(Color("Sunset"))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                // Only the Mac's owner can change the limit.
                if store.isMacOwner, hit.kind == .tokens, let usage = store.usage, usage.available {
                    Button {
                        confirming = true
                    } label: {
                        HStack(spacing: 6) {
                            Text("Raise for Today")
                            if raising { ProgressView().controlSize(.mini) }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(raising)
                    .confirmationDialog(RaiseWords.question(usage), isPresented: $confirming, titleVisibility: .visible) {
                        Button("Raise and Continue") { raise(usage) }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(continueDetail(usage))
                    }
                }
                if store.isMacOwner, hit.kind == .tokens {
                    Button("Change Limit\u{2026}", action: showSettings)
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
        .task { if store.usage == nil { await store.refreshUsage() } }
    }

    private var title: String {
        hit.kind == .tokens
            ? String(localized: "Kip reached today\u{2019}s limit")
            : String(localized: "Kip reached today\u{2019}s spending limit")
    }

    private var detail: String {
        var first: String
        if hit.kind == .tokens, let limit = hit.limit {
            first = String(localized: "It has used its \(UsageWords.tokens(Int(limit))) tokens for today, so it stopped before finishing.")
        } else if hit.kind == .dollars, let limit = hit.limit {
            first = String(localized: "It has spent its \(UsageWords.dollars(limit)) for today, so it stopped before finishing.")
        } else {
            first = String(localized: "It stopped before finishing.")
        }
        if let resets = hit.resetsAt {
            first += " " + String(localized: "It starts again \(UsageWords.reset(resets)).")
        }
        if !store.isMacOwner, hit.kind == .tokens {
            first += " " + String(localized: "Whoever set Kip up on the Mac can raise it sooner.")
        }
        return first
    }

    private func continueDetail(_ usage: UsageSummary) -> String {
        let rest = RaiseWords.detail(usage)
        let carryOn = store.earlyStop(in: conv) == nil
            ? String(localized: "Kip then sends your request again.")
            : String(localized: "Kip then carries on from here.")
        return rest.isEmpty ? carryOn : "\(rest) \(carryOn)"
    }

    /// The request the limit stopped: your newest message that started something.
    private var lastRequestRun: String? {
        guard let message = store.messages[conv]?.last(where: { $0.role == .user && $0.kind == .message && $0.run != nil }),
              let run = message.run, store.request(for: run, in: conv) != nil else { return nil }
        return run
    }

    private func raise(_ usage: UsageSummary) {
        raising = true
        Task {
            await store.raiseAndContinue(by: usage.raiseAmount, run: lastRequestRun, in: conv)
            raising = false
        }
    }

    private func showSettings() {
        navigator.settingsTab = .usage
        #if os(macOS)
        openSettings()
        #else
        navigator.showingSettings = true
        #endif
    }
}

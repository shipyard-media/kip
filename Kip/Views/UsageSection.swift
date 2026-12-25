import KipKit
import SwiftUI

/// Settings › Daily Usage: how much Kip has used today against its daily limit, about what
/// that cost, when it starts again, and the limit itself. Kip on your Mac stops for the day at
/// the limit, so a long task can't run up a bill you didn't expect.
struct UsageSection: View {
    @Environment(ChatStore.self) private var store
    @State private var confirmingRaise = false

    var body: some View {
        if store.canManageUsage {
            Section {
                if let usage = store.usage, usage.available {
                    today(usage)
                    limitPicker(usage)
                    raiseButton(usage)
                } else if store.usage?.available == false {
                    Text("Your Mac doesn\u{2019}t count model use, so there\u{2019}s no daily limit to set.")
                        .foregroundStyle(.secondary)
                } else {
                    HStack {
                        Text("Checking today\u{2019}s use\u{2026}").foregroundStyle(.secondary)
                        Spacer()
                        ProgressView().controlSize(.small)
                    }
                }
            } header: {
                Text("Daily Usage")
            } footer: {
                Text("Kip stops for the day when it reaches this limit, so a long task can\u{2019}t run up a bill you didn\u{2019}t expect. Costs are estimates from each model\u{2019}s published prices.")
            }
            .task {
                // Kept fresh while Settings is open; changes from other devices arrive by themselves.
                while !Task.isCancelled {
                    await store.refreshUsage()
                    try? await Task.sleep(for: .seconds(30))
                }
            }
            if store.canSetRequestLimit, let request = store.usage?.requestLimit {
                Section {
                    Picker("Limit for One Request", selection: requestBinding(request)) {
                        Text("No Limit").tag(Double?.none)
                        ForEach(request.choices, id: \.self) { usd in
                            Text(usd == request.standard
                                 ? String(localized: "\(UsageWords.amount(usd)) (Standard)")
                                 : UsageWords.amount(usd))
                                .tag(Optional(usd))
                        }
                    }
                    #if os(macOS)
                    .pickerStyle(.menu)
                    #endif
                } footer: {
                    Text("When one request gets close to this, Kip pauses and asks before it uses more. It covers models that charge for what you use, not a plan you\u{2019}re signed in to.")
                }
            }
        }
    }

    @ViewBuilder
    private func today(_ usage: UsageSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let limit = usage.limit {
                Gauge(value: usage.fraction) {
                    Text("Today")
                } currentValueLabel: {
                    Text("\(UsageWords.tokens(usage.used)) of \(UsageWords.tokens(limit)) tokens")
                }
                .gaugeStyle(.linearCapacity)
                .tint(usage.isAtLimit ? Color("Sunset") : .accentColor)
                .accessibilityValue(Text("\(UsageWords.tokens(usage.used)) of \(UsageWords.tokens(limit)) tokens used today"))
            } else {
                LabeledContent("Today", value: "\(UsageWords.tokens(usage.used)) tokens")
            }
            HStack {
                if let cost = usage.costUSD {
                    if usage.costComplete {
                        Text("About \(UsageWords.dollars(cost)) so far")
                    } else {
                        Text("At least \(UsageWords.dollars(cost)) so far")
                    }
                }
                Spacer()
                if let resets = usage.resetsAt {
                    Text("Starts again \(UsageWords.reset(resets))")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func limitPicker(_ usage: UsageSummary) -> some View {
        Picker("Daily Limit", selection: limitBinding(usage)) {
            if usage.dailyLimit == nil {
                Text("No Limit").tag(Int?.none)
            }
            ForEach(usage.choices, id: \.self) { tokens in
                LimitRow(tokens: tokens, usage: usage).tag(Optional(tokens))
            }
        }
        #if os(macOS)
        .pickerStyle(.menu)
        #endif
    }

    @ViewBuilder
    private func raiseButton(_ usage: UsageSummary) -> some View {
        if usage.raisedToday > 0 {
            LabeledContent("Raised for Today", value: "+\(UsageWords.tokens(usage.raisedToday))")
        }
        if usage.limit != nil {
            Button("Raise for Today\u{2026}") { confirmingRaise = true }
                .confirmationDialog(RaiseWords.question(usage), isPresented: $confirmingRaise, titleVisibility: .visible) {
                    Button("Raise for Today") {
                        Task { await store.raiseDailyLimit(by: usage.raiseAmount) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(RaiseWords.detail(usage))
                }
        }
    }

    private func requestBinding(_ request: RequestLimit) -> Binding<Double?> {
        Binding {
            request.usd
        } set: { usd in
            guard usd != request.usd else { return }
            Task { await store.setRequestLimit(usd) }
        }
    }

    private func limitBinding(_ usage: UsageSummary) -> Binding<Int?> {
        Binding {
            usage.dailyLimit
        } set: { tokens in
            guard let tokens, tokens != usage.dailyLimit else { return }
            // Picking the standard amount goes back to the standard limit, so it follows any
            // later change to it.
            let value = tokens == usage.standardLimit ? nil : tokens
            Task { await store.setDailyLimit(value) }
        }
    }
}

/// One limit in the menu: "2M tokens", with about what it costs and which is standard.
private struct LimitRow: View {
    let tokens: Int
    let usage: UsageSummary

    var body: some View {
        if let dollars = usage.dollars(for: tokens) {
            Text("\(label) \u{00B7} about \(UsageWords.dollars(dollars))")
        } else {
            Text(label)
        }
    }

    private var label: String {
        let amount = String(localized: "\(UsageWords.tokens(tokens)) tokens")
        return tokens == usage.standardLimit ? String(localized: "\(amount) (Standard)") : amount
    }
}

/// The words Raise for Today asks with, in Settings and on the card in a conversation.
enum RaiseWords {
    static func question(_ usage: UsageSummary) -> String {
        String(localized: "Add \(UsageWords.tokens(usage.raiseAmount)) more tokens for today?")
    }

    static func detail(_ usage: UsageSummary) -> String {
        var parts: [String] = []
        if let dollars = usage.dollars(for: usage.raiseAmount) {
            parts.append(String(localized: "That\u{2019}s about \(UsageWords.dollars(dollars)) more if Kip uses it all."))
        }
        if let resets = usage.resetsAt {
            parts.append(String(localized: "Your daily limit is back to normal \(UsageWords.reset(resets))."))
        }
        return parts.joined(separator: " ")
    }
}

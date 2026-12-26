import KipKit
import SwiftUI

/// Something the agent wants your OK for, a website it wants to open, software it wants to
/// install, or a question it asked you.
struct ApprovalCard: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    #if os(iOS)
    @Environment(Notifications.self) private var notifications
    #endif
    let approval: Approval
    /// In the Approvals list, a link back to the conversation it came from.
    var showsConversation = false

    @State private var answer = ""
    @State private var working = false
    @State private var showingDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if let deed = approval.deed {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "hand.raised")
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                        Text(verbatim: approval.command?.question ?? deed.question)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.headline)
                } else {
                    Label {
                        Text(kindTitle)
                    } icon: {
                        Image(systemName: kindSymbol)
                            .foregroundStyle(Color("Sunset"))
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                }
                Spacer()
                if let expires = approval.expires, TimeLeft.isShort(until: expires) {
                    TimeLeft(until: expires)
                } else if let created = approval.created {
                    Text(created, format: .relative(presentation: .named))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let ask = approval.command {
                CommandAskView(ask: ask)
            } else if let thing = approval.thing {
                AskedThingView(thing: thing)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: approval.deed == nil ? approval.title : approval.deed?.name ?? approval.title)
                        .font(approval.deed == nil ? .headline : .body)
                        .fixedSize(horizontal: false, vertical: true)
                    if approval.deed == nil, let target = approval.target, !target.isEmpty {
                        Text(verbatim: target)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            // A yes opens every website named here, so all of them show.
                            .lineLimit(approval.pageSites.isEmpty ? 2 : nil)
                            .truncationMode(.middle)
                            .fixedSize(horizontal: false, vertical: !approval.pageSites.isEmpty)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if !approval.pageSites.isEmpty {
                Text("The page doesn\u{2019}t work without them. They can be pictures, styles or scripts.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if approval.kind == .site {
                Text("Some sites only show their pages to people who are signed in, so Kip may still see little there.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if approval.kind == .install, let install = approval.install {
                if let suggestion = install.suggestion, store.isMacOwner {
                    Text(verbatim: suggestion)
                        .font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("It goes in Kip\u{2019}s own workspace, not on your Mac. \(install.alwaysNote)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if approval.thing != nil || approval.command != nil {
                // All of it is drawn above.
            } else if let pull = approval.pullRequest {
                PullRequestPreview(proposal: pull)
            } else if AppleConnectionAsk.isAppleTool(approval.tool), let detail = approval.detail, !detail.isEmpty {
                // A change to Contacts, Notes or Reminders, or a text: exactly what it will do, shown in
                // full, since that's what you're saying yes to.
                Text(verbatim: detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    #if os(macOS)
                    .textSelection(.enabled)
                    #endif
            } else if let detail = approval.detail, !detail.isEmpty {
                // The exact request, for anyone who wants to check it, folded away by default.
                Button {
                    withAnimation(.snappy) { showingDetails.toggle() }
                } label: {
                    Label(showingDetails ? "Hide Details" : "Details", systemImage: "chevron.right")
                        .labelStyle(DisclosureLabelStyle(expanded: showingDetails))
                }
                .buttonStyle(.borderless)
                .font(.footnote)
                if showingDetails {
                    Text(detail)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(8)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        #if os(macOS)
                        .textSelection(.enabled)
                        #endif
                }
            }

            if approval.kind == .question {
                // Its choices, one button each, like Allow and Don't Allow (kip#154). Typing an
                // answer below still works, for example to give a hint.
                if !approval.options.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { optionButtons }
                        VStack(spacing: 8) { optionButtons }
                    }
                    .controlSize(.large)
                    .disabled(working)
                }
                HStack(spacing: 8) {
                    TextField(approval.options.isEmpty ? "Answer" : "Or type an answer", text: $answer, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)
                        .onSubmit(sendAnswer)
                    Button("Send", action: sendAnswer)
                        .buttonStyle(.borderedProminent)
                        .disabled(answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working)
                }
                Button("Decline to answer", role: .destructive) { decide(approve: false) }
                    .buttonStyle(.borderless)
                    .font(.callout)
                    .disabled(working)
            } else if CommandAsk.isTool(approval.tool) {
                commandButtons
                    .controlSize(.large)
                    .disabled(working)
            } else if approval.kind == .install, approval.install?.every == true, store.isMacOwner {
                VStack(spacing: 8) { everyChatButtons }
                    .controlSize(.large)
                    .disabled(working)
            } else if approval.kind == .site || approval.kind == .install {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { siteButtons }
                    VStack(spacing: 8) { siteButtons }
                }
                .controlSize(.large)
                .disabled(working)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { allowButtons }
                    VStack(spacing: 8) { allowButtons }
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
            #if os(iOS)
            // The first time Kip needs you is when a notification makes sense (kip#134).
            if CloudNotices.isOn, let offer = notifications.cardOffer {
                Divider()
                NotificationOffer(offer: offer, forRequests: true)
            }
            #endif
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6))
        }
    }

    @ViewBuilder private var allowButtons: some View {
        Button(role: .destructive) { decide(approve: false) } label: {
            Text("Don't Allow").frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        Button { decide(approve: true) } label: {
            Text("Allow").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
    }

    /// A command on your Mac: Allow only where your OK can reach that Mac, and only for a request
    /// Kip could read in full. An ordinary command also offers all of this chat's ordinary ones;
    /// a risky one is allowed by itself, every time (kip#238).
    @ViewBuilder private var commandButtons: some View {
        if let ask = approval.command {
            let way = ask.way(thisDevice: AgentClient.installID(), links: CommandKeys.shared.macs)
            if way == .notFromHere {
                AllowOnThatMac(ask: ask)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                dontAllowButton
            } else if ask.wholeChat {
                VStack(spacing: 8) {
                    allowCommandButton(ask, way)
                    Button { allow(ask, way, wholeChat: true) } label: {
                        Text("Allow All in This Chat").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityHint("Risky commands still ask.")
                    .accessibilityIdentifier("allowCommandsInChat")
                    dontAllowButton
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        dontAllowButton
                        allowCommandButton(ask, way)
                    }
                    VStack(spacing: 8) {
                        dontAllowButton
                        allowCommandButton(ask, way)
                    }
                }
            }
        } else {
            Text("Kip on this device can\u{2019}t show all of this request. Update Kip, then ask again.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            dontAllowButton
        }
    }

    private var dontAllowButton: some View {
        Button(role: .destructive) { decide(approve: false) } label: {
            Text("Don't Allow").frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
    }

    private func allowCommandButton(_ ask: CommandAsk, _ way: CommandAsk.Way) -> some View {
        Button { allow(ask, way, wholeChat: false) } label: {
            Text("Allow").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("allowCommand")
    }

    private func allow(_ ask: CommandAsk, _ way: CommandAsk.Way, wholeChat: Bool) {
        working = true
        Task {
            await store.allow(ask, of: approval, way: way, wholeChat: wholeChat)
            working = false
        }
    }

    /// Software that can be kept for every chat (exeat#85). Once the same thing has come up a few
    /// times, that answer is the one to go on with.
    @ViewBuilder private var everyChatButtons: some View {
        let suggested = approval.install?.suggestion != nil
        if suggested {
            installEveryChatButton.buttonStyle(.borderedProminent)
            allowOnceButton.buttonStyle(.bordered)
        } else {
            allowOnceButton.buttonStyle(.borderedProminent)
            installEveryChatButton.buttonStyle(.bordered)
        }
        Button { decide(approve: true, always: true) } label: {
            Text("Always Allow").frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        dontAllowButton
    }

    private var allowOnceButton: some View {
        Button { decide(approve: true) } label: {
            Text("Allow Once").frame(maxWidth: .infinity)
        }
    }

    private var installEveryChatButton: some View {
        Button {
            working = true
            Task {
                await store.installForEveryChat(approval)
                working = false
            }
        } label: {
            Text("Install for Every Chat").frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("installForEveryChat")
    }

    /// Allow Once, Always Allow and Don't Allow, side by side when they fit and stacked when
    /// they don't. For a website, Allow Once lasts until the agent finishes what it's doing now;
    /// for software, it covers this one install. Always Allow lasts until you remove the site,
    /// or the kind of software, in Settings.
    @ViewBuilder private var siteButtons: some View {
        Button { decide(approve: true) } label: {
            Text("Allow Once").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        // The allowed sites and software are the Mac owner's to keep; a family member answers
        // each time.
        if store.isMacOwner {
            Button { decide(approve: true, always: true) } label: {
                Text("Always Allow").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        Button(role: .destructive) { decide(approve: false) } label: {
            Text("Don't Allow").frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
    }

    private var kindTitle: LocalizedStringKey {
        switch approval.kind {
        case .tool: return "Kip would like your OK"
        case .question: return "Kip has a question"
        case .sandbox: return "Kip would like access"
        case .site where !approval.pageSites.isEmpty: return "Kip needs more to show a page"
        case .site: return "Kip would like to open a website"
        case .install: return "Kip would like to install software"
        }
    }

    private var kindSymbol: String {
        switch approval.kind {
        case .tool: return "hand.raised"
        case .question: return "questionmark.bubble"
        case .sandbox: return "lock.open"
        case .site: return "globe"
        case .install: return "shippingbox"
        }
    }

    private func decide(approve: Bool, always: Bool = false) {
        working = true
        Task {
            if approve && always {
                await store.alwaysAllow(approval)
            } else if approve {
                await store.approve(approval)
            } else {
                await store.deny(approval)
            }
            working = false
        }
    }

    @ViewBuilder private var optionButtons: some View {
        ForEach(Array(approval.options.enumerated()), id: \.offset) { index, option in
            let button = Button { send(option) } label: {
                Text(option).frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("approvalOption\(index)")
            // The first choice is the one to go on with; the others are plain.
            if index == 0 {
                button.buttonStyle(.borderedProminent)
            } else {
                button.buttonStyle(.bordered)
            }
        }
    }

    private func send(_ text: String) {
        working = true
        Task {
            await store.answer(approval, with: text)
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

/// What you're saying yes to, drawn as what it is: a reminder with its circle, an email with all
/// of its words.
private struct AskedThingView: View {
    let thing: AskedThing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: thing.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: thing.title)
                    .font(.body.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(thing.facts.enumerated()), id: \.offset) { _, fact in
                    Text(verbatim: fact)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let text = thing.text {
                    CappedScroll(maxHeight: 220) {
                        Text(verbatim: text)
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            #if os(macOS)
                            .textSelection(.enabled)
                            #endif
                    }
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.separator.opacity(0.6))
        }
        .accessibilityElement(children: .combine)
    }
}

/// How long you have to answer, counting down: "9:41 left". The agent waits this long, and
/// nothing it asked about happens in the meantime.
struct TimeLeft: View {
    let until: Date

    /// Most cards wait for hours, and a clock on those would only hurry you. It shows for one that
    /// runs out soon.
    static func isShort(until: Date) -> Bool {
        let left = until.timeIntervalSinceNow
        return left > 0 && left <= 30 * 60
    }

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
                    if let spend = approval.spend {
                        SpendCard(approval: approval, spend: spend, showsConversation: true)
                    } else {
                        ApprovalCard(approval: approval, showsConversation: true)
                    }
                }
            }
            .padding()
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .overlay {
            if store.pendingApprovals.isEmpty {
                ContentUnavailableView("No Approvals", systemImage: "checkmark.shield",
                                       description: Text("When Kip needs your OK, it shows up here."))
            }
        }
        .navigationTitle("Approvals")
        .refreshable { await store.refresh() }
    }
}

/// A disclosure triangle that turns as it opens, then the title.
private struct DisclosureLabelStyle: LabelStyle {
    let expanded: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
                .font(.caption2.weight(.semibold))
                .rotationEffect(.degrees(expanded ? 90 : 0))
            configuration.title
        }
    }
}

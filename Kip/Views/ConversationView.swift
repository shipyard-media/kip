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
    /// The reply you point at, and the one whose steps are open.
    @State private var focus = ReplyFocus()

    /// What you're writing, kept per conversation.
    private var drafts: ComposerDrafts { .shared }
    /// Unique to this conversation view, so two windows showing the same conversation each find their own field.
    @State private var composerInstance = UUID().uuidString
    private var draftKey: String { ComposerDrafts.key(for: conv) }
    private var draft: String { drafts.text(for: draftKey) }
    private var draftBinding: Binding<String> {
        Binding(get: { drafts.text(for: draftKey) }, set: { drafts.setText($0, for: draftKey) })
    }
    @State private var attachments: [OutgoingAttachment] = []
    @State private var dropping = false
    @FocusState private var composing: Bool
    /// Whether you're reading the latest messages. Only then does the conversation follow new
    /// messages, the keyboard and a growing field; scroll up and it stays where you are.
    @State private var atBottom = true
    /// The card an older one led to: scrolled to and outlined for a moment.
    @State private var found: String?
    /// The newest rows are laid out for real, so the chat opens where its messages are.
    @State private var newest = NewestRows()
    /// Which documents have a newer version.
    @State private var documents = DocumentIndex()
    /// The history that has found its place. Until it's the latest one, the chat is opening.
    @State private var settledLoad: Int?
    private var historyLoad: Int { conv.flatMap { store.historyLoads[$0] } ?? 0 }
    private var isOpening: Bool { settledLoad != historyLoad }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Counts replies Kip finished while you watched, for the tap on iPhone.
    @State private var finishedReplies = 0
    #if os(macOS)
    @State private var bubbleReauthRequirement: SubscriptionSignInRequirement?
    #endif

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    // A short conversation starts at the top, like a page. The content fills the
                    // pane, so the scroll view's top edge (and on the Mac, the line drawn there) stays
                    // under the toolbar instead of crossing the pane where the messages start.
                    VStack(spacing: 0) {
                        let rows = self.rows
                        let live = conv.flatMap(store.liveLine(in:))
                        let newestFoot = rows.last(where: \.isFoot)?.id
                        // Scrolled up while the history comes in again: nothing moves.
                        let older = newest.older(of: rows.count, isOpening: isOpening && atBottom)
                        VStack(spacing: 0) {
                            if older > 0 {
                                LazyVStack(spacing: 0) {
                                    ForEach(rows.prefix(older)) { placedRow($0, newestFoot: newestFoot, isLive: live != nil) }
                                }
                            }
                            VStack(spacing: 0) {
                                ForEach(rows.dropFirst(older)) { placedRow($0, newestFoot: newestFoot, isLive: live != nil) }
                                if let conv {
                                    footer(for: conv)
                                    // While Kip waits for you, the card that asks says it.
                                    if let live, live.state == .working {
                                        LiveFoot(line: live, conv: conv)
                                            .padding(.vertical, 4)
                                    }
                                }
                                Color.clear
                                    .frame(height: 1)
                                    .id(Self.bottom)
                            }
                            .frame(maxWidth: .infinity)
                            // Each row as tall as it is, whatever height the pane offers.
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .chatColumn()
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: geometry.size.height)
                }
                .defaultScrollAnchor(.bottom)
                #if os(iOS)
                .scrollDismissesKeyboard(.interactively)
                #endif
                .modifier(TrackBottom(atBottom: $atBottom, jumped: found != nil, isOpening: isOpening, onTouch: settle) {
                    proxy.scrollTo(Self.bottom, anchor: .bottom)
                })
                // While the chat slides in, the bar under it gets its height and the cards get
                // theirs. It goes to its end again until that's done, unless you scroll yourself.
                .task(id: historyLoad) {
                    guard conv != nil else { return }
                    for pause in [50, 150, 300, 300] {
                        try? await Task.sleep(for: .milliseconds(pause))
                        guard !Task.isCancelled else { return }
                        guard isOpening, atBottom, found == nil else { break }
                        proxy.scrollTo(Self.bottom, anchor: .bottom)
                    }
                    settle()
                }
                .environment(\.shortPane, geometry.size.height < 460)
                .task(id: found) {
                    guard let found else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) {
                        proxy.scrollTo(found, anchor: .center)
                    }
                    try? await Task.sleep(for: .seconds(1.5))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.4)) { self.found = nil }
                }
                .onChange(of: scrollKey) {
                    guard atBottom else { return }
                    withAnimation(isOpening ? nil : .easeOut(duration: 0.2)) {
                        proxy.scrollTo(Self.bottom, anchor: .bottom)
                    }
                }
                // The keyboard coming up, or the field growing a line, makes the pane shorter.
                // Without this the newest messages would end up behind them. Only when it gets
                // shorter: while the keyboard goes away (above all when you swipe it down) the
                // pane grows every frame, and scrolling then fights your finger and can leave the
                // keyboard stuck part of the way down. A taller pane keeps the bottom in view anyway.
                // Another width, as when a page opens beside it, wraps every message anew.
                .onChange(of: geometry.size) { old, new in
                    guard atBottom, new.height < old.height || new.width != old.width else { return }
                    proxy.scrollTo(Self.bottom, anchor: .bottom)
                }
            }
        }
        .solidTitleBar()
        .overlay {
            if conv == nil, draft.isEmpty, attachments.isEmpty {
                WelcomeView { suggestion in
                    drafts.setText(suggestion, for: draftKey)
                    composing = true
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Composer(text: draftBinding, fieldKey: composerInstance, draftKey: draftKey, attachments: $attachments, canAttach: store.canAttach,
                     isWorking: conv.map(store.isWorking(in:)) ?? false,
                     isCancelling: conv.map(store.isCancelling(in:)) ?? false,
                     focus: $composing) {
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
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            #if os(iOS)
            // The title, with the model under it only when that's worth saying (kip#195).
            ToolbarItem(placement: .principal) {
                ConversationTitle(title: title, conv: conv)
            }
            #else
            if conv != nil || store.canChooseModels {
                ToolbarItem(placement: .automatic) {
                    ConversationMenu(conv: conv)
                }
            }
            #endif
            if conv != nil {
                ToolbarItem(placement: .primaryAction) {
                    InspectorToggle()
                }
            }
        }
        // Media, files and links, beside the conversation on the Mac and iPad and as a sheet on
        // iPhone. Closed until you open it; it stays open from one conversation to the next.
        .inspector(isPresented: inspectorShown) {
            if let conv {
                InspectorView(conv: conv)
                    .inspectorColumnWidth(min: 260, ideal: 300, max: 380)
            }
        }
        .task(id: conv) {
            if let conv { await store.open(conv) }
        }
        // Read when it opens, when switching conversations, and once a local conversation
        // promotes to a server conversation ID (view identity is preserved across promotion).
        .task(id: "\(navigator.showingInspector)|\(conv ?? "")") {
            if navigator.showingInspector, let conv { await store.loadAssets(conv) }
        }
        .environment(opener)
        #if os(iOS)
        .fullScreenCover(item: $opener.presented) { preview in
            NavigationStack {
                PreviewViewer(preview: preview, conv: conv)
            }
            .environment(store)
        }
        .fullScreenCover(item: $opener.document) { place in
            DocumentViewer(place: place)
                .environment(store)
        }
        #else
        .sheet(item: $opener.document) { place in
            DocumentViewer(place: place) { opener.document = nil }
                .environment(store)
                .frame(minWidth: 520, idealWidth: 680, minHeight: 480, idealHeight: 720)
        }
        .sheet(item: $opener.sharing) { preview in
            ShareLinkSheet(preview: preview)
                .environment(store)
        }
        .sheet(isPresented: Binding(
            get: { bubbleReauthRequirement != nil },
            set: { if !$0 { bubbleReauthRequirement = nil } }
        )) {
            if let req = bubbleReauthRequirement, let conv {
                SignInSheet(
                    agentID: req.agent,
                    agentName: req.agentDisplayName,
                    preferredMethod: req.preferredMethodID,
                    refused: true,
                    onSignedIn: {
                        Task { await store.retryAfterReauth(in: conv) }
                    }
                )
                .environment(store)
            }
        }
        #endif
        .onAppear {
            if conv == nil {
                if let seed = navigator.seed {
                    drafts.setText(seed, for: draftKey)
                    navigator.seed = nil
                }
                composing = true
            }
        }
        #if os(iOS)
        .sheet(item: $focus.steps) { reply in
            ReplySteps(conv: reply.conv, run: reply.run)
        }
        #endif
        .environment(focus)
        // A light tap when Kip finishes a reply, as Messages taps when one arrives.
        #if os(iOS)
        .sensoryFeedback(.impact(weight: .light), trigger: finishedReplies)
        #endif
        .onChange(of: conv.map(store.isWorking(in:)) ?? false) { was, now in
            if was, !now {
                finishedReplies += 1
                if endedWell { AccessibilityNotification.Announcement(String(localized: "Kip is done")).post() }
            }
        }
        #if os(macOS)
        .onChange(of: conv) { _, _ in
            bubbleReauthRequirement = nil
        }
        #endif
    }

    private var title: String {
        conv.map(store.title(of:)) ?? String(localized: "New Message")
    }

    /// Only a conversation has an inspector; a new message has nothing in it yet.
    private var inspectorShown: Binding<Bool> {
        Binding(
            get: { conv != nil && navigator.showingInspector },
            set: { navigator.showingInspector = $0 }
        )
    }

    // MARK: Rows

    private static let bottom = "bottom"

    private enum Row: Identifiable {
        case time(Date)
        /// `folds` when it comes with a page, which says most of it better. `newerDocument` is the
        /// message with the newest version of the document in this one.
        case message(ChatMessage, bottomPadding: CGFloat, folds: Bool, newerDocument: String?)
        /// Something the agent made, just after what it said about it.
        case preview(PageCards.Card)
        /// A cart Kip filled for you to check out, just after what it said about it.
        case cart(AgentCart)
        /// The end of what Kip did for a request: the buttons for its last words, if it had any,
        /// with how long it worked, its steps and what you allowed along the way behind them.
        case foot(run: String, message: ChatMessage?, bottomPadding: CGFloat)

        var id: String {
            switch self {
            case .time(let date): return "time-\(date.timeIntervalSince1970)"
            case .message(let m, _, _, _): return m.id
            case .preview(let card): return "preview-\(card.preview.id)"
            case .cart(let c): return "cart-\(c.id)"
            case .foot(let run, _, _): return "foot-\(run)"
            }
        }

        var isFoot: Bool {
            if case .foot = self { return true }
            return false
        }

        /// The request it's part of Kip's answer to.
        var replyRun: String? {
            switch self {
            case .time: return nil
            case .message(let message, _, _, _): return message.role == .assistant ? message.run : nil
            case .preview(let card): return card.preview.run
            case .cart(let cart): return cart.run
            case .foot(let run, _, _): return run
            }
        }
    }

    /// Messages with a time between any two that are more than 15 minutes apart, as Messages does.
    /// A question still waiting for you shows as its card below, not here. What the agent showed
    /// in a run comes just after its last reply in that run.
    private var rows: [Row] {
        guard let conv, let all = store.messages[conv] else { return [] }
        var messages = ReplyTurn.shown(all, live: store.activeRuns[conv])
        let waiting = Set(store.approvals(in: conv).map(\.id))
        messages.removeAll { $0.kind == .question && waiting.contains($0.about ?? "") }
        var lastText: [String: Int] = [:]
        for (i, message) in messages.enumerated() where message.role == .assistant && message.kind != .stopped {
            guard let run = message.run else { continue }
            if ReplySegments.isReplyText(message), !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lastText[run] = i }
        }
        let previewAnchors = ReplySegments.previewAnchors(messages)
        let newerDocuments = documents.newer(in: messages)
        let live = store.activeRuns[conv]
        // Kip's side of a finished request ends with its buttons, under the last thing it said,
        // made or asked. While Kip works, the line at the end of the chat has their place.
        var ends: [String: Int] = [:]
        for (i, message) in messages.enumerated() where message.role == .assistant || !message.isBubble {
            if let run = message.run, run != live { ends[run] = i }
        }
        // The requests with steps to open.
        var worked: Set<String> = []
        for run in ends.keys {
            let records = messages.compactMap { m -> DatedRecord? in
                guard m.run == run, case .record(let record) = m.kind else { return nil }
                return DatedRecord(record, date: m.date, step: m.about)
            }
            if !WorkOutline.rows(store.work(in: conv, run: run), records: records).isEmpty { worked.insert(run) }
        }
        var rows: [Row] = []
        var lastDate: Date?
        for (i, kept) in messages.enumerated() {
            var message = kept
            if let run = message.run, case .record(var record) = message.kind, record.deed != nil {
                // "Added" only once it's really done, not when you allowed it.
                let step = store.work(in: conv, run: run).first { $0.id == message.about }
                record.worked = step.flatMap { $0.finished ? $0.ok : nil }
                message.kind = .record(record)
            }
            if let date = message.date, lastDate.map({ date.timeIntervalSince($0) > 15 * 60 }) ?? true {
                rows.append(.time(date))
            }
            if let date = message.date { lastDate = date }

            let next = i + 1 < messages.count ? messages[i + 1] : nil
            let grouped = message.isBubble && next?.isBubble == true && next?.role == message.role
            let bottomPadding = ReplySegments.bottomPadding(after: message, next: next, groupedWithNext: grouped)
            var foot: Row?
            if let run = message.run, ends[run] == i {
                let words = lastText[run].map { messages[$0] }.flatMap { $0.status == .streaming ? nil : $0 }
                if words != nil || worked.contains(run) {
                    foot = .foot(run: run, message: words, bottomPadding: bottomPadding)
                }
            }
            if !isInFoot(message, live: live, worked: worked) {
                let cards = message.run.map { PageCards.cards(for: $0, in: store.previews[conv] ?? []) } ?? []
                // What Kip made comes right after its last reply, below the words about it.
                let made = previewAnchors[i] == nil ? [] : cards
                // Folded from the start, so nothing you were reading goes away when Kip finishes.
                let folds = message.run.map { lastText[$0] == i } == true && PageCards.foldsReply(cards)
                // What comes under the reply brings its own space, and as much while Kip works as
                // once it's done.
                let endsLive = next == nil && live != nil && message.run == live && message.role == .assistant
                rows.append(.message(message, bottomPadding: !made.isEmpty ? ReplyLook.gap : foot != nil || endsLive ? 0 : bottomPadding, folds: folds, newerDocument: newerDocuments[message.id]))
                rows.append(contentsOf: made.map(Row.preview))
            }
            // A cart Kip filled comes after its last reply too, before the line at the end.
            if let run = previewAnchors[i] {
                rows.append(contentsOf: store.carts(in: conv, run: run).map(Row.cart))
            }
            if let foot { rows.append(foot) }
        }
        // Shown while the agent is still working, before it says anything about it.
        for preview in store.previewsWithoutReply(in: conv) {
            rows.append(.preview(PageCards.Card(preview: preview)))
        }
        for cart in store.cartsWithoutReply(in: conv) {
            rows.append(.cart(cart))
        }
        return rows
    }

    /// Whether the request's steps say it already, or will once Kip is done. That a reply was
    /// stopped is said above its buttons.
    private func isInFoot(_ message: ChatMessage, live: String?, worked: Set<String>) -> Bool {
        guard let run = message.run, message.kind != .stopped, !message.isBubble else { return false }
        // What you decided along the way. Until Kip is done, what a card became stays where the
        // card was.
        if run == live, case .record(let record) = message.kind { return record.deed == nil }
        return worked.contains(run)
    }

    /// For VoiceOver: nothing under the reply says that it stopped before its end.
    private var endedWell: Bool {
        guard let conv else { return false }
        return store.runErrors[conv] == nil && store.limitHits[conv] == nil && store.earlyStop(in: conv) == nil
            && store.reauthNeeded[conv] == nil && store.messages[conv]?.last?.kind != .stopped
    }

    /// Whether this is the last time its reminder went off.
    private func isNewestRing(_ message: ChatMessage) -> Bool {
        guard let conv else { return false }
        return store.messages[conv]?.last { $0.isReminder && $0.about == message.about }?.id == message.id
    }

    /// The newest reminder card here: the one that asks for notifications, the first time.
    private var newestScheduleCard: String? {
        guard let conv else { return nil }
        return store.messages[conv]?.last(where: \.isScheduleCard)?.id
    }

    /// A row across the whole column. Only the newest reply shows its buttons, and not while Kip
    /// works on the next one.
    private func placedRow(_ row: Row, newestFoot: String?, isLive: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            rowView(row, isNewest: row.id == newestFoot && !isLive)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        #if os(macOS)
        .onHover { inside in
            guard let run = row.replyRun else { return }
            if inside { focus.pointed = (row.id, run) } else if focus.pointed?.row == row.id { focus.pointed = nil }
        }
        #endif
    }

    /// The chat has opened, or you've taken over: from now on what's on screen stays put.
    private func settle() {
        guard isOpening else { return }
        if atBottom { newest.settle(total: rows.count) }
        settledLoad = historyLoad
    }

    @ViewBuilder
    private func rowView(_ row: Row, isNewest: Bool) -> some View {
        switch row {
        case .time(let date):
            TimeHeader(date: date)
                .padding(.top, 14)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity)
        case .message(let message, let bottomPadding, let folds, let newerDocument):
            if case .schedule(let item) = message.kind {
                ScheduleCard(item: item, asks: message.id == newestScheduleCard)
                    .padding(.bottom, 12)
            } else if message.isReminder {
                ReminderLine(message: message, isNewest: isNewestRing(message))
                    .padding(.bottom, 16)
            } else if message.kind == .stopped {
                StoppedLine()
                    .padding(.bottom, 10)
            } else if case .record(let record) = message.kind {
                RecordLine(record: record)
                    .padding(.bottom, 10)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    let reauthReq = conv.flatMap { store.reauthNeeded[$0] }
                    let needsReauth = reauthReq?.messageID == message.id
                    MessageBubble(
                        message: message,
                        conv: conv,
                        folds: folds,
                        showNewerDocument: newerDocument.map { id in { found = id } },
                        reauthRequired: needsReauth,
                        onRetry: {
                            guard let conv else { return }
                            Task { await store.retry(message, in: conv) }
                        },
                        onReauth: {
                            #if os(macOS)
                            // Someone in the family signs in from the card below.
                            if store.isMacOwner { bubbleReauthRequirement = reauthReq }
                            #else
                            guard let conv else { return }
                            Task { await store.retryAfterReauth(in: conv) }
                            #endif
                        },
                        isSlowSending: store.isSlowSending(message.id),
                        isInterrupting: conv.map { store.isInterruptInProgress(for: message, in: $0) } ?? false,
                        onSendNow: (message.status == .queued && conv != nil && message.run != nil) ? {
                            guard let conv else { return }
                            Task { await store.sendQueuedNow(message, in: conv) }
                        } : nil,
                        onCancelQueued: (message.status == .queued && conv != nil && message.run != nil) ? {
                            guard let conv, let run = message.run else { return }
                            Task { await store.cancelQueued(run: run, in: conv) }
                        } : nil
                    )
                }
                .padding(.bottom, bottomPadding)
                if showsMap(under: message) {
                    // An address behind More gets no map.
                    AddressMap(text: folds ? ReplyFold.shown(of: message.text) ?? message.text : message.text)
                }
                if message.role == .assistant, message.status == .sent {
                    ForEach(Array(PullRequestRef.find(in: message.text).prefix(3))) { ref in
                        PullRequestCard(ref: ref)
                            .padding(.bottom, 10)
                    }
                    if let conv {
                        // Only pages this run wrote get a card; reading `store.work` here
                        // re-evaluates when steps arrive late (history load, tool events).
                        let paths = HTMLFallback.paths(
                            for: message,
                            existingPreviews: store.previews(in: conv, run: message.run),
                            messages: store.messages[conv] ?? [],
                            work: store.work[conv] ?? []
                        )
                        ForEach(paths, id: \.self) { path in
                            FallbackHTMLCard(path: path, conv: conv, run: message.run)
                        }
                    }
                    if ReplySegments.isReplyText(message) {
                        MusicCards(message: message, text: folds ? ReplyFold.shown(of: message.text) ?? message.text : message.text, conv: conv)
                    }
                }
            }
        case .preview(let card):
            if let newest = card.newest {
                OlderPageLine(preview: card.preview) { found = "preview-\(newest.id)" }
                    .padding(.bottom, 8)
            } else {
                PreviewCard(preview: card.preview, isUpdate: card.isUpdate, highlighted: found == row.id)
                    .padding(.bottom, 8)
            }
        case .foot(let run, let message, let bottomPadding):
            if let conv {
                ReplyFoot(conv: conv, run: run, message: message, isNewest: isNewest)
                    // The newest one ends where the line with the boat did.
                    .padding(.bottom, isNewest ? 4 : bottomPadding)
            }
        case .cart(let cart):
            if let conv {
                CartCard(conv: conv, cart: cart)
                    .padding(.bottom, 8)
            }
        }
    }

    /// Under Kip's own words, once the whole reply is written, so nothing jumps while you read.
    private func showsMap(under message: ChatMessage) -> Bool {
        guard ReplySegments.isReplyText(message), message.status == .sent else { return false }
        guard let conv, let run = message.run, store.isWorking(in: conv) else { return true }
        return store.activeRuns[conv] != run
    }

    @ViewBuilder
    private func footer(for conv: String) -> some View {
        let early = store.earlyStop(in: conv)
        // One card for one stop: an early stop says more than the error does.
        if let limit = store.limitThatStopped(conv) {
            PlanAtItsLimitCard(limit: limit, conv: conv)
                .id(limit.run)
                .padding(.vertical, 6)
        } else if let error = store.runErrors[conv], early == nil {
            if !store.isMacOwner, AgentWords.needsTheMac(error) {
                KipCantAnswerCard(conv: conv)
                    .padding(.vertical, 6)
            } else {
                RunErrorCard(error: error, conv: conv)
                    .padding(.vertical, 6)
            }
        }
        if let hit = store.limitHits[conv] {
            LimitReachedCard(hit: hit, conv: conv)
                .padding(.vertical, 6)
        }
        if let early {
            if let hit = early.limit {
                LimitReachedCard(hit: hit, conv: conv)
                    .padding(.vertical, 6)
            } else {
                EarlyStopCard(why: early.stop.why, run: early.run, conv: conv)
                    .padding(.vertical, 6)
            }
        }
        if let reauth = store.reauthNeeded[conv] {
            if let plan = ModelPlan.plan(reauth.agent), canSignIn {
                PlanSignInNeededCard(plan: plan, conv: conv)
                    .id(conv)
                    .padding(.vertical, 6)
            } else if store.isMacOwner {
                SubscriptionReauthCard(requirement: reauth, conv: conv)
                    .id(conv)
                    .padding(.vertical, 6)
            } else {
                // A Mac from before everyone had plans of their own.
                KipCantAnswerCard(conv: conv)
                    .padding(.vertical, 6)
            }
        }
        ForEach(store.approvals(in: conv)) { approval in
            Group {
                if let spend = approval.spend {
                    SpendCard(approval: approval, spend: spend)
                } else {
                    ApprovalCard(approval: approval)
                }
            }
            .padding(.vertical, 6)
        }
        if let ended = store.planSignInsEnded[conv], let plan = ModelPlan.plan(ended.plan), store.reauthNeeded[conv] == nil {
            PlanSignInEndedCard(plan: plan, conv: conv)
                .id(ended.run)
                .padding(.vertical, 6)
        }
        if store.planOffers[conv] != nil, !store.isMacOwner, store.activeRuns[conv] == nil {
            PlanOfferCard()
                .padding(.vertical, 6)
        }
        ForEach(store.modelOffers(in: conv)) { offer in
            ModelOfferCard(offer: offer)
                .padding(.vertical, 6)
        }
        if CodingToolOfferCard.shows(in: conv, store: store) {
            CodingToolOfferCard(conv: conv)
                .padding(.vertical, 6)
        }
        ForEach(store.settingsOffers(in: conv)) { offer in
            SettingsOfferCard(offer: offer)
                .padding(.vertical, 6)
        }
        ForEach(store.timedOut(in: conv)) { approval in
            TimedOutCard(approval: approval)
                // Its own identity, so SwiftUI doesn't reuse the waiting card it replaces.
                .id("timed-out-\(approval.id)")
                .padding(.vertical, 6)
        }
    }

    /// The owner's own Mac always could; anywhere else the Mac has to know everyone's own plans.
    private var canSignIn: Bool {
        #if os(macOS)
        store.isMacOwner || store.ownPlans?.isEmpty == false
        #else
        store.ownPlans?.isEmpty == false
        #endif
    }

    /// Changes whenever something new should scroll into view.
    private var scrollKey: [Int] {
        guard let conv else { return [0] }
        let messages = store.messages[conv] ?? []
        let steerTransitions = messages.reduce(into: 0) { acc, m in
            if let state = m.steerState {
                switch state {
                case .pending: acc += 1
                case .applied: acc += 2
                case .rejected: acc += 3
                }
            }
            if m.disposition == .interrupted {
                acc += store.isInterruptInProgress(for: m, in: conv) ? 5 : 11
            }
            if m.disposition == .stopped { acc += 7 }
        }
        return [
            messages.count,
            messages.last(where: { $0.status == .streaming })?.text.count ?? messages.last?.text.count ?? 0,
            messages.filter { $0.status == .queued }.count,
            store.previews[conv]?.count ?? 0,
            store.carts[conv]?.count ?? 0,
            store.isThinking(in: conv) ? 1 : 0,
            store.activeRuns[conv] == nil ? 0 : 1,
            store.optimisticWorkingConversations.contains(conv) ? 1 : 0,
            store.isCancelling(in: conv) ? 1 : 0,
            store.slowSendingIDs.count,
            steerTransitions,
            store.work[conv]?.count ?? 0,
            store.approvals(in: conv).count,
            store.modelOffers(in: conv).count,
            CodingToolOfferCard.shows(in: conv, store: store) ? 1 : 0,
            store.settingsOffers(in: conv).count,
            store.timedOut(in: conv).count,
            store.reauthNeeded[conv] != nil ? 1 : 0,
            store.planOffers[conv] != nil ? 1 : 0,
            store.planSignInsEnded[conv] != nil ? 1 : 0,
            store.limitThatStopped(conv) != nil ? 1 : 0,
        ]
    }

    // MARK: Sending

    /// Clears the field and shows the message straight away; the agent hears about it after.
    /// Sending always brings you back to the newest messages, as in Messages.
    private func send() {
        let files = attachments
        // Settle anything the keyboard is still composing (marked text, autocorrect) first, and
        // send what's on screen if the draft hasn't caught up with it.
        if let shown = ComposerField.visibleText(for: composerInstance), shown != draft,
           !shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drafts.setText(shown, for: draftKey)
        }
        guard let text = drafts.take(for: draftKey, hasAttachments: !files.isEmpty) else { return }
        attachments = []
        // Replacing the text view on Send ends editing; keep the keyboard up, as in Messages.
        let wasComposing = composing
        if wasComposing {
            composing = true
            DispatchQueue.main.async { composing = true }
        }
        atBottom = true
        if let current = conv {
            let staged = store.stage(text, attachments: files, in: current)
            Task {
                await store.send(text, attachments: files, in: current, staged: staged)
            }
        } else {
            guard let started = store.startConversation(text, attachments: files) else {
                if draft.isEmpty {
                    drafts.restore(text, for: draftKey)
                    attachments = files
                }
                return
            }
            navigator.selection = .conversation(started.convID)
            Task {
                await store.finishStartingConversation(started.convID, stagedMessageID: started.stagedID)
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
/// you've scrolled away. Going to a card further up does, and so does VoiceOver going to an older
/// message (`ScrollEnd`).
private struct TrackBottom: ViewModifier {
    @Binding var atBottom: Bool
    /// The conversation went to a card you asked for.
    let jumped: Bool
    /// It's still finding its place, so nothing that moves it is you.
    let isOpening: Bool
    /// You put a finger on it, or scrolled.
    let onTouch: () -> Void
    /// It rests past its last message, where there's nothing to see, or it was at the end and
    /// drifted away from it without you: back to the end.
    let onPastEnd: () -> Void

    @State private var userScrolling = false
    @State private var resting = true
    @State private var pastEnd = false
    @State private var distanceFromEnd: CGFloat = 0
    /// The same, with the bar under the conversation as part of the end.
    @State private var aboveEnd: CGFloat = 0
    #if os(iOS)
    /// iOS lays a chat out again for the app switcher, and that isn't you either.
    @Environment(\.scenePhase) private var scenePhase
    private var isInFront: Bool { scenePhase == .active }
    #else
    private let isInFront = true
    #endif

    private struct Edge: Equatable {
        var paneHeight: CGFloat
        var distanceFromEnd: CGFloat
        var pastEnd: Bool
        var place: ScrollEnd.Place
    }

    func body(content: Content) -> some View {
        if #available(iOS 18, macOS 15, *) {
            content
                .onScrollGeometryChange(for: Edge.self, of: { geometry in
                    let distance = geometry.contentSize.height - geometry.visibleRect.maxY
                    // Well past what the bars at the top and bottom can account for.
                    let bars = geometry.contentInsets.top + geometry.contentInsets.bottom
                    return Edge(paneHeight: geometry.containerSize.height, distanceFromEnd: distance, pastEnd: distance < -(bars + 40),
                                place: ScrollEnd.Place(top: geometry.visibleRect.minY,
                                                         contentHeight: geometry.contentSize.height,
                                                         aboveEnd: distance + geometry.contentInsets.bottom,
                                                         bars: bars))
                }) { old, new in
                    distanceFromEnd = new.distanceFromEnd
                    aboveEnd = new.place.aboveEnd
                    pastEnd = new.pastEnd
                    if pastEnd, resting {
                        onPastEnd()
                    } else if atBottom, resting, !userScrolling, !jumped, old.paneHeight == new.paneHeight {
                        switch ScrollEnd.of(old.place, new.place, settled: !isOpening && isInFront) {
                        case .stay:
                            break
                        case .goBack:
                            // The rows changed height under it with nothing of yours moving it:
                            // when the iPhone lays the app out again for the app switcher, or
                            // after turning it. Back to the end, as before.
                            onPastEnd()
                        case .left:
                            atBottom = distanceFromEnd <= ScrollEnd.slack
                        }
                    } else if !atBottom, resting, !userScrolling, !jumped, old.paneHeight == new.paneHeight,
                              new.place.aboveEnd <= ScrollEnd.drift {
                        // And back at the end the same way, it follows new messages again.
                        atBottom = true
                    }
                    // A change of the pane's height is the keyboard or the field, not you.
                    if old.paneHeight == new.paneHeight, userScrolling {
                        atBottom = distanceFromEnd <= ScrollEnd.slack
                    }
                }
                .onScrollPhaseChange { _, phase in
                    resting = phase == .idle
                    switch phase {
                    case .tracking, .interacting, .decelerating:
                        if !userScrolling { onTouch() }
                        userScrolling = true
                    case .idle:
                        if userScrolling || jumped {
                            atBottom = distanceFromEnd <= ScrollEnd.slack
                        } else if atBottom, aboveEnd > ScrollEnd.drift {
                            // The reply grew while the chat was on its way to its end, so it
                            // stopped short, with the last lines under the message field (kip#229).
                            onPastEnd()
                        }
                        userScrolling = false
                        if pastEnd { onPastEnd() }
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
        #if os(iOS)
        // On iPhone and iPad the title in the bar is Kip's own, with its own Rename and Delete
        // menu; a system title menu as well would put a second chevron in the bar.
        content
            .navigationTitle(conv.map(store.title(of:)) ?? String(localized: "New Message"))
        #else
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
        #endif
    }
}

/// What became of something that waited for you, kept where it happened in the conversation:
/// one centered line, the way Messages notes a change to a group.
/// Where a reply you stopped ended (kip#149). The text that had arrived stays above it.
struct StoppedLine: View {
    var body: some View {
        Label("Stopped", systemImage: "stop.circle")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
            .padding(.leading, ReplyLook.inset)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("Reply stopped"))
    }
}

struct RecordLine: View {
    let record: Record
    /// In a work line's list of steps, lined up with them instead of centered.
    var leading = false

    var body: some View {
        Label {
            if let deed = record.deed {
                Text(deed.line(record.outcome, worked: record.worked))
            } else {
                Text(text)
            }
        } icon: {
            Image(systemName: symbol)
                .frame(width: leading ? 18 : nil)
        }
        .font(leading ? .footnote : .caption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(leading ? .leading : .center)
        .frame(maxWidth: .infinity, alignment: leading ? .leading : .center)
        .padding(.horizontal, leading ? 0 : 24)
        .padding(.top, leading ? 0 : 4)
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
        case .allowed where record.deed != nil && record.worked == nil: return "ellipsis.circle"
        case .allowed where record.worked == false: return "exclamationmark.circle"
        case .allowed: return "checkmark.circle"
        case .denied, .declined: return "xmark.circle"
        case .unanswered: return "clock"
        }
    }
}

/// The time between messages, as Messages shows it: "Today 10:46 AM", the day in bold.
struct TimeHeader: View {
    let date: Date

    var body: some View {
        (Text(day).fontWeight(.semibold) + Text(" ") + Text(date, format: .dateTime.hour().minute()))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var day: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return String(localized: "Today") }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
        if let days = calendar.dateComponents([.day], from: date, to: Date()).day, days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

/// When a request couldn't be finished: what happened in plain words, a way to try again,
/// and the agent's own message out of the way under Details. It's Kip telling you, so it's no
/// louder than a reply.
struct RunErrorCard: View {
    @Environment(ChatStore.self) private var store
    let error: String
    let conv: String

    private var retryHelps: Bool { AgentWords.canRetry(error) }
    /// What happened is said right away when sending again wouldn't help (#146), and when the
    /// message was stopped on the Mac (#237). Otherwise it's under Details.
    private var saysWhy: Bool { !retryHelps || AgentWords.neverLeftTheMac(error) }

    @State private var showingDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Kip couldn\u{2019}t finish that")
                Text(saysWhy ? error : String(localized: "You can send it again, or say it a different way."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            if retryHelps {
                HStack(spacing: 12) {
                    if let run = store.lastRequestRun(in: conv) {
                        Button("Try Again", systemImage: "arrow.clockwise") {
                            Task { await store.tryAgain(run: run, in: conv) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    if !saysWhy {
                        Button(showingDetails ? "Hide Details" : "Details") {
                            withAnimation(.snappy) { showingDetails.toggle() }
                        }
                        .buttonStyle(.borderless)
                        .font(.footnote)
                    }
                }
            }
            if showingDetails && !saysWhy {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    #if os(macOS)
                    .textSelection(.enabled)
                    #endif
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Checks a relative HTML path mentioned in an assistant reply and shows a preview card
/// once the Mac confirms it's a real HTML file. Starts empty so unverified links leave no gap.
private struct FallbackHTMLCard: View {
    @Environment(ChatStore.self) private var store
    let path: String
    let conv: String
    let run: String?

    @State private var preview: AgentPreview?

    var body: some View {
        VStack(spacing: 0) {
            if let preview, preview.path == path {
                PreviewCard(preview: preview)
                    .padding(.bottom, 4)
            } else {
                Color.clear
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
        .task(id: "\(path)|\(store.isConnected)|\(store.htmlPathRevision)") {
            if preview?.path != path {
                preview = nil
            }
            guard preview == nil else { return }
            guard var verified = await store.verifyHTMLPath(path, in: conv) else { return }
            verified.run = run
            preview = verified
        }
    }
}

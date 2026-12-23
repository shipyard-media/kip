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
    /// The history that has found its place. Until it's the latest one, the chat is opening.
    @State private var settledLoad: Int?
    private var historyLoad: Int { conv.flatMap { store.historyLoads[$0] } ?? 0 }
    private var isOpening: Bool { settledLoad != historyLoad }
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dynamicTypeSize) private var textSize
    private var narrow: Bool { sizeClass == .compact }
    /// The water is one line of text tall while you type, so it never takes your typing room.
    private var lowWater: Bool { composing || heightClass == .compact || textSize.isAccessibilitySize }
    #else
    private let narrow = false
    private let lowWater = false
    #endif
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
                        let rows = placedRows
                        // Scrolled up while the history comes in again: nothing moves.
                        let older = newest.older(of: rows.count, isOpening: isOpening && atBottom)
                        VStack(spacing: 0) {
                            if older > 0 {
                                LazyVStack(spacing: 0) {
                                    ForEach(rows.prefix(older)) { placedRow($0) }
                                }
                            }
                            VStack(spacing: 0) {
                                ForEach(rows.dropFirst(older)) { placedRow($0) }
                                if let conv {
                                    footer(for: conv)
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
                .modifier(TrackBottom(atBottom: $atBottom, jumped: found != nil, onTouch: settle) {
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
        .overlay {
            if conv == nil, draft.isEmpty, attachments.isEmpty {
                WelcomeView { suggestion in
                    drafts.setText(suggestion, for: draftKey)
                    composing = true
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                WaterlineView(conv: conv, isStrip: lowWater, onShow: atBottom ? nil : showWaiting)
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
            .modifier(SeaBackground())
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
            // The title and, under it, the model: one short line each, between the bar's buttons.
            ToolbarItem(placement: .principal) {
                ConversationTitle(title: title, conv: conv)
            }
            #else
            if store.canChooseModels {
                ToolbarItem(placement: .automatic) {
                    ModelMenu(conv: conv)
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
        #else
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
        // A light tap when Kip finishes a reply, as Messages taps when one arrives.
        #if os(iOS)
        .sensoryFeedback(.impact(weight: .light), trigger: finishedReplies)
        #endif
        .onChange(of: conv.map(store.isWorking(in:)) ?? false) { was, now in
            if was, !now { finishedReplies += 1 }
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
        /// `folds` when it comes with a page, which says most of it better.
        case message(ChatMessage, bottomPadding: CGFloat, folds: Bool)
        /// Something the agent made, just after what it said about it.
        case preview(PageCards.Card)
        /// Under the last thing Kip said for a request: Copy, Try Again and the thumbs.
        /// `latest` when it's the conversation's newest reply.
        case actions(ChatMessage, bottomPadding: CGFloat, latest: Bool)
        /// What Kip did for a request, with what you allowed along the way, above its reply.
        case work(run: String, records: [DatedRecord])

        var id: String {
            switch self {
            case .time(let date): return "time-\(date.timeIntervalSince1970)"
            case .message(let m, _, _): return m.id
            case .preview(let card): return "preview-\(card.preview.id)"
            case .actions(let m, _, _): return "actions-\(m.id)"
            case .work(let run, _): return "work-\(run)"
            }
        }

        /// A finished page, on a card as wide as the column has room for.
        var isPage: Bool {
            if case .preview(let card) = self { return card.preview.kind == .page && card.newest == nil }
            return false
        }

        /// The request it belongs to.
        var run: String? {
            switch self {
            case .time: return nil
            case .message(let m, _, _), .actions(let m, _, _): return m.run
            case .preview(let card): return card.preview.run
            case .work(let run, _): return run
            }
        }

        /// Whose side it's on, for Kip's boat.
        var part: KipFace.Part {
            switch self {
            case .time: return .time
            case .work: return .work
            case .preview, .actions: return .kip
            case .message(let m, _, _):
                if m.kind == .stopped { return .kip }
                if !m.isBubble { return .note }
                return m.role == .user ? .you : .kip
            }
        }
    }

    /// A row, and whether Kip's boat goes beside it.
    private struct PlacedRow: Identifiable {
        let row: Row
        let face: KipFace
        var id: String { row.id }
    }

    private var placedRows: [PlacedRow] {
        let rows = self.rows
        return zip(rows, KipFace.places(for: rows.map(\.part))).map { row, face -> PlacedRow in
            // An iPhone has no width to spare: a page goes under the boat too.
            PlacedRow(row: row, face: narrow && row.isPage && face == .indented ? .none : face)
        }
    }

    /// Messages with a time between any two that are more than 15 minutes apart, as Messages does.
    /// A question still waiting for you shows as its card below, not here. What the agent showed
    /// in a run comes just after its last reply in that run.
    private var rows: [Row] {
        guard let conv, var messages = store.messages[conv] else { return [] }
        let waiting = Set(store.approvals(in: conv).map(\.id))
        messages.removeAll { $0.kind == .question && waiting.contains($0.about ?? "") }
        var lastText: [String: Int] = [:]
        for (i, message) in messages.enumerated() where message.role == .assistant && message.kind != .stopped {
            guard let run = message.run else { continue }
            if ReplySegments.isReplyText(message), !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lastText[run] = i }
        }
        let newest = lastText.values.max()
        let previewAnchors = ReplySegments.previewAnchors(messages)
        let live = store.activeRuns[conv]
        var rows: [Row] = []
        var lastDate: Date?
        var worked = Set<String>()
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
            // Kip's side of a finished request starts with one line on what it did. While Kip is
            // still working, the water above the message field says it instead.
            if let run = message.run, !worked.contains(run), run != live,
               message.role == .assistant || !message.isBubble {
                worked.insert(run)
                let records = messages.compactMap { m -> DatedRecord? in
                    guard m.run == run, case .record(let record) = m.kind else { return nil }
                    return DatedRecord(record, date: m.date, step: m.about)
                }
                if !WorkOutline.rows(store.work(in: conv, run: run), records: records).isEmpty {
                    rows.append(.work(run: run, records: records))
                }
            }
            // The line says it was stopped, when your Mac says how long Kip worked.
            if message.kind == .stopped, let run = message.run, store.runTimes[run]?.wasStopped == true,
               rows.contains(where: { $0.id == "work-\(run)" }) {
                continue
            }
            // What you decided along the way is in that line, once Kip is done. Until then what
            // a card became stays where the card was.
            if !message.isBubble, let run = message.run {
                if run == live, case .record(let record) = message.kind, record.deed == nil { continue }
                if worked.contains(run), rows.contains(where: { $0.id == "work-\(run)" }) {
                    continue
                }
            }
            let next = i + 1 < messages.count ? messages[i + 1] : nil
            let grouped = message.isBubble && next?.isBubble == true && next?.role == message.role
            let bottomPadding = ReplySegments.bottomPadding(after: message, next: next, groupedWithNext: grouped)
            let finished = message.run != live && message.status != .streaming
            let actions = finished && message.run.map { lastText[$0] == i } == true
            let cards = message.run.map { PageCards.cards(for: $0, in: store.previews[conv] ?? []) } ?? []
            // What Kip made comes right after its last reply, below the words about it.
            let made = previewAnchors[i] == nil ? [] : cards
            // Folded from the start, so nothing you were reading goes away when Kip finishes.
            let folds = message.run.map { lastText[$0] == i } == true && PageCards.foldsReply(cards)
            rows.append(.message(message, bottomPadding: actions || !made.isEmpty ? 6 : bottomPadding, folds: folds))
            rows.append(contentsOf: made.map(Row.preview))
            if actions { rows.append(.actions(message, bottomPadding: bottomPadding, latest: newest == i)) }
        }
        // Shown while the agent is still working, before it says anything about it.
        for preview in store.previewsWithoutReply(in: conv) {
            rows.append(.preview(PageCards.Card(preview: preview)))
        }
        return rows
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

    private func placedRow(_ placed: PlacedRow) -> some View {
        KipSide(face: placed.face) {
            rowView(placed.row)
        }
    }

    /// The chat has opened, or you've taken over: from now on what's on screen stays put.
    private func settle() {
        guard isOpening else { return }
        if atBottom { newest.settle(total: placedRows.count) }
        settledLoad = historyLoad
    }

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        switch row {
        case .time(let date):
            TimeHeader(date: date)
                .padding(.top, 14)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity)
        case .message(let message, let bottomPadding, let folds):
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
                        reauthRequired: needsReauth,
                        onRetry: {
                            guard let conv else { return }
                            Task { await store.retry(message, in: conv) }
                        },
                        onReauth: {
                            #if os(macOS)
                            bubbleReauthRequirement = reauthReq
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
                }
            }
        case .work(let run, let records):
            if let conv {
                WorkLine(conv: conv, run: run, records: records)
                    .padding(.top, 2)
                    .padding(.bottom, 10)
            }
        case .preview(let card):
            if let newest = card.newest {
                OlderPageLine(preview: card.preview) { found = "preview-\(newest.id)" }
                    .padding(.bottom, 8)
            } else {
                PreviewCard(preview: card.preview, isUpdate: card.isUpdate, highlighted: found == row.id, conv: conv)
                    .padding(.bottom, 8)
            }
        case .actions(let message, let bottomPadding, let latest):
            if let conv, let run = message.run {
                ReplyActions(message: message, conv: conv, run: run, alwaysShown: latest)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, bottomPadding)
            }
        }
    }

    @ViewBuilder
    private func footer(for conv: String) -> some View {
        if let error = store.runErrors[conv] {
            RunErrorCard(error: error, conv: conv)
                .padding(.vertical, 6)
        }
        if let hit = store.limitHits[conv] {
            LimitReachedCard(hit: hit, conv: conv)
                .padding(.vertical, 6)
        }
        if let reauth = store.reauthNeeded[conv] {
            SubscriptionReauthCard(requirement: reauth, conv: conv)
                .id(conv)
                .padding(.vertical, 6)
        }
        let asks = store.approvals(in: conv)
        ForEach(asks) { approval in
            ApprovalCard(approval: approval, bringsKip: approval.id == asks.first?.id)
                .padding(.vertical, 6)
        }
        ForEach(store.modelOffers(in: conv)) { offer in
            ModelOfferCard(offer: offer)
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

    /// Goes to the card that waits for you.
    private func showWaiting() {
        found = conv.flatMap { store.approvals(in: $0).first?.id }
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
            store.isThinking(in: conv) ? 1 : 0,
            store.activeRuns[conv] == nil ? 0 : 1,
            store.optimisticWorkingConversations.contains(conv) ? 1 : 0,
            store.isCancelling(in: conv) ? 1 : 0,
            store.slowSendingIDs.count,
            steerTransitions,
            store.work[conv]?.count ?? 0,
            store.approvals(in: conv).count,
            store.modelOffers(in: conv).count,
            store.settingsOffers(in: conv).count,
            store.timedOut(in: conv).count,
            store.reauthNeeded[conv] != nil ? 1 : 0,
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
/// you've scrolled away. Going to a card further up does.
private struct TrackBottom: ViewModifier {
    @Binding var atBottom: Bool
    /// The conversation went to a card you asked for.
    let jumped: Bool
    /// You put a finger on it, or scrolled.
    let onTouch: () -> Void
    /// It rests past its last message, where there's nothing to see, or it was at the end and
    /// drifted away from it without you: back to the end.
    let onPastEnd: () -> Void

    @State private var userScrolling = false
    @State private var resting = true
    @State private var pastEnd = false
    @State private var distanceFromEnd: CGFloat = 0

    /// How close to the end still counts as reading the latest messages.
    private static let slack: CGFloat = 60
    /// How far the end may slip out of view, while you're at it, before it goes back there.
    private static let drift: CGFloat = 8

    private struct Edge: Equatable {
        var paneHeight: CGFloat
        var distanceFromEnd: CGFloat
        var pastEnd: Bool
        /// How far above its true end it rests: the bar under it is part of the end.
        var aboveEnd: CGFloat
    }

    func body(content: Content) -> some View {
        if #available(iOS 18, macOS 15, *) {
            content
                .onScrollGeometryChange(for: Edge.self, of: { geometry in
                    let distance = geometry.contentSize.height - geometry.visibleRect.maxY
                    // Well past what the bars at the top and bottom can account for.
                    let bars = geometry.contentInsets.top + geometry.contentInsets.bottom
                    return Edge(paneHeight: geometry.containerSize.height, distanceFromEnd: distance, pastEnd: distance < -(bars + 40),
                                aboveEnd: distance + geometry.contentInsets.bottom)
                }) { old, new in
                    distanceFromEnd = new.distanceFromEnd
                    pastEnd = new.pastEnd
                    if pastEnd, resting {
                        onPastEnd()
                    } else if atBottom, resting, !userScrolling, !jumped, old.paneHeight == new.paneHeight,
                              new.aboveEnd > Self.drift {
                        // At the end, and the rows change height under it with nothing of yours
                        // moving it: when the iPhone lays the app out again for the app switcher,
                        // or after turning it. Back to the end, as before.
                        onPastEnd()
                    }
                    // A change of the pane's height is the keyboard or the field, not you.
                    if old.paneHeight == new.paneHeight, userScrolling {
                        atBottom = distanceFromEnd <= Self.slack
                    }
                }
                .onScrollPhaseChange { _, phase in
                    resting = phase == .idle
                    switch phase {
                    case .tracking, .interacting, .decelerating:
                        if !userScrolling { onTouch() }
                        userScrolling = true
                    case .idle:
                        if userScrolling || jumped { atBottom = distanceFromEnd <= Self.slack }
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
/// and the agent's own message out of the way under Details. It's Kip telling you, on its own
/// side with its boat tipped over a little, so it's no louder than a reply.
struct RunErrorCard: View {
    @Environment(ChatStore.self) private var store
    let error: String
    let conv: String

    private var retryHelps: Bool { AgentWords.canRetry(error) }

    @State private var showingDetails = false

    var body: some View {
        HStack(alignment: .top, spacing: ChatColumn.gap) {
            KipMark(size: ChatColumn.mark, showsTile: false)
                .rotationEffect(.degrees(-14), anchor: .bottom)
                .padding(.top, -8)
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Kip couldn\u{2019}t finish that")
                    // What happened and what to do, when sending it again wouldn't help (#146).
                    Text(retryHelps ? String(localized: "You can send it again, or say it a different way.") : error)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                if retryHelps {
                    HStack(spacing: 12) {
                        if let run = lastRequestRun {
                            Button("Try Again", systemImage: "arrow.clockwise") {
                                Task { await store.tryAgain(run: run, in: conv) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Button(showingDetails ? "Hide Details" : "Details") {
                            withAnimation(.snappy) { showingDetails.toggle() }
                        }
                        .buttonStyle(.borderless)
                        .font(.footnote)
                    }
                }
                if showingDetails && retryHelps {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        #if os(macOS)
                        .textSelection(.enabled)
                        #endif
                }
            }
            .padding(.horizontal, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The request the error is about: your newest message that started something.
    private var lastRequestRun: String? {
        guard let message = store.messages[conv]?.last(where: {
            $0.role == .user && $0.kind == .message && $0.run != nil && $0.status != .queued
                && $0.disposition != .steered && $0.disposition != .stopped
        }),
              let run = message.run, store.request(for: run, in: conv) != nil else { return nil }
        return run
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
                PreviewCard(preview: preview, conv: conv)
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

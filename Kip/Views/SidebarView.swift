import KipKit
import SwiftUI

/// The list of conversations: what needs you, what Kip is working on, what you pinned, then the
/// rest by day, one line each. On the Mac, what Kip is working on is under Today.
struct SidebarView: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #else
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// On from Edit List in a row's menu, with Done at the top.
    @State private var editMode = EditMode.inactive
    /// It's been reconnecting for a few seconds. Every opening does for a moment, which is
    /// nothing to say.
    @State private var stillReconnecting = false
    #endif
    @Environment(AwayWatch.self) private var watch
    @State private var tab = SidebarTab.chats
    @State private var search = ""
    /// Kept on this device; the agent on your Mac doesn't know about pins yet (#103).
    @AppStorage("pinnedConversations") private var pinned = PinnedConversations()
    /// Folded conversations with the same name that you opened.
    @State private var openStacks: Set<String> = []

    var body: some View {
        // On the Mac the list and the profile bar share the sidebar as two separate rows, so the
        // list ends where the bar begins and conversations never scroll behind it.
        VStack(spacing: 0) {
            if showsTabs {
                Picker("Show", selection: $tab) {
                    Text("Chats").tag(SidebarTab.chats)
                    Text("Made").tag(SidebarTab.made)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            #if os(iOS)
            if let trouble = connectionTrouble { NotConnectedLine(words: trouble) }
            #else
            // On the Mac, New Message shows above the list, not as a section inserted into it:
            // inserting one moved every row below it, and a row that changed while it moved
            // (a reply arriving) could be left behind as a ghost (kip#170).
            if navigator.selection == .newMessage, !(showsTabs && tab == .made) {
                Label("New Message", systemImage: "square.and.pencil")
                    .fontWeight(.medium)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
                    .accessibilityAddTraits(.isSelected)
            }
            #endif
            Group {
                if showsTabs, tab == .made {
                    MadeShelf(words: trimmedSearch)
                } else {
                    chats
                }
            }
            #if os(iOS)
            .navigationTitle(listTitle)
            .navigationBarTitleDisplayMode(sizeClass == .compact ? .inline : .automatic)
            #else
            .navigationTitle("Kip")
            #endif
            .searchable(text: $search, prompt: "Search")
            #if os(macOS)
            Divider()
            ProfileFooter()
            #endif
        }
        #if os(iOS)
        .task(id: store.connection == .connecting) {
            stillReconnecting = false
            guard store.connection == .connecting else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            stillReconnecting = true
        }
        // Nothing left to edit in the other tab or once the list is empty.
        .onChange(of: tab) { editMode = .inactive }
        .onChange(of: store.conversations.isEmpty) { editMode = .inactive }
        #endif
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarLeading) { ProfileButton() }
            ToolbarItem(placement: .primaryAction) {
                if editMode.isEditing {
                    Button("Done") { withAnimation { editMode = .inactive } }
                } else {
                    Button("New Chat", systemImage: "square.and.pencil") { navigator.newMessage() }
                        .disabled(!store.isSetUp)
                }
            }
            #else
            ToolbarItem(placement: .primaryAction) {
                Button("New Message", systemImage: "square.and.pencil") { navigator.newMessage() }
                    .disabled(!store.isSetUp)
            }
            #endif
        }
        .refreshable { await store.refresh() }
    }

    /// The conversations.
    private var chats: some View {
        @Bindable var navigator = navigator
        let sections = self.sections
        return List(selection: $navigator.selection) {
                #if os(iOS)
                if sizeClass == .compact, !isSearching, let away = store.awayNews(watch) {
                    AwayCard(news: away)
                        .listRowInsets(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                #endif
                if showsApprovals {
                    Section {
                        NavigationLink(value: SidebarItem.approvals) {
                            #if os(macOS)
                            Label("Approvals", systemImage: "checkmark.shield")
                            #else
                            // The count sits before the chevron, the way Settings shows one.
                            HStack {
                                Label("Approvals", systemImage: "checkmark.shield")
                                Spacer()
                                Text(store.pendingApprovals.count, format: .number)
                                    .foregroundStyle(.secondary)
                            }
                            #endif
                        }
                        #if os(macOS)
                        .badge(store.pendingApprovals.count)
                        #else
                        .listRowSeparator(.hidden)
                        #endif
                    }
                }

                #if os(iOS)
                if navigator.selection == .newMessage {
                    Section {
                        NavigationLink(value: SidebarItem.newMessage) {
                            Label("New Message", systemImage: "square.and.pencil")
                                .padding(.vertical, 4)
                        }
                        .listRowSeparator(.hidden)
                    }
                }
                #endif

                if isSearching {
                    Section {
                        ForEach(found) { conversation in
                            row(conversation)
                        }
                    }
                } else {
                    ForEach(sections) { section in
                        Section {
                            // A row belongs to its section: a conversation that moves to another
                            // section is taken out and put in, never slid across (kip#170).
                            ForEach(section.entries.map { (key: "\(section.id)/\($0.id)", entry: $0) }, id: \.key) { item in
                                entryView(item.entry, showsDate: !section.kind.saysTheDay)
                            }
                            // Your own order for what you pinned: drag one to move it. The other
                            // sections sort themselves.
                            .onMove(perform: section.kind == .pinned ? movePinned : nil)
                            #if os(iOS)
                            .onDelete { offsets in
                                // Edit mode's delete button asks first, like the swipe.
                                if let i = offsets.first, case .conversation(let conversation) = section.entries[i] {
                                    navigator.delete(conversation.id, in: store)
                                }
                            }
                            #endif
                        } header: {
                            Text(section.kind.title)
                                #if os(iOS)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                // Close to the first row under it, and away from the one above.
                                .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 0, trailing: 16))
                                #endif
                        }
                        #if os(iOS)
                        .listSectionSeparator(.hidden)
                        #endif
                    }
                }
            }
            #if os(macOS)
            .listStyle(.sidebar)
            .onDeleteCommand {
                if let id = navigator.selectedConversation { navigator.delete(id, in: store) }
            }
            // A little air under the title bar before the first conversation.
            .contentMargins(.top, 10, for: .scrollContent)
            // When a section comes or goes, the Mac's list can leave a row it took away on
            // screen, over the row that takes its place (kip#170). A new list can't, so it starts
            // over then, at its top, and nothing in it slides.
            .id(listShape(sections))
            .transaction(value: listShape(sections)) { $0.animation = nil }
            .transaction(value: sections) { $0.animation = nil }
            #else
            .listStyle(.plain)
            .environment(\.defaultMinListHeaderHeight, 0)
            .environment(\.editMode, $editMode)
            #endif
            .overlay {
                #if os(iOS)
                // On iPhone the list is all you see, so it asks you to pair. Where the detail column
                // shows too, the prompt is there instead.
                if !store.isSetUp, sizeClass == .compact {
                    PairPrompt { navigator.showingSettings = true }
                }
                #endif
                if store.isSetUp, (isSearching ? found.isEmpty : store.conversations.isEmpty) {
                    if !isSearching, showsAlmostReady {
                        HowShouldKipAnswerView()
                    } else if !isSearching, isCompact, let name = store.helloName {
                        HelloView(name: name)
                    } else if !isSearching {
                        ContentUnavailableView("No Conversations Yet", systemImage: "bubble.left.and.bubble.right",
                                               description: Text("When you talk with Kip, your conversations show up here."))
                    } else {
                        ContentUnavailableView.search(text: search)
                    }
                }
            }
    }

    /// On iPhone the list is all you see; elsewhere the detail column says it.
    private var showsAlmostReady: Bool {
        isCompact && store.waitsForTheMacsOwner
    }

    private var isCompact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    #if os(iOS)
    /// What to say while the Mac isn't there. Nothing while it is, or before pairing, when the
    /// list asks for that itself.
    private var connectionTrouble: String? {
        let status = ProfileStatus(connection: store.connection, isMac: false)
        switch status {
        case .offline: return ProfileSummary.statusWords(status)
        case .connecting: return stillReconnecting ? ProfileSummary.statusWords(status) : nil
        case .thisMac, .connected, .notSetUp: return nil
        }
    }

    private var listTitle: String {
        // agentName: wire to Named Agents (#29) when it lands; optional, nil-safe.
        switch HeaderTitle.list(isSetUp: store.isSetUp, agentName: nil) {
        case .none: ""
        case .conversations: String(localized: "Chats")
        case .agent(let name): name
        }
    }
    #endif

    /// With nothing made yet, there's nothing to switch to.
    private var showsTabs: Bool { store.isSetUp && !store.made.isEmpty }

    // MARK: Rows

    @ViewBuilder
    private func entryView(_ entry: SidebarEntry, showsDate: Bool) -> some View {
        switch entry {
        case .conversation(let conversation):
            row(conversation, showsDate: showsDate)
        case .stack(let id, let title, let conversations):
            DisclosureGroup(isExpanded: stackOpen(id, conversations)) {
                ForEach(conversations) { conversation in
                    row(conversation, showsDate: showsDate)
                }
            } label: {
                StackRow(title: title, count: conversations.count)
            }
            #if os(iOS)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
            #endif
        }
    }

    private func row(_ conversation: ConversationSummary, showsDate: Bool = true) -> some View {
        NavigationLink(value: SidebarItem.conversation(conversation.id)) {
            ConversationRow(conversation: conversation,
                            selected: navigator.selection == .conversation(conversation.id),
                            showsDate: showsDate,
                            demoHovered: conversation.id == demoHoveredID)
        }
        #if os(iOS)
        .navigationLinkIndicatorVisibility(.hidden)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
        #endif
        .contextMenu {
            pinButton(conversation)
            Button("Rename…", systemImage: "pencil") {
                navigator.rename(conversation.id, in: store)
            }
            #if os(iOS)
            // Handles for your pinned conversations' order, and a delete button on each row.
            if !isSearching {
                Button("Edit List", systemImage: "list.bullet") { withAnimation { editMode = .active } }
            }
            #endif
            Divider()
            Button("Delete…", systemImage: "trash", role: .destructive) {
                navigator.delete(conversation.id, in: store)
            }
        }
        .swipeActions(edge: .trailing) {
            // Not role: .destructive, which would take the row away before you
            // confirm.
            Button("Delete", systemImage: "trash") {
                navigator.delete(conversation.id, in: store)
            }
            .tint(.red)
        }
        .swipeActions(edge: .leading) {
            pinButton(conversation)
                .tint(.orange)
        }
    }

    private func pinButton(_ conversation: ConversationSummary) -> some View {
        let isPinned = pinned.contains(conversation.id)
        return Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") {
            #if os(macOS)
            // No animation on the Mac, where an animated move can leave a ghost row (kip#170).
            pinned.toggle(conversation.id)
            #else
            withAnimation(.snappy) { pinned.toggle(conversation.id) }
            #endif
        }
    }

    /// Open when you opened it, or while the conversation you're in is one of them.
    private func stackOpen(_ id: String, _ conversations: [ConversationSummary]) -> Binding<Bool> {
        Binding {
            openStacks.contains(id) || conversations.contains { $0.id == navigator.selectedConversation }
        } set: { open in
            if open { openStacks.insert(id) } else { openStacks.remove(id) }
        }
    }

    private var movePinned: (IndexSet, Int) -> Void {
        { source, destination in
            let shown = sections.first { $0.kind == .pinned }?.entries.map(\.id) ?? []
            pinned.move(shown: shown, fromOffsets: source, toOffset: destination)
        }
    }

    /// Demo mode only: the row `KIP_DEMO_HOVER_ROW` draws as if the pointer were over it.
    private static let demoHoverRow = SidebarHover.demoRow(environment: ProcessInfo.processInfo.environment)

    private var demoHoveredID: String? {
        guard let row = Self.demoHoverRow else { return nil }
        let shown = isSearching ? found : sections.flatMap(\.entries).flatMap(\.conversations)
        return shown.indices.contains(row) ? shown[row].id : nil
    }

    // MARK: What's in the list

    private var trimmedSearch: String { search.trimmingCharacters(in: .whitespaces) }
    private var isSearching: Bool { !trimmedSearch.isEmpty }

    /// A conversation that waits for you is at the top of the list by itself, so the page with
    /// every approval is only worth a row when there are a few, or one no conversation here shows.
    private var showsApprovals: Bool {
        guard !isSearching, !store.pendingApprovals.isEmpty else { return false }
        if store.pendingApprovals.count > 1 || navigator.selection == .approvals { return true }
        let shown = Set(store.conversations.map(\.id))
        return store.pendingApprovals.contains { approval in approval.conv.map { !shown.contains($0) } ?? true }
    }

    private var sections: [SidebarSection] {
        #if os(macOS)
        // Its row already says what Kip is doing.
        let gathersWorking = false
        #else
        let gathersWorking = true
        #endif
        return SidebarSection.sections(of: store.conversations,
                                       needsYou: Set(store.pendingApprovals.compactMap(\.conv)),
                                       working: Set(store.conversations.map(\.id).filter { store.isWorking(in: $0) }),
                                       gathersWorking: gathersWorking,
                                       pinned: pinned.ids)
    }

    #if os(macOS)
    /// Which sections the list has now, Approvals included. Search shows one, whatever it finds.
    private func listShape(_ sections: [SidebarSection]) -> [String] {
        isSearching ? ["search"] : (showsApprovals ? ["approvals"] : []) + sections.map(\.id)
    }
    #endif

    private var found: [ConversationSummary] {
        let words = trimmedSearch
        return SidebarSection.newestFirst(store.conversations.filter { conversation in
            if conversation.title?.localizedStandardContains(words) == true { return true }
            return store.messages[conversation.id]?.contains { $0.text.localizedStandardContains(words) } ?? false
        })
    }
}

#if os(iOS)
/// One line above the list while the Mac can't be reached. Tap it to try again.
private struct NotConnectedLine: View {
    @Environment(ChatStore.self) private var store
    let words: String

    var body: some View {
        Button {
            Task { await store.refresh() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .accessibilityHidden(true)
                Text(words)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text("Try Again")
            }
            .font(.footnote)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
#endif

private extension SidebarSection.Kind {
    var title: LocalizedStringKey {
        switch self {
        case .needsYou: return "Needs You"
        case .working: return "Working"
        case .pinned: return "Pinned"
        case .today: return "Today"
        case .yesterday: return "Yesterday"
        case .previousWeek: return "Previous 7 Days"
        case .earlier: return "Earlier"
        }
    }
}

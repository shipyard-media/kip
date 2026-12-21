import KipKit
import SwiftUI

struct SidebarView: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #else
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @State private var search = ""

    var body: some View {
        @Bindable var navigator = navigator
        // The list and the profile bar share the sidebar as two separate rows, so the list
        // ends where the bar begins and conversations never scroll behind it.
        VStack(spacing: 0) {
            List(selection: $navigator.selection) {
                if !store.pendingApprovals.isEmpty, search.isEmpty {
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
                        #endif
                    }
                }

                Section {
                    if navigator.selection == .newMessage {
                        NavigationLink(value: SidebarItem.newMessage) {
                            Text("New Message")
                                .font(.headline)
                                .padding(.vertical, 6)
                        }
                    }
                    ForEach(conversations) { conversation in
                        NavigationLink(value: SidebarItem.conversation(conversation.id)) {
                            ConversationRow(conversation: conversation,
                                            selected: navigator.selection == .conversation(conversation.id),
                                            demoHovered: conversation.id == demoHoveredID)
                        }
                        .contextMenu {
                            Button("Rename…", systemImage: "pencil") {
                                navigator.rename(conversation.id, in: store)
                            }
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
                    }
                    // Your own order, like channels: drag a conversation to move it. Not while
                    // searching, when the rows shown aren't the whole list.
                    .onMove(perform: moveAction)
                    #if os(iOS)
                    .onDelete { offsets in
                        // Edit mode's delete button asks first, like the swipe.
                        if let i = offsets.first { navigator.delete(conversations[i].id, in: store) }
                    }
                    #endif
                }
            }
            #if os(macOS)
            .listStyle(.sidebar)
            .onDeleteCommand {
                if let id = navigator.selectedConversation { navigator.delete(id, in: store) }
            }
            // A little air under the title bar before the first conversation.
            .contentMargins(.top, 10, for: .scrollContent)
            #else
            .listStyle(.plain)
            #endif
            #if os(iOS)
            .navigationTitle(listTitle)
            .navigationBarTitleDisplayMode(sizeClass == .compact ? .inline : .automatic)
            #else
            .navigationTitle("Kip")
            #endif
            .searchable(text: $search, prompt: "Search")
            .overlay {
                #if os(iOS)
                // On iPhone the list is all you see, so it asks you to pair. Where the detail column
                // shows too, the prompt is there instead.
                if !store.isSetUp, sizeClass == .compact {
                    PairPrompt { navigator.showingSettings = true }
                }
                #endif
                if store.isSetUp, conversations.isEmpty {
                    if search.isEmpty {
                        ContentUnavailableView("No Conversations Yet", systemImage: "bubble.left.and.bubble.right",
                                               description: Text("When you talk with Kip, your conversations show up here."))
                    } else {
                        ContentUnavailableView.search(text: search)
                    }
                }
            }
            Divider()
            ProfileFooter()
        }
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarLeading) {
                Button("Settings", systemImage: "gearshape") { navigator.showingSettings = true }
            }
            if !store.conversations.isEmpty {
                // Edit shows the handles for putting conversations in your own order.
                ToolbarItem(placement: .topBarLeading) {
                    EditButton()
                }
            }
            #endif
            ToolbarItem(placement: .primaryAction) {
                Button("New Message", systemImage: "square.and.pencil") { navigator.newMessage() }
                    .disabled(!store.isSetUp)
            }
        }
        .refreshable { await store.refresh() }
    }

    #if os(iOS)
    private var listTitle: String {
        // agentName: wire to Named Agents (#29) when it lands; optional, nil-safe.
        switch HeaderTitle.list(isSetUp: store.isSetUp, agentName: nil) {
        case .none: ""
        case .conversations: String(localized: "Conversations")
        case .agent(let name): name
        }
    }
    #endif

    private var moveAction: ((IndexSet, Int) -> Void)? {
        guard search.isEmpty else { return nil }
        return { source, destination in
            Task { await store.move(fromOffsets: source, toOffset: destination) }
        }
    }

    /// Demo mode only: the row `KIP_DEMO_HOVER_ROW` draws as if the pointer were over it.
    private static let demoHoverRow = SidebarHover.demoRow(environment: ProcessInfo.processInfo.environment)

    private var demoHoveredID: String? {
        guard let row = Self.demoHoverRow else { return nil }
        let shown = conversations
        return shown.indices.contains(row) ? shown[row].id : nil
    }

    private var conversations: [ConversationSummary] {
        let trimmed = search.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return store.conversations }
        return store.conversations.filter { conversation in
            if conversation.title?.localizedStandardContains(trimmed) == true { return true }
            return store.messages[conversation.id]?.contains { $0.text.localizedStandardContains(trimmed) } ?? false
        }
    }
}

import KipKit
import SwiftUI

/// Settings › Connections › Web Search: the service Kip looks things up with, and its key
/// (kip#201). The key is saved like a model's: on this Mac only, and never shown again.
/// iPhone and iPad say how it stands.
///
/// Leaves itself out when your Mac doesn't know about it yet. The page that holds it loads it
/// with `store.loadWebSearch()`.
struct WebSearchSection: View {
    @Environment(ChatStore.self) private var store
    #if os(macOS)
    @State private var editing: ModelKey?
    @State private var removing: ModelKey?
    @State private var problem: String?
    @State private var note: String?
    #endif

    var body: some View {
        if let key = store.searchKey, let services = store.searchKeys {
            Section {
                #if os(macOS)
                Picker("Search With", selection: selection) {
                    ForEach(services) { service in
                        Text(service.title).tag(service.id)
                    }
                }
                .accessibilityIdentifier("webSearchService")
                keyRow(key)
                #else
                LabeledContent("Search With", value: key.title)
                LabeledContent("Key") {
                    if !key.saved {
                        Text("Not set")
                    } else if key.usable {
                        Text("Saved")
                    } else {
                        Text("Not accepted")
                    }
                }
                #endif
            } header: {
                Text("Web Search")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    #if os(macOS)
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    } else if let note {
                        Text(note)
                    }
                    #endif
                    Text("Conversations on a Claude plan search the web as part of the plan, with no key. For any other model, Kip looks things up with this service.")
                    #if os(iOS)
                    Text("Add or change the key with Kip on your Mac.")
                    #endif
                }
            }
            #if os(macOS)
            .sheet(item: $editing) { key in
                ModelKeySheet(key: key)
                    .environment(store)
            }
            .confirmationDialog(
                "Remove the \(removing?.title ?? "") key?",
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                presenting: removing
            ) { key in
                Button("Remove", role: .destructive) { remove(key) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Kip can\u{2019}t look things up with it until you add a key again.")
            }
            #endif
        }
    }

    #if os(macOS)
    private var selection: Binding<String> {
        Binding {
            store.searchService ?? ""
        } set: { id in
            problem = nil
            note = nil
            Task {
                do {
                    try await store.setSearchService(id)
                } catch {
                    problem = ModelKeySheet.words(for: error)
                }
            }
        }
    }

    private func keyRow(_ key: ModelKey) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(key.title) Key")
                if key.saved, !key.usable {
                    Label("\(key.title) didn\u{2019}t accept this key", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if key.saved, store.searchState == .blocked {
                    // A new key wouldn't help: only that file, or another service, does.
                    Label("Your own settings file on this Mac blocks \(key.title)", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if key.saved {
                Menu {
                    Button("Replace…") { edit(key) }
                    Button("Remove…", role: .destructive) { removing = key }
                } label: {
                    Text("Saved")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("\(key.title) key options")
            } else {
                Button("Add…") { edit(key) }
                    .accessibilityLabel("Add \(key.title) key")
                    .accessibilityIdentifier("addKey-\(key.id)")
            }
        }
    }

    private func edit(_ key: ModelKey) {
        problem = nil
        note = nil
        editing = key
    }

    private func remove(_ key: ModelKey) {
        problem = nil
        note = nil
        Task {
            do {
                note = try await store.removeModelKey(key.id).note
            } catch {
                problem = ModelKeySheet.words(for: error)
            }
        }
    }
    #endif
}

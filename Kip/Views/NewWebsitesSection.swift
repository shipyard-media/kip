import KipKit
import SwiftUI

/// Settings › Connections › New Websites: whether Kip asks before it opens a site it hasn't
/// opened before (kip#222). The Mac's owner chooses, on the Mac; iPhone and iPad say how it
/// stands. A site a settings file blocks stays blocked either way.
///
/// Leaves itself out when your Mac doesn't know about it yet. The page that holds it loads it
/// with `store.loadSiteAccess()`.
struct NewWebsitesSection: View {
    @Environment(ChatStore.self) private var store
    #if os(macOS)
    @State private var working = false
    @State private var problem: String?
    #endif

    var body: some View {
        if let access = store.siteAccess, access.isSupported {
            Section {
                #if os(macOS)
                Picker("When Kip needs a new website", selection: selection) {
                    ForEach(NewSitesChoice.allCases) { choice in
                        Text(choice.title).tag(Optional(choice))
                    }
                }
                .pickerStyle(.radioGroup)
                .disabled(working)
                .accessibilityIdentifier("newWebsites")
                #else
                LabeledContent("When Kip needs a new website", value: access.newSites?.title ?? String(localized: "Blocked"))
                #endif
            } header: {
                Text("New Websites")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    #if os(macOS)
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    }
                    #endif
                    if access.newSites == nil {
                        Text("A settings file on your Mac blocks every website it doesn\u{2019}t list. Choosing one of these changes that, and leaves the file as it is.")
                    } else {
                        Text("With Open Any Site, a page that tricks Kip could send your information to a site you never chose.")
                    }
                    #if os(iOS)
                    Text("Change this with Kip on your Mac.")
                    #endif
                }
            }
        }
    }

    #if os(macOS)
    private var selection: Binding<NewSitesChoice?> {
        Binding {
            store.siteAccess?.newSites
        } set: { choice in
            guard let choice, choice != store.siteAccess?.newSites else { return }
            working = true
            problem = nil
            Task {
                do {
                    try await store.setNewSites(choice)
                } catch AgentError.notAllowed, AgentError.server(403, _) {
                    // This Kip is paired with another Mac's.
                    problem = String(localized: "Change this with Kip on the Mac that runs it.")
                } catch {
                    problem = String(localized: "Kip couldn\u{2019}t save that. Try again in a moment.")
                }
                working = false
            }
        }
    }
    #endif
}

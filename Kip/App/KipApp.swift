import KipKit
import SwiftUI

@main
struct KipApp: App {
    @State private var store = ChatStore.live()
    @State private var navigator = Navigator.initial()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(navigator)
                .task {
                    #if os(macOS)
                    WindowSnapshot.runIfAsked()
                    #endif
                    store.start()
                }
        }
        #if os(macOS)
        .defaultSize(width: 920, height: 640)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Message") { navigator.newMessage() }
                    .keyboardShortcut("n")
                    .disabled(!store.isSetUp)
                Divider()
                Button("Rename Conversation…") {
                    if let id = navigator.selectedConversation { navigator.rename(id, in: store) }
                }
                .disabled(navigator.selectedConversation == nil)
                Button("Delete Conversation…") {
                    if let id = navigator.selectedConversation { navigator.delete(id, in: store) }
                }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(navigator.selectedConversation == nil)
            }
        }
        #endif

        #if os(macOS)
        Settings {
            SettingsView()
                .environment(store)
                .environment(navigator)
        }
        #endif
    }
}

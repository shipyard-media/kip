#if os(macOS)
import AppKit
import KipKit
import SwiftUI

/// Setting up Messages on the Mac: letting Kip read your texts, which macOS has you do yourself
/// in System Settings, then names from Contacts, then sending. Only the first is needed. It
/// notices by itself when each is done.
struct MessagesSetupSheet: View {
    /// Called when you turn Messages on.
    let turnOn: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var reader = MessagesReaderAgent.State.off
    @State private var canRead = false
    /// Nobody has used Messages in this Mac login.
    @State private var nothingToRead = false
    @State private var names = AppleConnections.Access.unknown
    @State private var sending = AppleConnections.Access.unknown
    @State private var asking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Let Kip Use Messages")
                    .font(.title2.bold())
                Text("Ask about your texts, and have Kip write an answer. Kip shows you each text first and sends it only when you say yes.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            step(1, "Read your messages", done: canRead) { readingStep }
            step(2, "Show names from Contacts", done: names.isGranted) { namesStep }
            step(3, "Send texts you\u{2019}ve approved", done: sending.isGranted) { sendingStep }
            Text("What Kip reads to answer you goes to the model you chose, like the rest of your conversation. Kip looks only when a question needs it, keeps no copy of your messages, and hides sign-in codes it recognizes.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Not Now", role: .cancel) { cancel() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Turn On Messages") {
                    turnOn()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canRead)
            }
        }
        .padding(24)
        .frame(width: 540)
        .task { await watch() }
    }

    // MARK: Steps

    private func step(_ number: Int, _ title: LocalizedStringKey, done: Bool, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .foregroundStyle(done ? AnyShapeStyle(.green) : AnyShapeStyle(.tint))
                .accessibilityLabel(done ? "Done" : "Step \(number)")
            VStack(alignment: .leading, spacing: 8) {
                Text(title).fontWeight(.semibold)
                if !done { content() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var readingStep: some View {
        switch reader {
        case .unsigned:
            words("This copy of Kip isn\u{2019}t signed by a developer, so macOS can\u{2019}t give it access to your messages.")
        case .needsApproval:
            words("macOS has Kip\u{2019}s background items turned off. Turn on Kip under Login Items & Extensions, then come back here.")
            Button("Open Login Items\u{2026}") { MessagesReaderAgent.openLoginItems() }
        case .on, .off:
            if nothingToRead {
                words("Messages hasn\u{2019}t been used in this Mac login. Open the Messages app, sign in, and come back here.")
            } else {
                words("macOS keeps your messages locked, and only you can unlock them. You give access to Kip Messages, a small part of Kip that opens your message history and nothing else. The rest of Kip can\u{2019}t open it.")
                if Self.hasFolderChoice { folderSteps } else { fullDiskSteps }
            }
        }
    }

    /// macOS 27.3 and later: one folder instead of the whole disk.
    @ViewBuilder private var folderSteps: some View {
        words("""
        1. Choose Open System Settings, then Full Disk Access.
        2. Click Add (+). Drag Kip Messages from here into the window that opens, and click Open.
        3. When macOS asks, click Choose Folder, not Bypass System Protections. Drag the Messages folder from here into that window, and allow it.
        """)
        HStack(spacing: 12) {
            DraggableItem(url: MessagesReaderAgent.app, title: "Kip Messages")
            DraggableItem(url: MessagesReaderAgent.historyFolder, title: "Messages folder", symbol: "folder.fill")
            Spacer()
            settingsButton
        }
    }

    @ViewBuilder private var fullDiskSteps: some View {
        words("""
        1. Choose Open System Settings. Full Disk Access opens.
        2. Turn on Kip Messages in the list. If it isn\u{2019}t there, drag it from here into the list.
        3. Enter your Mac\u{2019}s password when macOS asks. The Mac\u{2019}s owner may have to do this.
        """)
        words("macOS has only this one switch, and it would let Kip Messages open any file on this Mac. It opens your message history and nothing else.")
        HStack(spacing: 12) {
            DraggableItem(url: MessagesReaderAgent.app, title: "Kip Messages")
            Spacer()
            settingsButton
        }
    }

    private var settingsButton: some View {
        Button("Open System Settings\u{2026}") { openURL(AppleConnections.Kind.messages.privacySettingsURL) }
    }

    @ViewBuilder private var namesStep: some View {
        words("Without this, Kip knows people only by their number, and can\u{2019}t text someone by name.")
        if names.isBlocked {
            Button("Open System Settings\u{2026}") { openURL(AppleConnections.Kind.contacts.privacySettingsURL) }
        } else {
            Button("Allow Contacts\u{2026}") { ask { names = await AppleAccess.request(.contacts) } }
                .disabled(asking)
        }
    }

    @ViewBuilder private var sendingStep: some View {
        words("Kip hands an approved text to the Messages app, which sends it as you.")
        if sending.isBlocked {
            Button("Open System Settings\u{2026}") {
                openURL(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            }
        } else {
            Button("Allow Sending\u{2026}") { ask { sending = await AppleAccess.requestSending() } }
                .disabled(asking)
        }
    }

    private func words(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// From macOS 27.3 on, System Settings offers one folder in place of the whole disk.
    static var hasFolderChoice: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    }

    // MARK: Actions

    private func ask(_ question: @escaping @MainActor () async -> Void) {
        asking = true
        Task { @MainActor in
            await question()
            asking = false
        }
    }

    private func cancel() {
        // Setting it up again from a row that's already on leaves that as it was.
        if !canRead { MessagesReaderAgent.stop() }
        dismiss()
    }

    /// Looks again every few seconds while the sheet is open. Each look has the reader really
    /// try to open the history, which is also what puts it in the list in System Settings.
    private func watch() async {
        MessagesReaderAgent.start()
        while !Task.isCancelled {
            reader = MessagesReaderAgent.state
            if reader == .off { reader = MessagesReaderAgent.start() }
            if reader == .on {
                let history = await Task.detached { MessagesSetup.history(seconds: 12) }.value
                canRead = history == .ready
                nothingToRead = history == .empty
            } else {
                canRead = false
            }
            names = AppleAccess.state(.contacts)
            sending = await Task.detached { AppleAccess.sendingState() }.value
            try? await Task.sleep(for: .seconds(3))
        }
    }
}

/// Something to drag into System Settings, for people who'd never look inside an app for it.
/// Its menu has the same for a keyboard.
private struct DraggableItem: View {
    let url: URL
    let title: LocalizedStringKey
    var symbol: String?

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let symbol {
                    Image(systemName: symbol)
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(.blue)
                        .padding(4)
                } else {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable()
                }
            }
            .frame(width: 44, height: 44)
            Text(title)
                .font(.caption)
        }
        .padding(8)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(object: url as NSURL) }
        .contextMenu {
            Button("Copy Location") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.path, forType: .string)
            }
        }
        .help("Drag this into System Settings. Or Control-click it, choose Copy Location, and in the window press Shift-Command-G and paste.")
        .accessibilityElement(children: .combine)
    }
}
#endif

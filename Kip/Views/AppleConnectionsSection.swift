import KipKit
import SwiftUI

/// Contacts, Notes, Reminders and Messages on your Mac: a switch for each. Kip looks things up
/// without asking, and asks you each time before it adds, changes, deletes or sends anything.
///
/// On the Mac that runs your agent, turning one on asks macOS for access first, with macOS's
/// own dialog. On an iPhone or iPad the switches work the same, but macOS access can only be
/// given on the Mac, so a row says when that's still to do. Messages needs a few steps, so on
/// the Mac it has a sheet of its own.
///
/// Leaves itself out when your Mac doesn't know about these yet.
struct AppleConnectionsSection: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.openURL) private var openURL

    /// nil until loaded, and when your Mac can't say. Settings loads it with `load(from:)`.
    @Binding var status: AppleConnections?
    @State private var working: AppleConnections.Kind?
    @State private var problem: String?
    #if os(macOS)
    @State private var settingUpMessages = false
    #endif

    var body: some View {
        Group {
            if let status {
                Section {
                    if status.available {
                        ForEach(AppleConnections.Kind.allCases) { kind in
                            row(status.connection(kind))
                        }
                    } else {
                        Text(status.problem ?? String(localized: "Contacts, Notes, Reminders and Messages need Kip for Mac to run your agent."))
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("On Your Mac")
                } footer: {
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    } else {
                        Text("Kip uses the Contacts, Notes, Reminders and Messages on your Mac. It looks things up without asking, and asks you each time before it adds, changes, deletes or sends anything. What it reads to answer you goes to the model you chose. Your lists in Reminders are separate from Kip\u{2019}s own reminders.")
                    }
                }
            }
        }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Back from System Settings: what macOS allows may have changed.
            Task { await reload() }
        }
        .sheet(isPresented: $settingUpMessages) {
            MessagesSetupSheet { turnOnMessages() }
        }
        #endif
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ connection: AppleConnections.Connection) -> some View {
        let kind = connection.kind
        HStack(spacing: 12) {
            Image(systemName: kind.symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(color(kind), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(kind.title)
                Text(subtitle(connection))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if working == kind {
                ProgressView().controlSize(.small)
            } else if connection.enabled, needsAccess(connection), canAskMacOS {
                Button(kind == .messages ? "Set Up\u{2026}" : "Allow Access\u{2026}") { allowAccess(kind) }
                    .buttonStyle(.borderless)
            } else if connection.enabled, connection.access.isBlocked, canAskMacOS {
                Button("Open System Settings\u{2026}") { openURL(kind.privacySettingsURL) }
                    .buttonStyle(.borderless)
            }
            Toggle(kind.title, isOn: Binding(
                get: { connection.enabled },
                set: { turn(kind, on: $0) }
            ))
            .labelsHidden()
            .disabled(working != nil)
        }
    }

    private func color(_ kind: AppleConnections.Kind) -> Color {
        switch kind {
        case .contacts: return .gray
        case .notes: return .yellow
        case .reminders: return .blue
        case .messages: return .green
        }
    }

    private func needsAccess(_ connection: AppleConnections.Connection) -> Bool {
        // Messages has one way on whatever stands in it: its own sheet.
        connection.access == .notDetermined || (connection.kind == .messages && connection.access.isBlocked)
    }

    private func subtitle(_ connection: AppleConnections.Connection) -> String {
        guard connection.enabled else { return connection.kind.summary }
        if connection.access.isBlocked, !needsAccess(connection) {
            return String(localized: "Turned off in System Settings on your Mac")
        }
        if needsAccess(connection) {
            if connection.kind == .messages {
                return canAskMacOS
                    ? String(localized: "Needs setting up on this Mac")
                    : String(localized: "Set it up in Kip on your Mac")
            }
            return canAskMacOS
                ? String(localized: "Needs your OK on this Mac")
                : String(localized: "Allow access in Kip on your Mac")
        }
        return connection.kind.summary
    }

    private var canAskMacOS: Bool { Self.canAskMacOS(store) }

    /// This device is the Mac that runs the agent, so it can ask macOS.
    @MainActor
    static func canAskMacOS(_ store: ChatStore) -> Bool {
        #if os(macOS)
        guard let address = store.address else { return false }
        return PrivateNetworkAddress.isLocalAgent(address.url)
        #else
        return false
        #endif
    }

    @MainActor
    static func load(from store: ChatStore) async -> AppleConnections? {
        guard store.isConnected, let fresh = try? await store.appleConnections() else { return nil }
        return await withLocalAccess(fresh, store: store)
    }

    /// On the Mac that runs the agent, what macOS says now is fresher than what the agent heard.
    @MainActor
    static func withLocalAccess(_ status: AppleConnections, store: ChatStore) async -> AppleConnections {
        #if os(macOS)
        guard canAskMacOS(store) else { return status }
        // Asking about Messages takes a moment, so it's done away from the main thread, and only
        // when it's on: asking starts Kip's reader.
        var messages = AppleConnections.Access.unknown
        if status.connection(.messages).enabled {
            messages = await Task.detached { AppleAccess.state(.messages) }.value
        }
        return status.updatingAccess { [messages] kind in kind == .messages ? messages : AppleAccess.state(kind) }
        #else
        return status
        #endif
    }

    // MARK: Actions

    private func reload() async {
        // A failed reload keeps the last status.
        if let fresh = await Self.load(from: store) { status = fresh }
    }

    private func turn(_ kind: AppleConnections.Kind, on: Bool) {
        #if os(macOS)
        if kind == .messages, canAskMacOS {
            if on {
                settingUpMessages = true
                return
            }
            // Off means nothing of Kip's can open the history any more, whoever asks.
            MessagesReaderAgent.stop()
        }
        #endif
        run(kind) {
            #if os(macOS)
            if on, canAskMacOS, !AppleAccess.state(kind).isGranted {
                let access = await AppleAccess.request(kind)
                if access.isBlocked {
                    problem = String(localized: "\(kind.title) is turned off for Kip in System Settings › Privacy & Security. Turn it on there, then try again.")
                    return
                }
                if access == .notDetermined {
                    problem = String(localized: "Kip didn\u{2019}t get access to \(kind.title). Try again and choose Allow.")
                    return
                }
            }
            #endif
            status = await Self.withLocalAccess(try await store.setAppleConnection(kind, enabled: on), store: store)
        }
    }

    #if os(macOS)
    private func turnOnMessages() {
        run(.messages) {
            status = await Self.withLocalAccess(try await store.setAppleConnection(.messages, enabled: true), store: store)
        }
    }
    #endif

    private func allowAccess(_ kind: AppleConnections.Kind) {
        #if os(macOS)
        if kind == .messages {
            settingUpMessages = true
            return
        }
        #endif
        run(kind) {
            #if os(macOS)
            _ = await AppleAccess.request(kind)
            #endif
            await reload()
        }
    }

    private func run(_ kind: AppleConnections.Kind, _ action: @escaping @MainActor () async throws -> Void) {
        working = kind
        problem = nil
        Task { @MainActor in
            do {
                try await action()
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = nil
        }
    }
}

import AuthenticationServices
import KipKit
import SwiftUI

/// Online services Kip can use for you, like Notion or Linear. Pick one from the list and sign
/// in on its own page, on any of your devices; the sign-in stays on your Mac. On the Mac you can
/// also add one by its web address. Kip asks you before each thing it does with a connector.
///
/// Leaves itself out when your Mac doesn't know about connectors yet.
struct ConnectorsSection: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Environment(\.scenePhase) private var scenePhase

    /// nil until loaded, and when your Mac can't say.
    @State private var list: ConnectorList?
    @State private var adding = false
    @State private var working = false
    @State private var problem: String?
    @State private var removing: Connector?
    /// A sign-in started from a row here.
    @State private var signIn = ConnectorSignIn()
    /// The first load has answered. Until then the section shows, so its task runs at all: with
    /// nothing in it, the section never appears and its `.task` never starts.
    @State private var checked = false

    var body: some View {
        Group {
            // Connectors are the Mac owner's; the Mac refuses family members' devices.
            if store.isMacOwner, list != nil || !checked {
                Section {
                    if let list {
                        if list.servers.isEmpty {
                            Text("None yet")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(list.servers) { connector in
                            row(for: connector)
                        }
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }
                    if canAdd {
                        #if os(macOS)
                        Button("Add Connector…") { adding = true }
                            .disabled(busy)
                        #else
                        NavigationLink("Add Connector…") {
                            AddConnectorPage(list: $list)
                        }
                        .disabled(busy)
                        #endif
                    }
                } header: {
                    Text("Connectors")
                } footer: {
                    footer
                }
                .confirmationDialog(
                    "Remove \(removing?.title ?? "Connector")?",
                    isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                    titleVisibility: .visible
                ) {
                    Button("Remove", role: .destructive) {
                        if let removing { remove(removing) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Kip forgets this service on your Mac and asks it to end the sign-in.")
                }
                #if os(macOS)
                .sheet(isPresented: $adding) {
                    NavigationStack {
                        AddConnectorPage(list: $list)
                    }
                    .frame(width: 460, height: 520)
                    .environment(store)
                }
                #endif
            }
        }
        .task(id: store.isConnected) {
            await load()
            #if os(macOS)
            if canAdd, DemoScreen(environment: ProcessInfo.processInfo.environment) == .addConnector {
                adding = true
            }
            #endif
        }
        .onChange(of: scenePhase) { old, new in signIn.sceneChanged(from: old, to: new) }
    }

    private var busy: Bool { working || signIn.name != nil }

    /// The Mac can always add one by its address. Other devices can once the Mac has the list.
    private var canAdd: Bool {
        #if os(macOS)
        list != nil
        #else
        list?.services != nil
        #endif
    }

    @ViewBuilder
    private var footer: some View {
        if let problem {
            Text(problem).foregroundStyle(.red)
        } else if canAdd {
            Text("Let Kip work with services you use, like Notion or Linear. Kip asks you before each thing it does with one.")
        } else {
            Text("Update Kip on your Mac to add connectors from here.")
        }
    }

    private func row(for connector: Connector) -> some View {
        HStack(spacing: 12) {
            ConnectorIcon(name: connector.name)
            VStack(alignment: .leading, spacing: 1) {
                Text(connector.title)
                Text(connector.needsSignIn ? String(localized: "Sign in to use it") : connector.host)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if signIn.name == connector.name {
                ProgressView().controlSize(.small)
            } else if connector.needsSignIn, canAdd {
                Button("Sign In…") { startSignIn(to: connector) }
                    .disabled(busy)
                    .accessibilityLabel("Sign in to \(connector.title)")
            }
            #if os(macOS)
            Button("Remove", role: .destructive) { removing = connector }
                .buttonStyle(.borderless)
                .disabled(busy)
                .accessibilityLabel("Remove \(connector.title)")
            #endif
        }
        #if os(iOS)
        .swipeActions(edge: .trailing) {
            if canAdd, !busy {
                // Not the destructive role: that takes the row away before you've confirmed.
                Button("Remove") { removing = connector }
                    .tint(.red)
            }
        }
        #endif
    }

    @MainActor
    private func load() async {
        // Losing the Mac for a moment, say while you look up a sign-in code in Mail, keeps what
        // was shown: taking the section away would close the page you're signing in from.
        guard store.isConnected, store.isMacOwner else { return }
        defer { if !Task.isCancelled { checked = true } }
        do {
            list = try await store.connectors()
            problem = nil
        } catch AgentError.needsUpdate {
            // A Mac too old for connectors: the section stays hidden.
            list = nil
        } catch AgentError.server(404, _) {
            list = nil
        } catch is CancellationError {
            return
        } catch {
            // Anything else, like a dropped connection, keeps what was shown and says so.
            guard !Task.isCancelled else { return }
            list = list ?? ConnectorList(servers: [])
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func startSignIn(to connector: Connector) {
        problem = nil
        Task { @MainActor in
            do {
                if let fresh = try await signIn.run(connector.name, store: store, session: webAuthenticationSession) {
                    list = fresh
                }
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func remove(_ connector: Connector) {
        working = true
        problem = nil
        Task { @MainActor in
            do {
                list = try await store.removeConnector(connector.name)
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }
}

/// Signs in to one service: opens its page in the system's sign-in sheet, and hands the address
/// it comes back to, on this device, to your Mac, which finishes. Kip never sees a token.
@MainActor
@Observable
final class ConnectorSignIn {
    /// The connector being signed in to.
    private(set) var name: String?
    @ObservationIgnored private var returning: SignInReturn?

    /// The new list, or nil when you closed the page.
    func run(_ name: String, store: ChatStore, session: WebAuthenticationSession) async throws -> ConnectorList? {
        guard self.name == nil else { return nil }
        self.name = name
        let returning = SignInReturn()
        self.returning = returning
        defer {
            returning.stop()
            self.returning = nil
            self.name = nil
        }
        let address = try await returning.start()
        let started = try await store.startConnectorSignIn(name, returningTo: address)
        // No page to open: the service needs no sign-in.
        guard let page = started.signInPage else { return started }
        do {
            _ = try await session.authenticate(using: page, callbackURLScheme: SignInReturn.scheme, preferredBrowserSession: .shared)
        } catch {
            // Closing the page yourself after it already came back is fine.
            if returning.callback == nil {
                _ = try? await store.cancelConnectorSignIn(name)
                if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { return nil }
                throw ConnectorSignInProblem.unfinished
            }
        }
        guard let callback = returning.callback else {
            _ = try? await store.cancelConnectorSignIn(name)
            throw ConnectorSignInProblem.unfinished
        }
        return try await store.finishConnectorSignIn(name, callback: callback)
    }

    func sceneChanged(from old: ScenePhase, to new: ScenePhase) {
        #if os(iOS)
        // The system closes the return address while Kip is in the background.
        if old == .background, let returning {
            Task { await returning.reopen() }
        }
        #endif
    }
}

private enum ConnectorSignInProblem: LocalizedError {
    case unfinished

    var errorDescription: String? {
        String(localized: "The sign-in didn't finish. Try again.")
    }
}

/// The services you can pick, the way Settings lists accounts to add. Choosing one opens its
/// sign-in page. A page of its own on iPhone and iPad, a sheet on the Mac.
private struct AddConnectorPage: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Environment(\.scenePhase) private var scenePhase
    @Binding var list: ConnectorList?

    @State private var signIn = ConnectorSignIn()
    @State private var problem: Problem?

    /// What went wrong, and with which service.
    private struct Problem {
        var service: String
        var words: String
    }

    private var added: Set<String> { Set((list?.servers ?? []).filter { !$0.needsSignIn }.map(\.name)) }

    var body: some View {
        Form {
            if let services = list?.services {
                Section {
                    ForEach(services) { service in
                        row(for: service)
                    }
                } footer: {
                    #if os(macOS)
                    Text("You sign in on the service's own page. The sign-in stays on this Mac.")
                    #else
                    Text("You sign in on the service's own page. The sign-in stays on your Mac. If a service isn't here, you can add it by its web address in Kip on your Mac.")
                    #endif
                }
            }
            #if os(macOS)
            Section {
                NavigationLink("Add by Web Address…") {
                    ConnectorAddressPage(taken: Set((list?.servers ?? []).map(\.name)), signIn: signIn) { fresh in
                        list = fresh
                    } done: {
                        dismiss()
                    }
                }
                .disabled(signIn.name != nil)
            } footer: {
                Text("For a service that isn't listed but offers a connector.")
            }
            #endif
        }
        .formStyle(.grouped)
        .navigationTitle("Add Connector")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #else
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
        #endif
        .alert(
            "Couldn't Connect to \(problem?.service ?? "")",
            isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(problem?.words ?? "")
        }
        .onChange(of: scenePhase) { old, new in signIn.sceneChanged(from: old, to: new) }
    }

    private func row(for service: ConnectorService) -> some View {
        Button {
            connect(service)
        } label: {
            HStack(spacing: 12) {
                ConnectorIcon(name: service.id)
                VStack(alignment: .leading, spacing: 1) {
                    Text(service.title)
                        .foregroundStyle(.primary)
                    Text(service.about)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if signIn.name == service.id {
                    ProgressView().controlSize(.small)
                } else if added.contains(service.id) {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Added")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(signIn.name != nil || added.contains(service.id))
    }

    private func connect(_ service: ConnectorService) {
        problem = nil
        Task { @MainActor in
            do {
                guard let fresh = try await signIn.run(service.id, store: store, session: webAuthenticationSession) else { return }
                list = fresh
                dismiss()
            } catch {
                problem = Problem(service: service.title,
                                  words: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }
}

/// A connector's icon: a plain symbol for what the service is for, never its logo.
private struct ConnectorIcon: View {
    let name: String

    var body: some View {
        Image(systemName: look.symbol)
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(look.color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }

    private var look: (symbol: String, color: Color) {
        switch name {
        case "airtable": return ("tablecells", .orange)
        case "clickup", "todoist": return ("checklist", .red)
        case "cloudflare": return ("cloud.fill", .orange)
        case "fireflies", "granola": return ("waveform", .purple)
        case "hugging_face": return ("cpu", .yellow)
        case "intercom": return ("bubble.left.and.bubble.right.fill", .blue)
        case "klaviyo": return ("megaphone.fill", .green)
        case "linear": return ("list.bullet.rectangle.fill", .indigo)
        case "notion": return ("doc.text.fill", .gray)
        case "sentry": return ("exclamationmark.triangle.fill", .purple)
        case "stripe": return ("creditcard.fill", .indigo)
        case "supabase": return ("cylinder.split.1x2.fill", .green)
        case "webflow", "wix": return ("globe", .blue)
        default: return ("puzzlepiece.extension.fill", .teal)
        }
    }
}

#if os(macOS)
/// A connector that isn't on the list: a name, the service's web address, and an access token
/// if the service gave you one. Without a token, Kip opens the service's sign-in page if it has
/// one.
private struct ConnectorAddressPage: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    /// Names already in use. Adding one again would replace it, so the form refuses.
    let taken: Set<String>
    let signIn: ConnectorSignIn
    let changed: (ConnectorList) -> Void
    let done: () -> Void

    @State private var name = ""
    @State private var address = ""
    @State private var token = ""
    @State private var saving = false
    @State private var problem: String?
    /// The name this form already saved, so a second try signs in instead of refusing the name.
    @State private var saved: String?

    private var cleanName: String? {
        Connector.name(from: name).flatMap { nameProblem(for: $0) == nil ? $0 : nil }
    }
    /// Why the typed name can't be used, if it can't.
    private var nameProblem: String? {
        Connector.name(from: name).flatMap(nameProblem(for:))
    }
    private func nameProblem(for clean: String) -> String? {
        if Connector.reservedNames.contains(clean) {
            return String(localized: "Kip already uses that name. Choose another.")
        }
        if taken.contains(clean), clean != saved {
            return String(localized: "You already have a connector with that name. Remove it first to replace it.")
        }
        return nil
    }
    private var ready: Bool { cleanName != nil && Connector.looksLikeAddress(address) && !saving }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name, prompt: Text("Shop"))
                    .autocorrectionDisabled()
                TextField("Web Address", text: $address, prompt: Text("https://example.com/mcp"))
                    .autocorrectionDisabled()
                SecureField("Access Token (Optional)", text: $token)
            } footer: {
                if let problem = problem ?? nameProblem {
                    Text(problem).foregroundStyle(.red)
                } else {
                    Text("Use the connector address the service gives you. If it has a sign-in page, Kip opens it. If it gave you an access token instead, paste it here. It stays on this Mac.")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Add by Web Address")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") { add() }
                    .disabled(!ready)
            }
        }
    }

    private func add() {
        guard let cleanName else { return }
        saving = true
        problem = nil
        let typedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { @MainActor in
            defer { saving = false }
            do {
                changed(try await store.saveConnector(name: cleanName, url: address, token: typedToken.isEmpty ? nil : typedToken))
                saved = cleanName
                if typedToken.isEmpty {
                    // It's added either way: closing the page leaves Sign In… in its row.
                    if let fresh = try await signIn.run(cleanName, store: store, session: webAuthenticationSession) {
                        changed(fresh)
                    } else if let fresh = try? await store.connectors() {
                        changed(fresh)
                    }
                }
                done()
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}
#endif

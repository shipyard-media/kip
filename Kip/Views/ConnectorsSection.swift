import KipKit
import SwiftUI

/// Online services Kip can use for you, like a shop or a notes app that offers a connector
/// (a remote MCP server). You add one on your Mac with its web address and, if the service
/// gives you one, an access token. The token stays on your Mac and is never shown again.
/// Kip asks you before each thing it does with a connector.
///
/// Leaves itself out when your Mac doesn't know about connectors yet.
struct ConnectorsSection: View {
    @Environment(ChatStore.self) private var store

    /// nil until loaded, and when your Mac can't say.
    @State private var connectors: [Connector]?
    @State private var adding = false
    @State private var working = false
    @State private var problem: String?
    @State private var removing: Connector?

    var body: some View {
        Group {
            if let connectors {
                Section {
                    if connectors.isEmpty {
                        Text("None yet")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(connectors) { connector in
                        row(for: connector)
                    }
                    if canChange {
                        Button("Add Connector…") { adding = true }
                            .disabled(working)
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
                    Text("Kip forgets this service and its access token on your Mac.")
                }
                .sheet(isPresented: $adding) {
                    AddConnectorSheet(taken: Set(connectors.map(\.name))) { name, url, token in
                        try await save(name: name, url: url, token: token)
                    }
                }
            }
        }
        .task(id: store.isConnected) {
            await load()
            if canChange, connectors != nil,
               DemoScreen(environment: ProcessInfo.processInfo.environment) == .addConnector {
                adding = true
            }
        }
    }

    /// Adding and removing happen on the Mac that runs the agent.
    private var canChange: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    @ViewBuilder
    private var footer: some View {
        if let problem {
            Text(problem).foregroundStyle(.red)
        } else if canChange {
            Text("Some services offer a connector so Kip can work with them for you. Kip asks you before each thing it does with one.")
        } else {
            Text("Add or remove connectors in Kip on your Mac. Kip asks you before each thing it does with one.")
        }
    }

    private func row(for connector: Connector) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "puzzlepiece.extension")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Color.teal, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(connector.title)
                Text(connector.host)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if canChange {
                Button("Remove", role: .destructive) { removing = connector }
                    .buttonStyle(.borderless)
                    .disabled(working)
                    .accessibilityLabel("Remove \(connector.name)")
            }
        }
    }

    @MainActor
    private func load() async {
        guard store.isConnected else {
            connectors = nil
            return
        }
        do {
            connectors = try await store.connectors()
            problem = nil
        } catch AgentError.needsUpdate {
            // A Mac too old for connectors: the section stays hidden.
            connectors = nil
        } catch AgentError.server(404, _) {
            connectors = nil
        } catch {
            // Anything else, like a dropped connection, keeps what was shown and says so.
            connectors = connectors ?? []
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    @MainActor
    private func save(name: String, url: String, token: String?) async throws {
        working = true
        defer { working = false }
        connectors = try await store.saveConnector(name: name, url: url, token: token)
        problem = nil
    }

    private func remove(_ connector: Connector) {
        working = true
        problem = nil
        Task { @MainActor in
            do {
                connectors = try await store.removeConnector(connector.name)
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }
}

/// The form for a new connector: a name, the service's web address, and an access token if
/// the service gave you one.
private struct AddConnectorSheet: View {
    @Environment(\.dismiss) private var dismiss
    /// Names already in use. Adding one again would replace it, so the form refuses.
    let taken: Set<String>
    let save: (String, String, String?) async throws -> Void

    @State private var name = ""
    @State private var address = ""
    @State private var token = ""
    @State private var saving = false
    @State private var problem: String?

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
        if taken.contains(clean) {
            return String(localized: "You already have a connector with that name. Remove it first to replace it.")
        }
        return nil
    }
    private var ready: Bool { cleanName != nil && Connector.looksLikeAddress(address) && !saving }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text("Shop"))
                        .autocorrectionDisabled()
                    TextField("Web Address", text: $address, prompt: Text("https://example.com/mcp"))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                    SecureField("Access Token (Optional)", text: $token)
                } footer: {
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    } else if let nameProblem {
                        Text(nameProblem).foregroundStyle(.red)
                    } else {
                        Text("Use the connector address the service gives you. If it gave you an access token, paste it here. It stays on your Mac.")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Add Connector")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add() }
                        .disabled(!ready)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 260)
        #endif
    }

    private func add() {
        guard let cleanName else { return }
        saving = true
        problem = nil
        let typedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { @MainActor in
            do {
                try await save(cleanName, address, typedToken.isEmpty ? nil : typedToken)
                dismiss()
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            saving = false
        }
    }
}

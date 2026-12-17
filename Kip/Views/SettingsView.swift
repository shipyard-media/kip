import KipKit
import SwiftUI

/// Where Kip finds your agent: its address and token, from the link `planloopd --pair` prints.
struct SettingsView: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss

    @State private var address = ""
    @State private var token = ""
    @State private var connecting = false
    @State private var problem: String?

    var body: some View {
        Form {
            if store.isSetUp, let current = store.address {
                Section {
                    LabeledContent("Agent", value: store.agent?.displayName ?? String(localized: "planloop"))
                    LabeledContent("Address", value: current.displayHost)
                    LabeledContent("Status") {
                        StatusText(connection: store.connection)
                    }
                } header: {
                    Text("Connected Agent")
                }

                Section {
                    Button("Disconnect", role: .destructive) {
                        store.disconnect()
                        navigator.selection = nil
                    }
                } footer: {
                    Text("Kip forgets the token. To stop every device from connecting, delete the remote-token file next to planloopd's socket and restart it.")
                }
            } else {
                Section {
                    PasteButton(payloadType: String.self) { strings in
                        guard let text = strings.first else { return }
                        Task { @MainActor in fill(from: text) }
                    }
                } header: {
                    Text("Pair with Your Agent")
                } footer: {
                    Text("On the Mac that runs your agent, set PLANLOOP_LISTEN, run `planloopd --pair`, and copy the kip:// link it prints.")
                }

                Section {
                    TextField("Address", text: $address, prompt: Text(verbatim: "studio.tail1234.ts.net"))
                        #if os(iOS)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    SecureField("Token", text: $token)
                } footer: {
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        connect()
                    } label: {
                        HStack {
                            Text("Connect")
                            if connecting {
                                Spacer()
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(connecting || AgentAddress.url(from: address) == nil || token.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        #if os(macOS)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        #else
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        #endif
        .onAppear(perform: takePairing)
        .onChange(of: navigator.pairing) { takePairing() }
    }

    private func takePairing() {
        guard let pairing = navigator.pairing else {
            if address.isEmpty, let last = AddressStore.shared.lastURL {
                address = last.replacingOccurrences(of: "http://", with: "")
            }
            return
        }
        navigator.pairing = nil
        address = pairing.displayHost
        token = pairing.token
        problem = nil
    }

    private func fill(from text: String) {
        if let pairing = AgentAddress(pairingLink: text) {
            address = pairing.displayHost
            token = pairing.token
            problem = nil
        } else {
            problem = String(localized: "That isn't a Kip pairing link. It starts with kip://pair.")
        }
    }

    private func connect() {
        guard let url = AgentAddress.url(from: address) else { return }
        connecting = true
        problem = nil
        Task {
            do {
                try await store.connect(to: AgentAddress(url: url, token: token.trimmingCharacters(in: .whitespacesAndNewlines)))
                token = ""
                #if os(iOS)
                dismiss()
                #endif
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            connecting = false
        }
    }
}

private struct StatusText: View {
    let connection: ChatStore.Connection

    var body: some View {
        switch connection {
        case .connected:
            Label("Connected", systemImage: "circle.fill")
                .labelStyle(StatusLabelStyle(dot: .green))
        case .connecting:
            Text("Connecting…").foregroundStyle(.secondary)
        case .offline(let why):
            Text(why).foregroundStyle(.secondary)
        case .notSetUp:
            Text("Not set up").foregroundStyle(.secondary)
        }
    }
}

/// A small colored dot before the text, the way Settings shows a status.
/// Only the dot is colored; the words stay in the secondary label color, which reads in light
/// and dark.
private struct StatusLabelStyle: LabelStyle {
    let dot: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
                .font(.system(size: 8))
                .foregroundStyle(dot)
            configuration.title
                .foregroundStyle(.secondary)
        }
    }
}

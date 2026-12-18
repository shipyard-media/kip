#if os(macOS)
import AppKit
import KipKit
import SwiftUI

/// Signs a coding agent in, on the Mac that runs it: paste an API key or a token, or sign in
/// with your account on the agent's own web page. Kip hands the key straight to this Mac's
/// agents. It isn't kept in Kip, shown again, or sent to your other devices.
struct SignInSheet: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let agent: CodingAgent
    /// Called when the sheet closes, so the list can show the new state.
    let done: () -> Void

    @State private var status: SignInStatus?
    @State private var methodID: String?
    @State private var value = ""
    @State private var working = false
    @State private var problem: String?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Sign In to \(agent.name)")
                .font(.title3.bold())
                .padding([.top, .horizontal], 20)
            form
        }
        .frame(width: 480)
        .frame(minHeight: 320)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .task { await load() }
        .task(id: status?.isWaiting ?? false) {
            // While an account sign-in waits on the web page, look again every few seconds.
            guard status?.isWaiting == true else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let fresh = try? await store.signInStatus(agent.id) else { continue }
                status = fresh
                if fresh.account?.state == .signedIn { message = "Signed in." }
                if !fresh.isWaiting { return }
            }
        }
        .onChange(of: methodID) { _, _ in
            value = ""
            problem = nil
            message = nil
        }
        .onDisappear {
            value = ""
            done()
        }
    }

    private var form: some View {
        Form {
            if let status {
                if status.methods.count > 1 {
                    Section {
                        Picker("Sign in with", selection: $methodID) {
                            ForEach(status.methods) { method in
                                Text(method.signedIn ? "\(method.title) (signed in)" : method.title)
                                    .tag(Optional(method.id))
                            }
                        }
                        .pickerStyle(.radioGroup)
                    }
                }
                if let method = selected {
                    Section {
                        details(for: method, account: status.account)
                    } header: {
                        Text(method.title)
                    } footer: {
                        footer
                    }
                }
            } else if problem == nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Checking how \(agent.name) is signed in…").foregroundStyle(.secondary)
                }
            } else {
                footer
            }
        }
        .formStyle(.grouped)
    }

    private var selected: SignInMethod? {
        status?.methods.first { $0.id == methodID } ?? status?.methods.first
    }

    @ViewBuilder
    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let problem {
                Text(problem).foregroundStyle(.red)
            } else if let message {
                Text(message)
            }
            Text("Your key stays on this Mac. Kip passes it to the coding agents here and never sends it to your other devices.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func details(for method: SignInMethod, account: AccountSignIn?) -> some View {
        if !method.help.isEmpty {
            Text(method.help)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        if method.signedIn {
            HStack {
                Label("Signed in", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Spacer()
                Button("Sign Out", role: .destructive) { signOut(method) }
                    .disabled(working)
            }
        }
        if method.takesValue {
            SecureField(method.kind == .token ? "Token" : "API key", text: $value,
                        prompt: Text(method.prefix.map { "\($0)…" } ?? ""))
                .onSubmit { save(method) }
                .accessibilityLabel(method.kind == .token ? "\(method.title) token" : method.title)
            HStack {
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button(method.signedIn ? "Replace" : "Save") { save(method) }
                    .disabled(working || value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } else {
            accountSteps(method, account: account)
        }
    }

    @ViewBuilder
    private func accountSteps(_ method: SignInMethod, account: AccountSignIn?) -> some View {
        switch account?.state {
        case .starting?:
            HStack {
                ProgressView().controlSize(.small)
                Text("Getting a sign-in code…").foregroundStyle(.secondary)
            }
        case .waiting?:
            if let code = account?.code {
                LabeledContent("Your code") {
                    HStack {
                        Text(code)
                            .font(.title3.monospaced().bold())
                            .textSelection(.enabled)
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(code, forType: .string)
                        }
                        .accessibilityLabel("Copy the code")
                    }
                }
            }
            HStack {
                Text("Open the page, sign in, and enter the code. Kip finishes on its own.")
                    .foregroundStyle(.secondary)
                Spacer()
                if let url = account?.url {
                    Button("Open Page") { openURL(url) }
                }
            }
            HStack {
                Spacer()
                Button("Cancel Sign-In") { signOut(method) }
            }
        default:
            if account?.state == .failed, let why = account?.problem {
                Text(why).foregroundStyle(.red)
            }
            if !method.signedIn {
                HStack {
                    Spacer()
                    if working { ProgressView().controlSize(.small) }
                    Button("Sign In…") { start(method) }
                        .disabled(working)
                }
            }
        }
    }

    // MARK: Actions

    private func load() async {
        do {
            let fresh = try await store.signInStatus(agent.id)
            status = fresh
            if methodID == nil {
                methodID = (fresh.methods.first { $0.signedIn } ?? fresh.methods.first)?.id
            }
        } catch {
            problem = words(for: error)
        }
    }

    private func save(_ method: SignInMethod) {
        let typed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !working else { return }
        working = true
        problem = nil
        message = nil
        Task {
            do {
                let change = try await store.signIn(agent.id, method: method.id, value: typed)
                value = ""
                message = change.warning ?? "Saved. \(agent.name) can use it now."
                if let fresh = change.status { status = fresh } else { await load() }
            } catch {
                problem = words(for: error)
            }
            working = false
        }
    }

    private func start(_ method: SignInMethod) {
        working = true
        problem = nil
        message = nil
        Task {
            do {
                status = try await store.startAccountSignIn(agent.id, method: method.id)
            } catch {
                problem = words(for: error)
            }
            working = false
        }
    }

    private func signOut(_ method: SignInMethod) {
        working = true
        problem = nil
        message = nil
        Task {
            do {
                let change = try await store.signOut(agent.id, method: method.id)
                message = change.note
                if let fresh = change.status { status = fresh } else { await load() }
            } catch {
                problem = words(for: error)
            }
            working = false
        }
    }

    private func words(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
#endif

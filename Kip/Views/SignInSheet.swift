#if os(macOS)
import AppKit
import KipKit
import SwiftUI

/// Signs a coding agent in, on the Mac that runs it: paste an API key or a token, or sign in
/// with your account or subscription in your browser. Kip hands the key straight to this Mac's
/// agents. It isn't kept in Kip, shown again, or sent to your other devices.
struct SignInSheet: View {
    @Environment(ChatStore.self) private var store
    @Environment(LocalServicesController.self) private var services: LocalServicesController?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let agent: CodingAgent
    var preferredMethod: String?
    /// The agent just turned its saved sign-in down, so this sheet mustn't call it good.
    var refused = false
    /// Opened for a plan in Settings › Models: its name ("Claude"), and only the plan's own
    /// sign-in, since keys have their own place there.
    var plan: String?
    var onSignedIn: (() -> Void)?
    /// Called when the sheet closes, so the list can show the new state.
    let done: () -> Void

    @State private var status: SignInStatus?
    @State private var methodID: String?
    @State private var value = ""
    @State private var authCode = ""
    @State private var working = false
    @State private var problem: String?
    @State private var message: String?
    @State private var policyNotLoaded = false
    @State private var lastOpenedURL: URL?
    @State private var didNotifySignedIn = false
    @State private var didCallDone = false
    @State private var activeBrowserMethodID: String?
    @State private var startedWhileSignedIn = false
    @State private var sawLoginUnderWay = false
    @State private var isDismissed = false
    @State private var actionTask: Task<Void, Never>?

    init(
        agent: CodingAgent,
        preferredMethod: String? = nil,
        refused: Bool = false,
        plan: String? = nil,
        onSignedIn: (() -> Void)? = nil,
        done: @escaping () -> Void = {}
    ) {
        self.agent = agent
        self.plan = plan
        self.preferredMethod = preferredMethod
        self.refused = refused
        self.onSignedIn = onSignedIn
        self.done = done
    }

    init(
        agentID: String,
        agentName: String? = nil,
        preferredMethod: String? = nil,
        refused: Bool = false,
        onSignedIn: (() -> Void)? = nil,
        done: @escaping () -> Void = {}
    ) {
        self.init(
            agent: CodingAgent(
                id: agentID,
                name: agentName ?? SubscriptionSignInRequirement.agentDisplayName(for: agentID)
            ),
            preferredMethod: preferredMethod,
            refused: refused,
            onSignedIn: onSignedIn,
            done: done
        )
    }

    /// What people know this by: the plan's name where it was opened for one.
    private var name: String { plan ?? agent.name }

    /// True while a subscription login this sheet started is still waiting in the browser.
    private var isWaitingOnSubscriptionLogin: Bool {
        guard status?.isWaiting == true, !didNotifySignedIn else { return false }
        let method = activeBrowserMethodID.flatMap { id in status?.methods.first { $0.id == id } }
            ?? status?.methods.first(where: \.isBrowserFlow)
        return method?.kind == .subscription
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Sign In to \(name)")
                .font(.title3.bold())
                .padding([.top, .horizontal], 20)
            form
        }
        .frame(width: 480)
        .frame(minHeight: 540)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                // Closing while a subscription login waits cancels it (?cancel_only=true).
                Button(isWaitingOnSubscriptionLogin ? "Cancel" : "Done") { dismiss() }
            }
        }
        .task { await load() }
        .task(id: status?.isWaiting ?? false) {
            // While an account or subscription sign-in waits in the browser, poll every 2s.
            guard status?.isWaiting == true else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, !isDismissed else { return }
                guard let fresh = try? await store.signInStatus(agent.id) else { continue }
                guard !Task.isCancelled, !isDismissed else { return }
                status = fresh
                if fresh.account?.isUnderWay == true { sawLoginUnderWay = true }
                openURLIfNew(from: fresh)
                let pollingMethod = activeBrowserMethodID.flatMap { id in
                    fresh.methods.first { $0.id == id }
                } ?? fresh.methods.first(where: \.isBrowserFlow)
                if let method = pollingMethod, isCompleted(fresh, for: method) {
                    await handleSignInCompleted()
                    return
                }
                if !fresh.isWaiting { return }
            }
        }
        .onChange(of: methodID) { _, _ in
            value = ""
            authCode = ""
            problem = nil
            message = nil
            policyNotLoaded = false
        }
        .onDisappear {
            isDismissed = true
            actionTask?.cancel()
            actionTask = nil
            value = ""
            authCode = ""
            if status?.isWaiting == true, !didNotifySignedIn {
                let resolvedCancelMethod = activeBrowserMethodID.flatMap { id in
                    status?.methods.first { $0.id == id }
                } ?? status?.methods.first(where: \.isBrowserFlow)
                if let cancelMethod = resolvedCancelMethod, cancelMethod.kind == .subscription {
                    let agentID = agent.id
                    Task { _ = try? await store.signOut(agentID, method: cancelMethod.id, cancelOnly: true) }
                }
            }
            notifyDoneOnce()
        }
    }

    private var form: some View {
        Form {
            if let status {
                if offered(status).count > 1 {
                    Section {
                        Picker("Sign in with", selection: $methodID) {
                            ForEach(offered(status)) { method in
                                Text(isMethodSignedIn(method, status: status) ? "\(method.title) (signed in)" : method.title)
                                    .tag(Optional(method.id))
                            }
                        }
                        .pickerStyle(.radioGroup)
                    }
                }
                if let method = selected {
                    Section {
                        details(for: method, account: status.account, status: status)
                    } header: {
                        Text(method.title)
                    } footer: {
                        footer(for: method)
                    }
                }
            } else if problem == nil {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Checking how \(name) is signed in…").foregroundStyle(.secondary)
                }
            } else {
                footer(for: nil)
            }
        }
        .formStyle(.grouped)
    }

    private var selected: SignInMethod? {
        guard let status else { return nil }
        let methods = offered(status)
        return methods.first { $0.id == methodID } ?? methods.first
    }

    /// Every way to sign in, or only the plan's own when this is about a plan.
    private func offered(_ status: SignInStatus) -> [SignInMethod] {
        guard plan != nil else { return status.methods }
        let own = status.methods.filter(\.isBrowserFlow)
        return own.isEmpty ? status.methods : own
    }

    @ViewBuilder
    private func footer(for method: SignInMethod?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let problem {
                Text(problem).foregroundStyle(.red)
                if policyNotLoaded, let services {
                    Button("Restart Services") {
                        restartServicesAndReload(services)
                    }
                    .disabled(working || services.status.isBusy)
                }
            } else if let message {
                Text(message)
            }
            if method?.isBrowserFlow == true {
                Text("Sign-in happens directly on \(name)’s page and stays on this Mac. Kip never sends your credentials to your other devices.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Your key stays on this Mac. Kip passes it to the coding agents here and never sends it to your other devices.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func details(for method: SignInMethod, account: AccountSignIn?, status: SignInStatus) -> some View {
        let signedIn = isMethodSignedIn(method, status: status)
        if !method.help.isEmpty {
            Text(method.help)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        } else if method.kind == .subscription {
            Text("Sign in with your \(name) subscription in your browser.")
                .foregroundStyle(.secondary)
        }
        if signedIn {
            HStack {
                if refused, method.kind == .subscription {
                    Label("Needs a new sign-in", systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                } else {
                    Label("Signed in", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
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
                Button(signedIn ? "Replace" : "Save") { save(method) }
                    .disabled(working || value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } else {
            accountSteps(method, account: account, signedIn: signedIn)
        }
    }

    @ViewBuilder
    private func accountSteps(_ method: SignInMethod, account: AccountSignIn?, signedIn: Bool) -> some View {
        if let account, account.isUnderWay {
            if account.url == nil && account.code == nil && !account.needsCode {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(method.kind == .subscription ? "Starting sign-in…" : "Getting a sign-in code…")
                        .foregroundStyle(.secondary)
                }
            }
            if let code = account.code {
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
            if let url = account.url {
                HStack {
                    Text(browserInstruction(for: account))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Page") { openURL(url) }
                }
            }
            if account.needsCode {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Paste authorization code", text: $authCode)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .onSubmit { submitCode(method) }
                        .accessibilityIdentifier("subscriptionAuthCodeField")
                    HStack {
                        Spacer()
                        if working { ProgressView().controlSize(.small) }
                        Button("Submit Code") { submitCode(method) }
                            .buttonStyle(.borderedProminent)
                            .disabled(working || authCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("submitSubscriptionCodeButton")
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel Sign-In") { cancelInFlight(method) }
                    .disabled(working)
            }
        } else {
            if account?.state == .failed, let why = account?.problem, !why.isEmpty {
                Text(AgentWords.signInError(why)).foregroundStyle(.red)
            }
            if !signedIn || method.kind == .subscription || onSignedIn != nil {
                HStack {
                    Spacer()
                    if working { ProgressView().controlSize(.small) }
                    Button(signedIn ? "Sign In Again…" : "Sign In…") { start(method) }
                        .disabled(working)
                        .accessibilityIdentifier("startSignInButton")
                }
            }
        }
    }

    private func browserInstruction(for account: AccountSignIn) -> String {
        if account.needsCode {
            return String(localized: "Sign in on the page that opened, then paste the code below.")
        }
        if account.code != nil {
            return String(localized: "Open the page, sign in, and enter the code. Kip finishes on its own.")
        }
        return String(localized: "Complete sign-in in your browser. Kip finishes on its own.")
    }

    // MARK: Completion & Method Helpers

    private func isMethodSignedIn(_ method: SignInMethod, status: SignInStatus) -> Bool {
        if method.signedIn { return true }
        if method.kind == .subscription { return status.subscriptionSignedIn == true }
        return false
    }

    private func isCompleted(_ fresh: SignInStatus, for method: SignInMethod) -> Bool {
        if fresh.account?.isUnderWay == true { return false }
        if fresh.account?.state == .signedIn { return true }
        if startedWhileSignedIn {
            // Re-auth: the old sign-in still reports signed in, so wait for this login to
            // finish. If exeat drops the finished login's account before a poll sees it,
            // a login that was under way and is no longer pending counts as done.
            return sawLoginUnderWay && fresh.account == nil && isMethodSignedIn(method, status: fresh)
        }
        if method.kind == .subscription {
            return fresh.subscriptionSignedIn == true
                || fresh.methods.first(where: { $0.id == method.id })?.signedIn == true
        }
        if method.kind == .account {
            return fresh.methods.first(where: { $0.id == method.id })?.signedIn == true
        }
        return false
    }

    private func openURLIfNew(from status: SignInStatus?) {
        guard !isDismissed, !Task.isCancelled else { return }
        guard ProcessInfo.processInfo.environment["KIP_DEMO"] != "1" else { return }
        guard let url = status?.account?.url, url != lastOpenedURL else { return }
        lastOpenedURL = url
        openURL(url)
    }

    @MainActor
    private func notifyDoneOnce() {
        guard !didCallDone else { return }
        didCallDone = true
        done()
    }

    @MainActor
    private func handleSignInCompleted() async {
        guard !didNotifySignedIn, !isDismissed, !Task.isCancelled else { return }
        didNotifySignedIn = true
        startedWhileSignedIn = false
        activeBrowserMethodID = nil
        message = String(localized: "Signed in.")
        if let onSignedIn {
            // Before anything slow: closing this sheet while the models load must not leave a
            // message that waited for this sign-in unsent. Whoever waits reloads the models.
            notifyDoneOnce()
            onSignedIn()
            dismiss()
            return
        }
        await store.refreshModels()
        guard !isDismissed, !Task.isCancelled else { return }
        notifyDoneOnce()
    }

    // MARK: Actions

    private func load() async {
        do {
            let fresh = try await store.signInStatus(agent.id)
            guard !Task.isCancelled, !isDismissed else { return }
            status = fresh
            if methodID == nil {
                if let preferred = preferredMethod, fresh.methods.contains(where: { $0.id == preferred }) {
                    methodID = preferred
                } else if fresh.isWaiting, let browser = fresh.methods.first(where: \.isBrowserFlow) {
                    methodID = browser.id
                } else {
                    methodID = (fresh.methods.first { isMethodSignedIn($0, status: fresh) }
                        ?? fresh.methods.first { $0.kind == .subscription }
                        ?? fresh.methods.first)?.id
                }
            }
            if fresh.isWaiting, activeBrowserMethodID == nil {
                let browser = fresh.methods.first(where: \.isBrowserFlow)
                activeBrowserMethodID = browser?.id
                if let browser, isMethodSignedIn(browser, status: fresh) {
                    startedWhileSignedIn = true
                }
            }
        } catch {
            guard !Task.isCancelled, !isDismissed else { return }
            applyError(error)
        }
    }

    private func save(_ method: SignInMethod) {
        let typed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !working else { return }
        working = true
        problem = nil
        message = nil
        policyNotLoaded = false
        actionTask?.cancel()
        actionTask = Task {
            do {
                let change = try await store.signIn(agent.id, method: method.id, value: typed)
                guard !Task.isCancelled, !isDismissed else { return }
                value = ""
                message = change.warning ?? "Saved. \(agent.name) can use it now."
                if let fresh = change.status { status = fresh } else { await load() }
                await store.refreshModels()
            } catch {
                guard !Task.isCancelled, !isDismissed else { return }
                applyError(error)
            }
            working = false
        }
    }

    private func start(_ method: SignInMethod) {
        working = true
        problem = nil
        message = nil
        policyNotLoaded = false
        lastOpenedURL = nil
        authCode = ""
        didNotifySignedIn = false
        startedWhileSignedIn = status.map { isMethodSignedIn(method, status: $0) } ?? false
        sawLoginUnderWay = false
        activeBrowserMethodID = method.id
        actionTask?.cancel()
        actionTask = Task {
            do {
                let fresh = try await store.startAccountSignIn(agent.id, method: method.id)
                guard !Task.isCancelled, !isDismissed else { return }
                status = fresh
                if fresh.account?.isUnderWay == true { sawLoginUnderWay = true }
                openURLIfNew(from: fresh)
                if isCompleted(fresh, for: method) {
                    await handleSignInCompleted()
                }
            } catch {
                guard !Task.isCancelled, !isDismissed else { return }
                activeBrowserMethodID = nil
                startedWhileSignedIn = false
                applyError(error)
            }
            working = false
        }
    }

    private func submitCode(_ method: SignInMethod) {
        let trimmed = authCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !working else { return }
        working = true
        problem = nil
        message = nil
        policyNotLoaded = false
        actionTask?.cancel()
        actionTask = Task {
            do {
                let fresh = try await store.submitSignInCode(agent.id, method: method.id, code: trimmed)
                guard !Task.isCancelled, !isDismissed else { return }
                status = fresh
                authCode = ""
                if fresh.account?.needsCode == true {
                    problem = String(localized: "That wasn't the whole code. Copy all of it and paste it again.")
                }
                if isCompleted(fresh, for: method) {
                    await handleSignInCompleted()
                }
            } catch {
                guard !Task.isCancelled, !isDismissed else { return }
                applyError(error, fromSubmitCode: true)
                if case AgentError.server(409, _) = error {
                    await load()
                }
            }
            working = false
        }
    }

    private func cancelInFlight(_ method: SignInMethod) {
        working = true
        problem = nil
        message = nil
        policyNotLoaded = false
        actionTask?.cancel()
        actionTask = Task {
            do {
                let change = try await store.signOut(agent.id, method: method.id, cancelOnly: true)
                guard !Task.isCancelled, !isDismissed else { return }
                activeBrowserMethodID = nil
                startedWhileSignedIn = false
                authCode = ""
                message = change.note ?? String(localized: "Sign-in cancelled.")
                if let fresh = change.status { status = fresh } else { await load() }
            } catch {
                guard !Task.isCancelled, !isDismissed else { return }
                applyError(error)
            }
            working = false
        }
    }

    private func signOut(_ method: SignInMethod) {
        working = true
        problem = nil
        message = nil
        policyNotLoaded = false
        actionTask?.cancel()
        actionTask = Task {
            do {
                let change = try await store.signOut(agent.id, method: method.id)
                guard !Task.isCancelled, !isDismissed else { return }
                activeBrowserMethodID = nil
                startedWhileSignedIn = false
                message = change.note
                if let fresh = change.status { status = fresh } else { await load() }
                await store.refreshModels()
            } catch {
                guard !Task.isCancelled, !isDismissed else { return }
                applyError(error)
            }
            working = false
        }
    }

    private func restartServicesAndReload(_ services: LocalServicesController) {
        working = true
        problem = nil
        policyNotLoaded = false
        actionTask?.cancel()
        actionTask = Task {
            await services.restart()
            guard !Task.isCancelled, !isDismissed else { return }
            await load()
            working = false
        }
    }

    private func applyError(_ error: Error, fromSubmitCode: Bool = false) {
        if case AgentError.server(409, let raw) = error,
           isPolicyNotLoaded409(raw, fromSubmitCode: fromSubmitCode) {
            policyNotLoaded = true
            problem = String(localized: "\(agent.name) isn’t loaded in your Mac’s background services yet. Try removing and re-adding the agent, or restart background services.")
            return
        }
        policyNotLoaded = false
        problem = words(for: error)
    }

    private func isPolicyNotLoaded409(_ message: String, fromSubmitCode: Bool) -> Bool {
        let lower = message.lowercased()
        if lower.contains("waiting for a code") || lower.contains("no subscription login") {
            return false
        }
        _ = fromSubmitCode
        // Only the specific "agent isn't in the loaded policy" 409 asks to restart services;
        // other 409s (e.g. a login already in progress) show their own message.
        return lower.contains("policy")
    }

    private func words(for error: Error) -> String {
        if case AgentError.server(_, let raw) = error { return AgentWords.signInError(raw) }
        return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
#endif

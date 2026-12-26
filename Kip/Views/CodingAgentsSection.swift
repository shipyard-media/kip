#if os(macOS)
import KipKit
import SwiftUI

/// On the Mac that runs your agent: the coding agents it can use. Add one with a click, keep
/// it up to date, or remove it. Anywhere else your Mac refuses, and this section doesn't show.
struct CodingAgentsSection: View {
    private struct SignInTarget: Identifiable {
        let agent: CodingAgent
        let preferredMethod: String?
        var id: String { agent.id }
    }

    @Environment(ChatStore.self) private var store
    @Environment(LocalServicesController.self) private var services: LocalServicesController?

    /// nil until loaded, and when this device may not manage them. Settings loads it with
    /// `load(from:)`, as it does the paired devices.
    @Binding var list: CodingAgentList?
    /// What each agent is doing right now, so its row says Adding, Updating or Removing.
    @State private var working: [String: CodingAgentRow.Action] = [:]
    @State private var problem: String?
    @State private var showingRecipe = false
    @State private var signingInTarget: SignInTarget?
    @State private var openedDemoSignIn = false
    /// An agent whose plan Kip may be answering with, waiting for a yes to remove it.
    @State private var removing: CodingAgent?

    var body: some View {
        if let list {
            Section {
                ForEach(list.sorted) { agent in
                    CodingAgentRow(agent: agent, busy: working[agent.id]) { action in
                        perform(action, on: agent)
                    }
                }
                DisclosureGroup("Advanced") {
                    Button("Add an Agent from a Recipe…") { showingRecipe = true }
                }
            } header: {
                Text("Coding Tools")
            } footer: {
                if let problem {
                    Text(problem).foregroundStyle(.red)
                } else {
                    Text("These write code when you ask Kip to build something. You don\u{2019}t need one to chat. Only the ones you add are downloaded and kept up to date. Removing one keeps its sign-in.")
                }
            }
            .task(id: list.isAdding) {
                // While something downloads, look again every few seconds.
                guard list.isAdding else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(3))
                    guard let fresh = await Self.load(from: store) else { return }
                    self.list = fresh
                    if !fresh.isAdding {
                        await services?.reloadExeatIfPoliciesChanged()
                        await store.refreshModels()
                        return
                    }
                }
            }
            .task {
                guard !openedDemoSignIn,
                      DemoScreen(environment: ProcessInfo.processInfo.environment) == .subscriptionSignIn,
                      let claude = list.agents.first(where: { $0.id == "claude" }) else { return }
                openedDemoSignIn = true
                signingInTarget = SignInTarget(agent: claude, preferredMethod: claude.preferredSignInMethodID)
            }
            .confirmationDialog(
                "Remove \(removing?.name ?? "")?",
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                presenting: removing
            ) { agent in
                Button("Remove", role: .destructive) { run(.remove, on: agent) }
                Button("Cancel", role: .cancel) {}
            } message: { agent in
                Text("Kip can\u{2019}t answer with your \(ModelPlan.plan(agent.id)?.name ?? agent.name) plan without it. Your sign-in is kept, and you can set it up again under Models.")
            }
            .sheet(isPresented: $showingRecipe) {
                RecipeSheet { refresh() }
                    .environment(store)
            }
            .sheet(item: $signingInTarget) { target in
                SignInSheet(agent: target.agent, preferredMethod: target.preferredMethod, done: {
                    refresh(andModels: true)
                })
                .environment(store)
            }
        } else {
            Section {
                Text("Coding tools are added with Kip on the Mac that runs them.")
                    .foregroundStyle(.secondary)
            } header: {
                Text("Coding Tools")
            }
        }
    }

    /// The agents on your Mac, or nil when this isn't the Mac (it refuses with
    /// `AgentError.notAllowed`) or it can't be reached.
    @MainActor
    static func load(from store: ChatStore) async -> CodingAgentList? {
        guard store.isConnected else { return nil }
        return try? await store.codingAgents()
    }

    private func perform(_ action: CodingAgentRow.Action, on agent: CodingAgent) {
        if action == .signIn {
            let preferred = (!agent.hasAnyAuth || agent.hasAPIKeyOnly) ? agent.preferredSignInMethodID : nil
            signingInTarget = SignInTarget(agent: agent, preferredMethod: preferred)
            return
        }
        if action == .remove, ModelPlan.plan(agent.id)?.state(agents: list, models: store.modelList) == .ready {
            removing = agent
            return
        }
        run(action, on: agent)
    }

    private func run(_ action: CodingAgentRow.Action, on agent: CodingAgent) {
        working[agent.id] = action
        problem = nil
        Task {
            do {
                switch action {
                case .add:
                    try await store.addCodingAgent(agent.id)
                    await services?.reloadExeatIfPoliciesChanged()
                case .update:
                    try await store.updateCodingAgent(agent.id)
                case .remove:
                    // A remove always ends, in Add or in a plain error (kip#210): the Mac's
                    // container tool can take a long time to delete an image, or never answer.
                    let services = services
                    let finished = try await Self.within(.seconds(60)) {
                        try await store.removeCodingAgent(agent.id)
                        await services?.reloadExeatIfPoliciesChanged()
                    }
                    if !finished {
                        problem = String(localized: "Removing \(agent.name) is taking longer than it should. Look again in a minute; if it\u{2019}s still there, try Remove again.")
                    }
                case .signIn:
                    break
                }
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working[agent.id] = nil
            refresh(andModels: true)
        }
    }

    /// Runs `work`, but stops waiting after `limit`: true when it finished in time, false when
    /// it's still going (it goes on by itself). An error from `work` is passed on.
    @MainActor
    private static func within(_ limit: Duration, _ work: @escaping @MainActor () async throws -> Void) async throws -> Bool {
        final class Once { var done = false }
        let once = Once()
        return try await withCheckedThrowingContinuation { (answer: CheckedContinuation<Bool, Error>) in
            func finish(_ result: Result<Bool, Error>) {
                guard !once.done else { return }
                once.done = true
                answer.resume(with: result)
            }
            Task { @MainActor in
                do { try await work(); finish(.success(true)) } catch { finish(.failure(error)) }
            }
            Task { @MainActor in
                try? await Task.sleep(for: limit)
                finish(.success(false))
            }
        }
    }

    private func refresh(andModels: Bool = false) {
        Task {
            if let fresh = await Self.load(from: store) { list = fresh }
            if andModels { await store.refreshModels() }
        }
    }
}

/// One agent: its name and what it is, and on the right what you can do with it.
struct CodingAgentRow: View {
    enum Action { case add, update, remove, signIn }

    let agent: CodingAgent
    /// What Kip is doing with this agent right now, if anything.
    let busy: Action?
    let act: (Action) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(agent.name)
                    if agent.isDefault {
                        Text("Default")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if !agent.summary.isEmpty {
                    Text(agent.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !agent.checked {
                    Label("Not checked", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if agent.state == .added {
                    if agent.subscriptionSignedIn == true {
                        Text("Subscription signed in")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if agent.hasAPIKeyOnly {
                        Text("API key set · Subscription not signed in")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if !agent.hasAnyAuth {
                        Text("Not signed in yet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if agent.state == .failed {
                    Text("Couldn't add \(agent.name). Check your internet connection and try again.")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .help(agent.problem ?? "")
                }
            }
            .accessibilityElement(children: .combine)
            Spacer()
            trailing
        }
    }

    private var busyWords: String {
        switch busy {
        case .remove: String(localized: "Removing…")
        case .update: String(localized: "Updating…")
        default: String(localized: "Adding…")
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if busy != nil || agent.state == .adding {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(busyWords).foregroundStyle(.secondary)
            }
        } else if agent.state == .added {
            HStack(spacing: 8) {
                if !agent.hasAnyAuth || agent.hasAPIKeyOnly {
                    Button("Sign In…") { act(.signIn) }
                        .accessibilityLabel("Sign in to \(agent.name)")
                }
                addedMenu
            }
        } else {
            Button(agent.state == .failed ? "Try Again" : "Add") { act(.add) }
                .accessibilityLabel("Add \(agent.name)")
        }
    }

    private var addedMenu: some View {
        Menu {
            Button(agent.hasAnyAuth ? "Sign-In Settings…" : "Sign In…") { act(.signIn) }
            Button("Update Now") { act(.update) }
            Button("Remove", role: .destructive) { act(.remove) }
        } label: {
            Text("Added")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("\(agent.name) options")
    }
}

/// Advanced: add an agent Kip doesn't list, from a recipe someone gave you. Nobody has checked
/// it, so Kip says so plainly and asks you to agree before adding it.
private struct RecipeSheet: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let done: () -> Void

    @State private var recipe = ""
    @State private var understood = false
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                TextEditor(text: $recipe)
                    .font(.body.monospaced())
                    .frame(minHeight: 180)
                    .accessibilityLabel("Recipe")
            } header: {
                Text("Add an Agent from a Recipe")
            } footer: {
                Text("Paste the recipe. It says how to install the agent and which model services it uses. It can't change what the agent is allowed to reach.")
            }
            Section {
                Toggle("I understand this agent hasn't been checked", isOn: $understood)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nobody has checked this agent. Downloading it runs its install steps on your Mac with internet access. Add it only if you trust where the recipe came from.")
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 460, minHeight: 420)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add", action: add)
                    .disabled(!understood || working || recipe.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func add() {
        working = true
        problem = nil
        Task {
            do {
                try await store.addUncheckedCodingAgent(recipe: recipe)
                done()
                dismiss()
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }
}
#endif

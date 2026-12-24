import KipKit
import SwiftUI

/// Settings › Models: how Kip answers. The default model, the plans it can answer with, and
/// the keys saved for model services. Everyone needs this page; coding tools have their own.
///
/// Everyone sees and signs in to their own plans, on any of their devices (kip#137). Keys are the
/// Mac owner's, and change only in Kip on the Mac: a key never crosses the network.
struct ModelsPage: View {
    @Environment(ChatStore.self) private var store
    @Binding var agents: CodingAgentList?

    var body: some View {
        Form {
            DefaultModelSection()
            #if os(macOS)
            if store.isMacOwner {
                ModelPlansSection(agents: $agents)
            } else if store.ownPlans?.isEmpty == false {
                OwnPlansSection()
            }
            #else
            if store.ownPlans?.isEmpty == false {
                OwnPlansSection(agents: agents)
            } else if store.isMacOwner {
                ModelPlansSection(agents: $agents)
            }
            #endif
            if store.isMacOwner { ModelKeysSection(agents: agents) }
        }
        .formStyle(.grouped)
        .task(id: store.isConnected) {
            guard store.isConnected else { return }
            await store.loadOwnPlans()
            // The notes on this page depend on who uses this Mac's Kip and on the search key.
            await store.loadFamily()
            await store.loadWebSearch()
        }
    }
}

/// The plans a person may already pay for, by the names they know them by.
struct ModelPlansSection: View {
    @Environment(ChatStore.self) private var store
    @Binding var agents: CodingAgentList?
    var firstLaunch = false
    #if os(macOS)
    @Environment(LocalServicesController.self) private var services: LocalServicesController?
    @State private var signingIn: ModelPlan?
    /// Sign In was chosen before the Mac had what the plan needs. It opens once that's here.
    @State private var waiting: ModelPlan?
    @State private var justReady: ModelPlan?
    @State private var problem: String?
    #endif

    var body: some View {
        Section {
            ForEach(ModelPlan.all) { plan in
                let state = plan.state(agents: agents, models: store.modelList)
                if plan.canBeOffered || state == .ready || state == .needsSetUp {
                    row(plan, state: state)
                }
            }
            #if os(macOS)
            if let justReady, justReady.state(agents: agents, models: store.modelList) == .ready {
                AnswerWithRow(name: justReady.name, models: store.modelList.models(fromPlan: justReady.id))
            }
            #endif
        } header: {
            Text("Your Plans")
        } footer: {
            #if os(macOS)
            if let problem {
                Text(problem).foregroundStyle(.red)
            } else {
                Text(note)
            }
            #else
            VStack(alignment: .leading, spacing: 6) {
                Text(note)
                Text("Sign in to a plan with Kip on your Mac.")
            }
            #endif
        }
        #if os(macOS)
        .task(id: waiting) { await getReady() }
        .task(id: waiting == nil && agents?.isAdding == true) {
            // Something started earlier is still downloading: look again every few seconds.
            guard waiting == nil, agents?.isAdding == true else { return }
            while !Task.isCancelled, agents?.isAdding == true {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                if let fresh = try? await store.codingAgents() { agents = fresh }
            }
            await services?.reloadExeatIfPoliciesChanged()
            await store.refreshModels()
        }
        .sheet(item: $signingIn) { plan in
            SignInSheet(
                agent: CodingAgent(id: plan.id, name: SubscriptionSignInRequirement.agentDisplayName(for: plan.id)),
                preferredMethod: SubscriptionSignInRequirement.preferredMethodID(for: plan.id),
                plan: plan.name,
                done: {
                    Task {
                        await reload()
                        justReady = plan
                    }
                }
            )
            .environment(store)
        }
        #endif
    }

    private var note: String {
        firstLaunch ? PlansAndKeys.beforeAPlan : store.plansAndKeys(agents: agents).plansNote
    }

    private func row(_ plan: ModelPlan, state: ModelPlan.State) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.name)
                Text(plan.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            #if os(macOS)
            trailing(plan, state: state)
            #else
            Text(words(state))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            #endif
        }
    }

    private func words(_ state: ModelPlan.State) -> LocalizedStringKey {
        switch state {
        case .ready: "Ready"
        case .gettingReady: "Getting ready…"
        case .notSignedIn: "Not signed in"
        case .needsSetUp: "Needs setting up"
        case .failed: "Couldn\u{2019}t get ready"
        }
    }

    #if os(macOS)
    @ViewBuilder
    private func trailing(_ plan: ModelPlan, state: ModelPlan.State) -> some View {
        if waiting == plan || state == .gettingReady {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Getting ready…").foregroundStyle(.secondary)
            }
            .help("Kip is downloading what this plan needs. You can close this window.")
        } else {
            switch state {
            case .ready:
                Menu {
                    Button("Sign-In Settings…") { signingIn = plan }
                } label: {
                    Text("Signed In")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("\(plan.name) options")
            case .notSignedIn:
                Button("Sign In…") { choose(plan) }
                    .accessibilityLabel("Sign in to \(plan.name)")
                    .accessibilityIdentifier("plan-\(plan.id)")
                    .disabled(waiting != nil || agents == nil)
            case .needsSetUp:
                Button("Set Up") { choose(plan) }
                    .accessibilityLabel("Set up \(plan.name)")
                    .disabled(waiting != nil)
            case .failed:
                Button("Try Again") { choose(plan) }
                    .accessibilityLabel("Try \(plan.name) again")
                    .disabled(waiting != nil)
            case .gettingReady:
                EmptyView()
            }
        }
    }

    private func choose(_ plan: ModelPlan) {
        problem = nil
        justReady = nil
        if agents?.agents.first(where: { $0.id == plan.id })?.state == .added {
            signingIn = plan
        } else {
            waiting = plan
        }
    }

    /// Gets what a plan needs onto the Mac, then opens its sign-in.
    private func getReady() async {
        guard let plan = waiting else { return }
        defer { if waiting == plan { waiting = nil } }
        do {
            if agents?.agents.first(where: { $0.id == plan.id })?.state != .adding {
                try await store.addCodingAgent(plan.id)
            }
            var misses = 0
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(3))
                guard let fresh = try? await store.codingAgents() else {
                    // The workspace may be busy for a moment; a Mac that stays silent isn't.
                    misses += 1
                    if misses >= 10 { throw AgentError.notConnected }
                    continue
                }
                misses = 0
                agents = fresh
                switch fresh.agents.first(where: { $0.id == plan.id })?.state {
                case .added:
                    await services?.reloadExeatIfPoliciesChanged()
                    await reload()
                    guard !Task.isCancelled else { return }
                    if plan.state(agents: agents, models: store.modelList) == .ready {
                        justReady = plan
                    } else {
                        signingIn = plan
                    }
                    return
                case .adding:
                    continue
                default:
                    problem = String(localized: "Kip couldn\u{2019}t get \(plan.name) ready. Check your internet connection and try again.")
                    return
                }
            }
        } catch is CancellationError {
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func reload() async {
        if let fresh = try? await store.codingAgents() { agents = fresh }
        await store.refreshModels()
    }
    #endif
}

/// The keys saved for model services, in one closed row: one person with a plan never needs to
/// look inside (kip#202). OpenRouter comes first. No coding tool is involved, and a key is never
/// shown again.
struct ModelKeysSection: View {
    @Environment(ChatStore.self) private var store
    var agents: CodingAgentList?
    var firstLaunch = false
    @State private var isOpen = false
    #if os(macOS)
    @State private var editing: ModelKey?
    /// Choosing which other service to add a key for.
    @State private var addingAnother = false
    @State private var removing: ModelKey?
    @State private var problem: String?
    @State private var note: String?
    #endif

    var body: some View {
        // nil when the Mac's Kip is older than this and doesn't know keys on their own.
        if let keys = store.modelKeys {
            let saved = keys.filter(\.saved)
            Section {
                DisclosureGroup(isExpanded: $isOpen) {
                    if firstLaunch || saved.isEmpty {
                        ForEach(keys) { row($0) }
                    } else {
                        ForEach(saved) { row($0) }
                        #if os(macOS)
                        if saved.count < keys.count {
                            Button("Add Another Key…") { addAnother() }
                                .buttonStyle(.borderless)
                        }
                        #endif
                    }
                } label: {
                    LabeledContent {
                        if !firstLaunch, let status = store.plansAndKeys(agents: agents).keysStatus {
                            Text(status)
                        }
                    } label: {
                        Text(firstLaunch ? "Use an API Key Instead" : "API Keys")
                    }
                    #if os(macOS)
                    // The whole row opens it, not only the arrow. On iPhone it does already.
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation { isOpen.toggle() } }
                    #endif
                }
                .accessibilityIdentifier("apiKeys")
            } footer: {
                #if os(macOS)
                VStack(alignment: .leading, spacing: 6) {
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    } else if let note {
                        Text(note)
                    }
                    if !firstLaunch {
                        Text(store.plansAndKeys(agents: agents).keysNote(onThisMac: true))
                    } else if isOpen {
                        Text("With a key you pay the service for what you use. OpenRouter reaches models from many makers with one key. Keys stay on this Mac.")
                    }
                }
                #else
                VStack(alignment: .leading, spacing: 6) {
                    Text(store.plansAndKeys(agents: agents).keysNote(onThisMac: false))
                    Text("Add a key with Kip on your Mac, so it never leaves it.")
                }
                #endif
            }
            // A key its service turned down needs a look, so the row doesn't hide it.
            .onChange(of: saved.contains { !$0.usable }, initial: true) { _, refused in
                if refused { isOpen = true }
            }
            #if os(macOS)
            .sheet(isPresented: $addingAnother) {
                let others = keys.filter { !$0.saved }
                if let first = others.first {
                    ModelKeySheet(key: first, choices: others)
                        .environment(store)
                }
            }
            .sheet(item: $editing) { key in
                ModelKeySheet(key: key)
                    .environment(store)
            }
            .confirmationDialog(
                "Remove the \(removing?.title ?? "") key?",
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                presenting: removing
            ) { key in
                Button("Remove", role: .destructive) { remove(key) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Conversations that use its models stop working until you add a key again. So does any coding tool that uses it.")
            }
            #endif
        }
    }

    private func row(_ key: ModelKey) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(key.title)
                if key.id == "openrouter" {
                    Text("Many makers\u{2019} models, one key")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if key.saved, !key.usable {
                    Label("\(key.title) didn\u{2019}t accept this key", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer()
            #if os(macOS)
            if key.saved {
                Menu {
                    Button("Replace…") { edit(key) }
                    Button("Remove…", role: .destructive) { removing = key }
                } label: {
                    Text("Saved")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("\(key.title) key options")
            } else {
                Button("Add…") { edit(key) }
                    .accessibilityLabel("Add \(key.title) key")
                    .accessibilityIdentifier("addKey-\(key.id)")
            }
            #else
            Text(key.saved ? "Saved" : "Not set")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            #endif
        }
    }

    #if os(macOS)
    private func addAnother() {
        problem = nil
        note = nil
        addingAnother = true
    }

    private func edit(_ key: ModelKey) {
        problem = nil
        note = nil
        editing = key
    }

    private func remove(_ key: ModelKey) {
        problem = nil
        note = nil
        Task {
            do {
                note = try await store.removeModelKey(key.id).note
            } catch {
                problem = ModelKeySheet.words(for: error)
            }
        }
    }
    #endif
}

#if os(macOS)
/// Pastes one service's key, then offers the models it brings, or says that Kip can search.
struct ModelKeySheet: View {
    @Environment(ChatStore.self) private var store
    @Environment(LocalServicesController.self) private var services: LocalServicesController?
    @Environment(DoctorController.self) private var doctor: DoctorController?
    @Environment(\.dismiss) private var dismiss

    /// The services to choose between, when it wasn't settled before the window opened.
    private let choices: [ModelKey]
    /// For someone in the family: your own Kip keeps its model, so the window asks nothing more
    /// once the key is saved.
    private let forFamily: Bool
    @State private var key: ModelKey

    init(key: ModelKey, choices: [ModelKey] = [], forFamily: Bool = false) {
        self.choices = choices
        self.forFamily = forFamily
        _key = State(initialValue: key)
    }

    @State private var value = ""
    @State private var working = false
    @State private var saved = false
    @State private var warning: String?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(key.title) Key")
                .font(.title3.bold())
                .padding([.top, .horizontal], 20)
            Form {
                if saved {
                    Section {
                        Label("Saved", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        if working {
                            HStack {
                                ProgressView().controlSize(.small)
                                if key.usedFor == .search {
                                    Text("Turning on web search…").foregroundStyle(.secondary)
                                } else {
                                    Text("Getting its models…").foregroundStyle(.secondary)
                                }
                            }
                        } else if key.usedFor == .search {
                            Text("Kip can look things up with \(key.title) from your next message on.")
                                .foregroundStyle(.secondary)
                        } else if !forFamily {
                            AnswerWithRow(name: key.title, models: store.modelList.models(fromKey: key.id))
                        }
                    } footer: {
                        if let warning { Text(warning) }
                    }
                } else {
                    Section {
                        if choices.count > 1 {
                            Picker("Service", selection: $key) {
                                ForEach(choices) { Text($0.title).tag($0) }
                            }
                            .disabled(working)
                            .accessibilityIdentifier("keyService")
                        }
                        if !key.help.isEmpty {
                            Text(key.help)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        SecureField("API key", text: $value, prompt: Text(key.prefix.map { "\($0)…" } ?? ""))
                            .onSubmit(save)
                            .accessibilityIdentifier("modelKeyField")
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            if let problem { Text(problem).foregroundStyle(.red) }
                            Text("Your key stays on this Mac and isn\u{2019}t shown again. \(key.title) charges you for what you use.")
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 440)
        .frame(minHeight: 260)
        .toolbar {
            if saved {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            } else {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(working || trimmed.isEmpty)
                }
            }
        }
        .onDisappear { value = "" }
    }

    private var trimmed: String { value.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard !trimmed.isEmpty, !working else { return }
        working = true
        problem = nil
        let typed = trimmed
        Task {
            do {
                warning = try await store.saveModelKey(key.id, value: typed).warning
                value = ""
                saved = true
                // A Mac set up by an earlier Kip may turn some of its models down.
                if key.usedFor == .search {
                    await doctor?.allowWebSearch()
                } else {
                    await doctor?.allowNewModels()
                    // Straight back to the name field, unless there is something to read.
                    if forFamily, warning == nil { dismiss() }
                }
            } catch {
                problem = Self.words(for: error)
            }
            working = false
        }
    }

    static func words(for error: Error) -> String {
        if case AgentError.server(_, let raw) = error { return AgentWords.signInError(raw) }
        return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

/// After a plan or a key is ready: what Kip answers with now, and a way to pick one of the new
/// models. Kip never switches by itself, since a key is paid per use.
struct AnswerWithRow: View {
    @Environment(ChatStore.self) private var store
    let name: String
    let models: [AgentModel]

    var body: some View {
        if models.isEmpty {
            Text("\(name) is ready. Its models show under Default Model in a moment.")
                .foregroundStyle(.secondary)
        } else {
            LabeledContent {
                ModelPickerButton(models: models, selectedAlias: store.defaultModel?.alias, id: "answerWithPickerButton") { alias in
                    if let alias { Task { await store.setDefaultModel(alias) } }
                } label: {
                    HStack(spacing: 4) {
                        Text(chosen?.displayName ?? String(localized: "Choose a Model"))
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                }
            } label: {
                if chosen == nil {
                    Text("\(name) is ready. Which model should Kip answer with?")
                } else {
                    Text("Kip answers with")
                }
            }
        }
    }

    /// The default model, when it's one of these.
    private var chosen: AgentModel? {
        models.first { $0.alias == store.defaultModel?.alias }
    }
}
#endif

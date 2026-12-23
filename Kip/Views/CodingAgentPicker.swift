#if os(macOS)
import KipKit
import SwiftUI

/// The first time Kip connects to the Mac that runs your agent: pick the coding agents you
/// want. The default, Claude Code, is ticked, so one click on Add gets you going. Only the ones you pick are
/// downloaded and kept up to date; Settings has the same list for later.
struct CodingAgentPicker: View {
    private struct SignInTarget: Identifiable {
        let agent: CodingAgent
        let preferredMethod: String?
        var id: String { agent.id }
    }

    @Environment(ChatStore.self) private var store
    @Environment(LocalServicesController.self) private var services: LocalServicesController?
    @Environment(\.dismiss) private var dismiss

    @State var list: CodingAgentList
    @State private var picked: Set<String>
    @State private var started = false
    @State private var problem: String?
    @State private var signingInTarget: SignInTarget?

    /// Set once you've added agents or chosen Not Now, so the list doesn't come back.
    static let shownKey = "codingAgentPickerShown"

    init(list: CodingAgentList) {
        _list = State(initialValue: list)
        _picked = State(initialValue: Set(list.agents.filter(\.startsPicked).map(\.id)))
    }

    /// Whether to show it: never shown before, and your Mac let this device list the agents
    /// (so this is the Mac itself).
    static var shouldShow: Bool { !UserDefaults.standard.bool(forKey: shownKey) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Choose Your Coding Agents")
                    .font(.title2.bold())
                Text("These do the coding when you ask Kip to change a project. Pick the ones you want; you can change this later in Settings.")
                    .foregroundStyle(.secondary)
            }
            // The whole list when it fits; otherwise it scrolls, with the scroll bar showing.
            ViewThatFits(in: .vertical) {
                rows
                ScrollView {
                    rows
                }
                .scrollIndicators(.visible)
            }
            .frame(maxHeight: 420)
            .background(.background, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
            if let problem {
                Text(problem).foregroundStyle(.red)
            } else if started {
                Text(list.isAdding
                     ? "Downloading. You can close this; Kip keeps going in the background."
                     : "Sign each agent in before its first task. You can also do this later in Settings.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                if !started {
                    Button("Not Now") { finish() }
                }
                Spacer()
                if started {
                    Button("Done") { finish() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Add") { add() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(toAdd.isEmpty)
                }
            }
        }
        .padding(24)
        .frame(width: 500)
        .sheet(item: $signingInTarget) { target in
            SignInSheet(agent: target.agent, preferredMethod: target.preferredMethod, done: {
                Task {
                    if let fresh = try? await store.codingAgents() { list = fresh }
                    await store.refreshModels()
                }
            })
            .environment(store)
        }
        .task(id: started && list.isAdding) {
            guard started, list.isAdding else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let fresh = try? await store.codingAgents() else { return }
                list = fresh
                if !fresh.isAdding {
                    await services?.reloadExeatIfPoliciesChanged()
                    await store.refreshModels()
                    return
                }
            }
        }
    }

    private var shown: [CodingAgent] {
        list.sorted.filter { $0.kind == .builtIn || $0.checked }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(shown) { agent in
                row(agent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                if agent.id != shown.last?.id {
                    Divider().padding(.leading, 12)
                }
            }
        }
    }

    private var toAdd: [CodingAgent] {
        list.agents.filter { picked.contains($0.id) && !$0.added && $0.state != .adding }
    }

    @ViewBuilder
    private func row(_ agent: CodingAgent) -> some View {
        let on = Binding(
            get: { picked.contains(agent.id) },
            set: { if $0 { picked.insert(agent.id) } else { picked.remove(agent.id) } }
        )
        HStack(alignment: .firstTextBaseline) {
            Toggle(isOn: on) {
                VStack(alignment: .leading, spacing: 2) {
                    // The same tag Settings shows on the agent that runs when you name none.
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
                }
            }
            .toggleStyle(.checkbox)
            .disabled(started || agent.added)
            // Read as one checkbox named for the agent, with its description after.
            .accessibilityLabel(agent.isDefault ? Text("\(agent.name), Default") : Text(agent.name))
            .accessibilityHint(Text(agent.summary))
            .accessibilityAddTraits(.isToggle)
            .accessibilityIdentifier("coding-agent-\(agent.id)")
            Spacer()
            if started, picked.contains(agent.id) || agent.added, agent.state != .failed {
                if agent.subscriptionSignedIn == true {
                    Text("Signed In")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if agent.hasAPIKeyOnly {
                    Text("API Key Set")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Sign In…") {
                        signingInTarget = SignInTarget(agent: agent, preferredMethod: agent.preferredSignInMethodID)
                    }
                    .accessibilityLabel("Sign in to \(agent.name)")
                } else if agent.hasAnyAuth {
                    Text("Signed In")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Button("Sign In…") {
                        signingInTarget = SignInTarget(agent: agent, preferredMethod: agent.preferredSignInMethodID)
                    }
                    .accessibilityLabel("Sign in to \(agent.name)")
                }
            }
            switch agent.state {
            case .adding:
                ProgressView().controlSize(.small)
            case .added:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Added")
            case .failed:
                Text("Couldn't add").font(.caption).foregroundStyle(.red)
            case .notAdded:
                EmptyView()
            }
        }
    }

    private func add() {
        started = true
        problem = nil
        let ids = toAdd.map(\.id)
        Task {
            for id in ids {
                do {
                    try await store.addCodingAgent(id)
                } catch {
                    problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
            if let fresh = try? await store.codingAgents() { list = fresh }
            await services?.reloadExeatIfPoliciesChanged()
            await store.refreshModels()
        }
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: Self.shownKey)
        dismiss()
    }
}
#endif

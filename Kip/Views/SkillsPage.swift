import KipKit
import SwiftUI

/// What Kip knows how to do well: the skills that come with it and the ones you asked it to
/// save, each with a switch. One you saved can be removed, and one of Kip's that you changed
/// can go back to the original. Any paired device may do all of it.
struct SkillsPage: View {
    @Environment(ChatStore.self) private var store

    /// nil until loaded.
    @State private var list: SkillList?
    @State private var working = false
    @State private var problem: String?
    @State private var removing: KipSkill?

    var body: some View {
        Form {
            if let list {
                fromKip(list)
                yours(list)
            } else {
                Section {
                    if !store.isConnected {
                        Text("Your Mac can\u{2019}t be reached right now, so its skills can\u{2019}t be shown.")
                            .foregroundStyle(.secondary)
                    } else if !store.canListSkills {
                        Text("Update Kip on your Mac to see its skills.")
                            .foregroundStyle(.secondary)
                    } else if let problem {
                        Text(problem).foregroundStyle(.red)
                    } else {
                        ProgressView()
                    }
                }
            }
        }
        .formStyle(.grouped)
        #if os(iOS)
        .navigationTitle("Skills")
        #endif
        .task(id: store.isConnected && store.canListSkills) { await load() }
        .confirmationDialog(
            question,
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { skill in
            Button(skill.source == .changed ? "Use Original" : "Remove", role: .destructive) { remove(skill) }
            Button("Cancel", role: .cancel) {}
        } message: { skill in
            if skill.source == .changed {
                Text("Your changes to this skill are removed.")
            } else {
                Text("Kip forgets how to do this your way. You can save it again anytime.")
            }
        }
    }

    private func fromKip(_ list: SkillList) -> some View {
        Section {
            ForEach(list.fromKip) { row(for: $0) }
        } header: {
            Text("Come with Kip")
        } footer: {
            if let problem {
                Text(problem).foregroundStyle(.red)
            } else {
                Text("Kip uses a skill by itself when what you ask fits. One that\u{2019}s off isn\u{2019}t used.")
            }
        }
    }

    private func yours(_ list: SkillList) -> some View {
        Section {
            if list.isMissingYours {
                Text("The skills you saved can\u{2019}t be shown right now.")
                    .foregroundStyle(.secondary)
            } else if list.yours.isEmpty {
                Text("None yet")
                    .foregroundStyle(.secondary)
            }
            ForEach(list.yours) { row(for: $0) }
        } header: {
            Text("Saved by You")
        } footer: {
            Text("Tell Kip how you like something done, then say \u{201C}save this as a skill.\u{201D}")
        }
    }

    private var question: Text {
        guard let removing else { return Text(verbatim: "") }
        return removing.source == .changed
            ? Text("Go back to the original \u{201C}\(removing.title)\u{201D}?")
            : Text("Remove \u{201C}\(removing.title)\u{201D}?")
    }

    private func row(for skill: KipSkill) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { skill.isOn }, set: { turn(skill, on: $0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(skill.title)
                    if !skill.summary.isEmpty {
                        Text(skill.summary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .disabled(working)
            switch skill.source {
            case .builtIn:
                EmptyView()
            case .changed:
                HStack {
                    Text("Changed by you")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Use Original\u{2026}") { removing = skill }
                        .buttonStyle(.borderless)
                        .font(.footnote)
                        .disabled(working)
                        .accessibilityLabel("Use Original \(skill.title)")
                }
            case .yours:
                Button("Remove\u{2026}", role: .destructive) { removing = skill }
                    .buttonStyle(.borderless)
                    .font(.footnote)
                    .disabled(working)
                    .accessibilityLabel("Remove \(skill.title)")
            }
        }
    }

    @MainActor
    private func load() async {
        guard store.isConnected, store.canListSkills else {
            list = nil
            problem = nil
            return
        }
        do {
            list = try await store.skills()
            problem = nil
        } catch is CancellationError {
            return
        } catch {
            problem = Self.words(error)
        }
    }

    private func turn(_ skill: KipSkill, on: Bool) {
        let before = list
        // The switch moves at once, and goes back if your Mac says no.
        list = list?.turning(skill.name, on: on)
        change(or: before) { try await store.setSkill(skill.name, on: on) }
    }

    private func remove(_ skill: KipSkill) {
        change(or: list) { try await store.removeSkill(skill.name) }
    }

    private func change(or before: SkillList?, _ ask: @escaping @MainActor () async throws -> SkillList) {
        working = true
        problem = nil
        Task { @MainActor in
            do {
                list = try await ask()
            } catch {
                list = before
                problem = Self.words(error)
            }
            working = false
        }
    }

    private static func words(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

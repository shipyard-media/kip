#if os(macOS)
import KipKit
import SwiftUI

/// On the Mac's owner's Kip: the people who use this Mac's Kip, each in a space of their own.
/// Their conversations, memory, files, reminders and devices are theirs alone; you can add
/// someone, show a code for another of their devices, or remove them.
///
/// Nobody else can use your plan, since its rules allow only you: your family answers with a
/// model behind a key, which you pay for (kip#202).
struct FamilySection: View {
    @Environment(ChatStore.self) private var store
    @Environment(PrivateNetworkController.self) private var network
    @Environment(LocalServicesController.self) private var services

    /// For the names of the plans you're signed in to.
    var agents: CodingAgentList?

    @State private var adding = false
    @State private var newName = ""
    /// The model picked for the person being added; nil for the one your Mac suggests.
    @State private var newAlias: String?
    @State private var needsKey = false
    @State private var addingKey = false
    /// Add Someone… led to the key window, so the name field comes next.
    @State private var addsSomeoneNext = false
    @State private var working = false
    @State private var problem: String?
    /// The code to show for someone's next device.
    @State private var invite: FamilyInvite?
    @State private var removing: KipPerson?

    var body: some View {
        Section {
            ForEach(store.family.members) { person in
                HStack {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(person.name ?? "")
                            model(of: person)
                        }
                    } icon: {
                        Image(systemName: "person.crop.circle")
                    }
                    Spacer()
                    if person.model?.canChat == false {
                        Button("Add a Key…") { addingKey = true }
                            .disabled(working || store.modelKeys == nil)
                    } else {
                        Button("Show Code") { showCode(for: person) }
                            .buttonStyle(.borderless)
                            .disabled(working)
                            .accessibilityLabel("Show a code for \(person.name ?? "")")
                    }
                    Button("Remove", role: .destructive) { removing = person }
                        .buttonStyle(.borderless)
                        .disabled(working)
                        .accessibilityLabel("Remove \(person.name ?? "")")
                }
            }
            // When Kip runs in a Mac login of its own, you use it from your own login too: that
            // Kip joins as you, and can change everything this one can.
            if !services.joinedAnotherLogin {
                HStack {
                    Label("Your Own Mac Login", systemImage: "person.crop.square")
                    Spacer()
                    Button("Show Code", action: showOwnLoginCode)
                        .buttonStyle(.borderless)
                        .disabled(working)
                        .accessibilityLabel("Show a code for Kip in your own Mac login")
                }
            }
            if adding {
                HStack {
                    TextField("Name", text: $newName)
                        .onSubmit(add)
                    Button("Add", action: add)
                        .disabled(working || newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Cancel") { stopAdding() }
                        .disabled(working)
                }
                if !familyModels.isEmpty {
                    LabeledContent {
                        picker(familyModels, selected: chosenModel?.alias) { newAlias = $0 }
                    } label: {
                        if typedName.isEmpty {
                            Text("Their Kip Answers With")
                        } else {
                            Text("\(typedName)\u{2019}s Kip Answers With")
                        }
                    }
                }
            } else {
                Button("Add Someone…", action: startAdding)
                    .disabled(working)
            }
        } header: {
            Text("Family")
        } footer: {
            if let problem {
                Text(problem).foregroundStyle(.red)
            } else {
                Text(note)
            }
        }
        .task(id: store.isConnected) { await load() }
        .alert("Your Family Needs an API Key", isPresented: $needsKey) {
            Button("Add a Key…") {
                addsSomeoneNext = true
                Task {
                    // The alert has to be gone before another window can open.
                    try? await Task.sleep(for: .milliseconds(350))
                    addingKey = true
                }
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(plansAndKeys.familyNeedsAKey)
        }
        .sheet(isPresented: $addingKey, onDismiss: keyWindowClosed) {
            let services = store.modelKeys ?? []
            if let first = services.first {
                ModelKeySheet(key: first, choices: services, forFamily: true)
                    .environment(store)
            }
        }
        .sheet(item: $invite) { invite in
            FamilyCodeSheet(invite: invite) { self.invite = nil }
                .environment(network)
        }
        .confirmationDialog(
            "Remove \(removing?.name ?? "")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { person in
            Button("Remove", role: .destructive) { remove(person) }
        } message: { person in
            Text("\(person.name ?? "")'s devices stop working right away. Their conversations and files stay on this Mac.")
        }
    }

    private var typedName: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var plansAndKeys: PlansAndKeys { store.plansAndKeys(agents: agents) }

    /// The page's own note, or, while someone is being added, what they'll use and who pays.
    private var note: String {
        if adding, !typedName.isEmpty, let service = chosenModel?.service {
            return plansAndKeys.whatTheyUse(name: typedName, service: service)
        }
        return String(localized: "Everyone gets their own conversations, memory, files and reminders on this Mac. Nobody sees anyone else\u{2019}s conversations. Your family uses an API key, which you pay for, because a plan is only for the person who signed in to it.")
    }

    // MARK: Their models

    private var familyModels: [AgentModel] { store.modelList.forFamily }

    /// The model the person being added gets: the one picked, else the one your Mac suggests.
    private var chosenModel: (alias: String, service: String?)? {
        if let newAlias, let picked = familyModels.first(where: { $0.alias == newAlias }) {
            return (newAlias, picked.providerName ?? store.modelKeys?.first { $0.id == picked.providerSlug }?.title)
        }
        guard let suggested = store.family.newPersonModel, let alias = suggested.alias else { return nil }
        return (alias, suggested.provider == nil ? nil : suggested.providerName)
    }

    /// Under someone's name: the model their Kip answers with, or that it can't answer.
    @ViewBuilder
    private func model(of person: KipPerson) -> some View {
        if let model = person.model {
            if model.canChat {
                picker(familyModels, selected: model.alias, name: model.name) { alias in
                    setModel(alias, for: person)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .disabled(working || familyModels.isEmpty)
                .accessibilityLabel("The model \(person.name ?? "")\u{2019}s Kip answers with")
            } else {
                Text("Can\u{2019}t chat until you add an API key")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func picker(
        _ models: [AgentModel],
        selected: String?,
        name: String? = nil,
        select: @escaping (String) -> Void
    ) -> some View {
        ModelPickerButton(models: models, selectedAlias: selected, id: "familyModelPickerButton") { alias in
            if let alias { select(alias) }
        } label: {
            HStack(spacing: 4) {
                Text(models.first { $0.alias == selected }?.displayName ?? name ?? String(localized: "Choose a Model"))
                Image(systemName: "chevron.down").font(.caption2)
            }
        }
    }

    private func setModel(_ alias: String, for person: KipPerson) {
        working = true
        problem = nil
        Task {
            do {
                try await store.setModel(alias, forPerson: person.id)
                await store.loadFamily()
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }

    // MARK: Adding someone

    private func load() async {
        guard store.isConnected else { return }
        await store.loadModelKeys()
        await store.loadFamily()
    }

    /// Asks for a key first when there is nothing someone else could use.
    private func startAdding() {
        problem = nil
        working = true
        Task {
            await load()
            working = false
            // A Mac that can't say, or doesn't know keys on their own, adds them as before.
            let canChat = store.family.newPersonModel?.canChat ?? (store.modelKeys?.contains(where: \.saved) ?? true)
            if canChat || store.modelKeys == nil { adding = true } else { needsKey = true }
        }
    }

    private func stopAdding() {
        adding = false
        newName = ""
        newAlias = nil
    }

    private func keyWindowClosed() {
        let next = addsSomeoneNext
        addsSomeoneNext = false
        Task {
            await load()
            guard store.modelKeys?.contains(where: \.saved) == true else { return }
            if next { adding = true }
            // The key's models can take a few seconds to show.
            for _ in 0..<8 where store.family.newPersonModel?.canChat == false {
                try? await Task.sleep(for: .seconds(1))
                await store.refreshModels()
                await store.loadFamily()
            }
        }
    }

    private func add() {
        let name = typedName
        guard !name.isEmpty else { return }
        working = true
        problem = nil
        Task {
            do {
                let added = try await store.addPerson(named: name, alias: chosenModel?.alias)
                stopAdding()
                invite = FamilyInvite(name: added.person.name ?? name, offer: added.pairing)
                await load()
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }

    private func showCode(for person: KipPerson) {
        working = true
        problem = nil
        Task {
            do {
                let offer = try await store.newPairingCode(forPerson: person.id)
                invite = FamilyInvite(name: person.name ?? "", offer: offer)
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }

    private func showOwnLoginCode() {
        working = true
        problem = nil
        Task {
            do {
                let offer = try await store.newOwnLoginCode()
                invite = FamilyInvite(name: "", offer: offer, ownLogin: true)
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }

    private func remove(_ person: KipPerson) {
        working = true
        problem = nil
        Task {
            do {
                try await store.removePerson(person.id)
                await load()
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }
}

struct FamilyInvite: Identifiable {
    var name: String
    var offer: PairingOffer
    /// A code for Kip in your own Mac login, not for someone else: typed, never scanned.
    var ownLogin = false
    var id: String { offer.code }
}

/// The code someone uses to join: typed into Kip in their own login on this Mac, or scanned by
/// their iPhone or iPad.
private struct FamilyCodeSheet: View {
    @Environment(PrivateNetworkController.self) private var network
    let invite: FamilyInvite
    let done: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text(invite.ownLogin ? "Use Kip from Your Own Login" : "Add \(invite.name) to Kip")
                .font(.title2.weight(.semibold))
            VStack(spacing: 6) {
                Text(invite.ownLogin
                    ? "Log in to your own account on this Mac, open Kip and choose Join Kip on This Mac. Then enter this code:"
                    : "On this Mac, in \(invite.name)'s own login, open Kip and choose Join Kip on This Mac. Then enter this code:")
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(invite.offer.code)
                    .font(.system(.title3, design: .monospaced).weight(.semibold))
                    .textSelection(.enabled)
                    .accessibilityLabel("Code \(invite.offer.code)")
            }
            if let link, let image = QRCode.image(for: link) {
                Image(image, scale: 1, label: Text("QR code for \(invite.name)'s iPhone or iPad"))
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 180, height: 180)
                    .padding(10)
                    .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text("Or, on \(invite.name)'s iPhone or iPad, open Kip, tap Scan Code and point it here.")
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.secondary)
            }
            if let expires = invite.offer.expires {
                Text("The code works once, until \(expires, format: .dateTime.hour().minute()).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button("Done", action: done)
                .keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .frame(minWidth: 340)
    }

    /// The same rule as pairing your own phone: never a link only this Mac can open. Your own
    /// login's code is never a QR code: it makes a device that can change everything.
    private var link: String? {
        guard !invite.ownLogin else { return nil }
        if let url = network.addressForOtherDevices {
            return PairingInvite(url: url, code: invite.offer.code).link
        }
        return invite.offer.usableLink
    }
}

/// In a Mac login whose Kip isn't set up: join the Kip another login on this Mac runs, with the
/// code its owner showed you. You get your own space; nothing of theirs is shown to you.
struct JoinThisMacSection: View {
    @Environment(ChatStore.self) private var store
    @Environment(LocalServicesController.self) private var services

    @State private var code = ""
    @State private var joining = false
    @State private var problem: String?

    var body: some View {
        Section {
            TextField("Code", text: $code)
                .textContentType(.oneTimeCode)
                .onSubmit(join)
            Button {
                join()
            } label: {
                HStack {
                    Text("Join")
                    if joining {
                        Spacer()
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(joining || code.trimmingCharacters(in: .whitespaces).isEmpty)
        } header: {
            Text("Join Kip on This Mac")
        } footer: {
            if let problem {
                Text(problem).foregroundStyle(.red)
            } else {
                Text("If someone else already uses Kip on this Mac, ask them to add you in Kip's Settings, under Family, and enter the code they show you. Your conversations stay your own.")
            }
        }
    }

    private func join() {
        guard let invite = FamilyMembership.invite(code: code, localURL: services.localAgentURL) else {
            problem = String(localized: "That doesn't look like a Kip code. Check it and try again.")
            return
        }
        joining = true
        problem = nil
        Task {
            do {
                try await store.pair(with: invite, deviceName: SettingsView.deviceName)
                await services.joinAnotherLogin()
                await store.refreshMe()
                code = ""
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            joining = false
        }
    }
}
#endif

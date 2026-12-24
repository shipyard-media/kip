#if os(macOS)
import KipKit
import SwiftUI

/// On the Mac's owner's Kip: the people who use this Mac's Kip, each in a space of their own.
/// Their conversations, memory, files, reminders and devices are theirs alone; you can add
/// someone, show a code for another of their devices, or remove them.
///
/// Until someone is in it, this is the only place where Kip mentions family (kip#137). Each
/// person signs in to a plan of their own, or answers with a model behind your key, which you pay
/// for. You see that someone has a plan, never which.
struct FamilyPage: View {
    @Environment(ChatStore.self) private var store
    @Environment(PrivateNetworkController.self) private var network

    @State private var adding = false
    @State private var addingKey = false
    /// The code to show for someone's next device.
    @State private var showing: KipPerson?
    @State private var removing: KipPerson?
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        Group {
            if store.family.members.isEmpty {
                empty
            } else {
                Form { people }
                    .formStyle(.grouped)
            }
        }
        .task(id: store.isConnected) { await load() }
        .sheet(isPresented: $adding, onDismiss: { Task { await load() } }) {
            AddSomeoneSheet()
                .environment(store)
                .environment(network)
        }
        .sheet(item: $showing, onDismiss: { Task { await load() } }) { person in
            AddSomeoneSheet(person: person)
                .environment(store)
                .environment(network)
        }
        .sheet(isPresented: $addingKey, onDismiss: keyWindowClosed) {
            let services = store.modelKeys ?? []
            if let first = services.first {
                ModelKeySheet(key: first, choices: services, forFamily: true)
                    .environment(store)
            }
        }
        .confirmationDialog(
            "Remove \(removing?.name ?? "")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { person in
            Button("Remove", role: .destructive) { remove(person) }
        } message: { person in
            Text("\(person.name ?? "")\u{2019}s devices stop working right away. Their plans are signed out. Their conversations and files stay on this Mac.")
        }
    }

    private var empty: some View {
        VStack(spacing: 16) {
            KipMark(size: 96)
            VStack(spacing: 6) {
                Text("Kip for Your Family")
                    .font(.title2.weight(.bold))
                Text("Give someone a Kip of their own, run by this Mac. Their conversations, memory and files stay separate from yours.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 440)
            Button("Add Someone…") { adding = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!store.isConnected)
                .accessibilityIdentifier("addSomeone")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var people: some View {
        Section {
            ForEach(store.family.members) { person in
                row(person)
            }
            Button("Add Someone…") { adding = true }
                .disabled(working)
                .accessibilityIdentifier("addSomeone")
        } header: {
            Text("Family")
        } footer: {
            if let problem {
                Text(problem).foregroundStyle(.red)
            } else {
                Text(store.plansAndKeys(agents: store.codingAgentsCache).familyNote)
            }
        }
    }

    @ViewBuilder
    private func row(_ person: KipPerson) -> some View {
        let name = person.name ?? ""
        let cantChat = person.model?.canChat == false
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    if let words = person.howTheyAnswer {
                        Text(words)
                            .font(.caption)
                            .foregroundStyle(cantChat ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } icon: {
                Image(systemName: "person.crop.circle")
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if cantChat, store.modelKeys != nil {
                Button("Add a Key…") { addingKey = true }
                    .buttonStyle(.borderless)
                    .disabled(working)
            }
            Button("Show Code") { showing = person }
                .buttonStyle(.borderless)
                .disabled(working)
                .accessibilityLabel("Show a code for \(name)")
            Button("Remove", role: .destructive) { removing = person }
                .buttonStyle(.borderless)
                .disabled(working)
                .accessibilityLabel("Remove \(name)")
        }
        // Which of your key's models: only for someone who uses it.
        if let model = person.model, model.canChat, let service = model.providerName, !models.isEmpty {
            LabeledContent {
                ModelPickerButton(models: models, selectedAlias: model.alias, id: "familyModelPickerButton") { alias in
                    if let alias { setModel(alias, for: person) }
                } label: {
                    HStack(spacing: 4) {
                        Text(models.first { $0.alias == model.alias }?.displayName ?? model.name ?? String(localized: "Choose a Model"))
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                }
                .disabled(working)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(name)\u{2019}s Kip Answers With")
                    if model.ownPlan != true {
                        Text(PlansAndKeys.paysFor(name: name, service: service))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.leading, 28)
        }
    }

    private var models: [AgentModel] { store.modelList.forFamily }

    private func load() async {
        guard store.isConnected else { return }
        await store.loadModelKeys()
        await store.loadFamily()
    }

    private func setModel(_ alias: String, for person: KipPerson) {
        change { try await store.setModel(alias, forPerson: person.id) }
    }

    private func remove(_ person: KipPerson) {
        change { try await store.removePerson(person.id) }
    }

    private func change(_ work: @escaping @MainActor () async throws -> Void) {
        working = true
        problem = nil
        Task {
            do {
                try await work()
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            await load()
            working = false
        }
    }

    private func keyWindowClosed() {
        Task {
            await load()
            guard store.modelKeys?.contains(where: \.saved) == true else { return }
            // The key's models can take a few seconds to show.
            for _ in 0..<8 where store.family.members.contains(where: { $0.model?.canChat == false }) {
                try? await Task.sleep(for: .seconds(1))
                await store.refreshModels()
                await store.loadFamily()
            }
        }
    }
}

/// "Who's Joining?", then a code for their iPhone, then that they have Kip now. For someone who's
/// here already, it starts at the code: for another of their devices.
///
/// No plan, key or rule comes up on the way (kip#137).
private struct AddSomeoneSheet: View {
    @Environment(ChatStore.self) private var store
    @Environment(PrivateNetworkController.self) private var network
    @Environment(\.dismiss) private var dismiss

    @State private var person: KipPerson?
    @State private var name = ""
    @State private var offer: PairingOffer?
    /// How many devices they had when the code was shown.
    @State private var devicesBefore = 0
    @State private var joined = false
    @State private var otherWays = false
    @State private var working = false
    @State private var problem: String?
    @FocusState private var nameFocused: Bool

    init(person: KipPerson? = nil) {
        _person = State(initialValue: person)
    }

    private var theirName: String { person?.name ?? name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            if joined {
                hasKipNow
            } else if person != nil {
                code
            } else {
                whosJoining
            }
        }
        .padding(24)
        .frame(width: 400, height: 440)
        .task(id: person?.id) {
            if person != nil, offer == nil { await newCode() }
        }
        .task(id: offer?.code) { await waitForThem() }
    }

    private var whosJoining: some View {
        VStack(spacing: 16) {
            Spacer()
            VStack(spacing: 6) {
                Text("Who\u{2019}s Joining?")
                    .font(.title2.weight(.bold))
                Text("Kip will call them by this name.")
                    .foregroundStyle(.secondary)
            }
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .focused($nameFocused)
                .onSubmit(add)
                .accessibilityIdentifier("familyName")
            if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
            Spacer()
            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Continue", action: add)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(working || theirName.isEmpty)
            }
        }
        .onAppear { nameFocused = true }
    }

    private var code: some View {
        VStack(spacing: 14) {
            Text("\(theirName)\u{2019}s Kip Is Ready")
                .font(.title2.weight(.bold))
            if let offer {
                if otherWays {
                    anotherLogin(offer)
                } else if ranOut {
                    Text("This code ran out.")
                        .foregroundStyle(.secondary)
                        .frame(maxHeight: .infinity)
                } else if let link = link(offer), let image = QRCode.image(for: link) {
                    Image(image, scale: 1, label: Text("QR code for \(theirName)\u{2019}s iPhone or iPad"))
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 190, height: 190)
                        .padding(10)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Text("On \(theirName)\u{2019}s iPhone, open Kip, tap Scan Code and point it here.")
                        .foregroundStyle(.secondary)
                    if let expires = offer.expires {
                        Text("The code works once, until \(expires, format: .dateTime.hour().minute()).")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    NoCodeYet(offer: offer)
                        .frame(maxHeight: .infinity)
                }
            } else if let problem {
                Text(problem).foregroundStyle(.red).frame(maxHeight: .infinity)
            } else {
                ProgressView().frame(maxHeight: .infinity)
            }
            Spacer(minLength: 0)
            HStack {
                if offer != nil {
                    Button(otherWays ? "Show the Code to Scan" : "Other Ways to Join…") { otherWays.toggle() }
                        .buttonStyle(.link)
                }
                Spacer()
                if ranOut || problem != nil {
                    Button("New Code") { Task { await newCode() } }
                        .disabled(working)
                }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .multilineTextAlignment(.center)
    }

    private func anotherLogin(_ offer: PairingOffer) -> some View {
        VStack(spacing: 10) {
            Text("In \(theirName)\u{2019}s own login on this Mac, open Kip and choose Join Kip on This Mac. Then enter this code:")
                .fixedSize(horizontal: false, vertical: true)
            Text(offer.code)
                .font(.system(.title3, design: .monospaced).weight(.semibold))
                .textSelection(.enabled)
                .accessibilityLabel("Code \(offer.code)")
        }
        .frame(maxHeight: .infinity)
    }

    private var hasKipNow: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 58))
                .foregroundStyle(.white, .green)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("\(theirName) Has Kip Now")
                    .font(.title2.weight(.bold))
                Text(otherWays ? "Their login is paired with this Mac." : "Their iPhone is paired with this Mac.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var ranOut: Bool { offer?.expires.map { $0 < Date() } ?? false }

    /// The same rule as pairing your own phone: never a link only this Mac can open.
    private func link(_ offer: PairingOffer) -> String? {
        if let url = network.addressForOtherDevices {
            return PairingInvite(url: url, code: offer.code).link
        }
        return offer.usableLink
    }

    // MARK: Doing it

    private func add() {
        let name = theirName
        guard !name.isEmpty, !working else { return }
        working = true
        problem = nil
        Task {
            do {
                // The Mac picks the model when there's a key for one.
                let added = try await store.addPerson(named: name, alias: nil)
                devicesBefore = 0
                offer = added.pairing
                person = added.person
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }

    private func newCode() async {
        guard let person else { return }
        working = true
        problem = nil
        do {
            await store.loadFamily()
            devicesBefore = devices ?? 0
            offer = try await store.newPairingCode(forPerson: person.id)
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        working = false
    }

    private var devices: Int? {
        store.family.members.first { $0.id == person?.id }?.devices
    }

    /// Every two seconds: has the code been used, or run out?
    private func waitForThem() async {
        guard offer != nil else { return }
        while !Task.isCancelled, !joined {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await store.loadFamily()
            if let devices, devices > devicesBefore {
                withAnimation { joined = true }
            }
        }
    }
}

/// Settings › Devices: when Kip runs in a Mac login of its own, you use it from your own login
/// too. That Kip joins as you, and can change everything this one can.
struct OwnLoginSection: View {
    @Environment(ChatStore.self) private var store
    @State private var offer: PairingOffer?
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        Section {
            HStack {
                Label("Your Own Mac Login", systemImage: "person.crop.square")
                Spacer()
                Button("Show Code", action: show)
                    .buttonStyle(.borderless)
                    .disabled(working)
                    .accessibilityLabel("Show a code for Kip in your own Mac login")
            }
        } footer: {
            if let problem {
                Text(problem).foregroundStyle(.red)
            } else {
                Text("For when Kip runs in a Mac login of its own and you also want it in yours.")
            }
        }
        .sheet(item: $offer) { offer in
            // Never a QR code: it makes a device that can change everything.
            VStack(spacing: 16) {
                Text("Use Kip from Your Own Login")
                    .font(.title2.weight(.semibold))
                Text("Log in to your own account on this Mac, open Kip and choose Join Kip on This Mac. Then enter this code:")
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(offer.code)
                    .font(.system(.title3, design: .monospaced).weight(.semibold))
                    .textSelection(.enabled)
                    .accessibilityLabel("Code \(offer.code)")
                if let expires = offer.expires {
                    Text("The code works once, until \(expires, format: .dateTime.hour().minute()).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button("Done") { self.offer = nil }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(24)
            .frame(width: 360)
        }
    }

    private func show() {
        working = true
        problem = nil
        Task {
            do {
                offer = try await store.newOwnLoginCode()
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }
}

/// In a Mac login whose Kip isn't set up: join the Kip another login on this Mac runs, with the
/// code its owner showed you. You get your own space; nothing of theirs is shown to you. Shows
/// only when another login's Kip answers on this Mac, so someone alone never reads about it.
struct JoinThisMacSection: View {
    @Environment(ChatStore.self) private var store
    @Environment(LocalServicesController.self) private var services

    @State private var code = ""
    @State private var joining = false
    @State private var problem: String?

    var body: some View {
        if services.anotherLoginRunsKip { section }
    }

    private var section: some View {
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
                Text("Someone else runs Kip on this Mac. Ask them to add you in Kip\u{2019}s Settings, under Family, and enter the code they show you. Your conversations stay your own.")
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

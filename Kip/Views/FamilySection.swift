#if os(macOS)
import KipKit
import SwiftUI

/// On the Mac's owner's Kip: the people who use this Mac's Kip, each in a space of their own.
/// Their conversations, memory, files, reminders and devices are theirs alone; you can add
/// someone, show a code for another of their devices, or remove them.
struct FamilySection: View {
    @Environment(ChatStore.self) private var store
    @Environment(PrivateNetworkController.self) private var network
    @Environment(LocalServicesController.self) private var services

    @State private var people: [KipPerson] = []
    @State private var adding = false
    @State private var newName = ""
    @State private var working = false
    @State private var problem: String?
    /// The code to show for someone's next device.
    @State private var invite: FamilyInvite?
    @State private var removing: KipPerson?

    var body: some View {
        Section {
            ForEach(people.filter { !$0.owner }) { person in
                HStack {
                    Label(person.name ?? "", systemImage: "person.crop.circle")
                    Spacer()
                    Button("Show Code") { showCode(for: person) }
                        .buttonStyle(.borderless)
                        .disabled(working)
                        .accessibilityLabel("Show a code for \(person.name ?? "")")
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
                    Button("Cancel") {
                        adding = false
                        newName = ""
                    }
                    .disabled(working)
                }
            } else {
                Button("Add Someone…") { adding = true }
                    .disabled(working)
            }
        } header: {
            Text("Family")
        } footer: {
            if let problem {
                Text(problem).foregroundStyle(.red)
            } else {
                Text("Everyone gets their own conversations, memory, files and reminders on this Mac, and shares your models and daily limit. Nobody sees anyone else's conversations.")
            }
        }
        .task(id: store.isConnected) { await load() }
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

    private func load() async {
        guard store.isConnected else { return }
        if let list = try? await store.people() { people = list }
    }

    private func add() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        working = true
        problem = nil
        Task {
            do {
                let added = try await store.addPerson(named: name)
                newName = ""
                adding = false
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

import KipKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if os(macOS)
import AppKit
#endif

/// Pairing with your Mac: a QR code from Kip on your Mac (or a link pasted here) pairs this
/// device, and on the Mac itself, the devices paired with it and the coding agents it can use.
/// Then the accounts the agent can use, like GitHub.
struct SettingsView: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss

    /// A link waiting for you to tap Pair. Kip never pairs from a link by itself, so a link
    /// on a web page can't point Kip at someone else's computer.
    @State private var pending: PairingLink?
    @State private var connecting = false
    @State private var problem: String?
    /// On the Mac itself, the devices paired with it.
    @State private var devices: [PairedDevice]?
    /// Scan Code's camera is open (iPhone and iPad).
    @State private var scanning = false
    /// The websites you always allow.
    @State private var sites: [String]?
    @State private var software: [AllowedSoftware]?
    /// GitHub and other accounts the agent can use, when your Mac knows about them.
    @State private var github: GitHubConnection?
    #if os(macOS)
    /// On the Mac itself, the coding agents it can use.
    @State private var agents: CodingAgentList?
    #endif

    var body: some View {
        content
            .privateNetworkSignIn()
            #if os(iOS)
            .codeScanner(isPresented: $scanning) { link in
                pending = link
                problem = nil
            }
            #endif
            .navigationTitle("Settings")
            #if os(iOS)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            #endif
            .task(id: store.isConnected) {
                devices = await PairedDevicesSection.load(from: store)
                sites = await AllowedSitesSection.load(from: store)
                software = await AllowedSoftwareSection.load(from: store)
                github = await ConnectionsSection.load(from: store)
                #if os(macOS)
                agents = await CodingAgentsSection.load(from: store)
                #endif
            }
            .onAppear(perform: takePairing)
            .onChange(of: navigator.pairing) { takePairing() }
    }

    @ViewBuilder
    private var content: some View {
        #if os(macOS)
        if store.isSetUp, store.address != nil {
            // Tabs, the way a Mac's Settings window looks, so no pane grows taller than the
            // screen; each pane scrolls on its own.
            TabView {
                Form {
                    yourMac
                    DefaultModelSection()
                    PrivateNetworkSection()
                    DictationSection()
                    disconnect
                }
                .formStyle(.grouped)
                .tabItem { Label("General", systemImage: "gearshape") }
                Form { CodingAgentsSection(list: $agents) }
                    .formStyle(.grouped)
                    .tabItem { Label("Coding Agents", systemImage: "hammer") }
                if store.canManageUsage {
                    Form { UsageSection() }
                        .formStyle(.grouped)
                        .tabItem { Label("Usage", systemImage: "gauge.with.dots.needle.33percent") }
                }
                Form {
                    ConnectionsSection(github: $github)
                    AllowedSitesSection(sites: $sites)
                    AllowedSoftwareSection(software: $software)
                }
                .formStyle(.grouped)
                .tabItem { Label("Connections", systemImage: "link") }
                Form { PairedDevicesSection(devices: $devices) }
                    .formStyle(.grouped)
                    .tabItem { Label("Devices", systemImage: "iphone") }
            }
            .frame(width: 520, height: min(460, (NSScreen.main?.visibleFrame.height ?? 800) - 100))
        } else {
            Form {
                pairing
                PrivateNetworkSection()
                DictationSection()
            }
            .formStyle(.grouped)
            .frame(width: 460)
            // As tall as the settings need, but never taller than the screen: the rest scrolls.
            .frame(maxHeight: min(640, (NSScreen.main?.visibleFrame.height ?? 800) - 100))
            .fixedSize(horizontal: false, vertical: true)
        }
        #else
        Form {
            if store.isSetUp, store.address != nil {
                yourMac
                DefaultModelSection()
                UsageSection()
                PairedDevicesSection(devices: $devices)
                AllowedSitesSection(sites: $sites)
                AllowedSoftwareSection(software: $software)
                ConnectionsSection(github: $github)
                disconnect
            } else {
                pairing
            }
            PrivateNetworkSection()
            DictationSection()
            AboutSection()
        }
        .formStyle(.grouped)
        #endif
    }

    @ViewBuilder
    private var yourMac: some View {
        if let current = store.address {
            Section {
                LabeledContent("Address", value: current.displayHost)
                LabeledContent("Status") {
                    StatusText(connection: store.connection)
                }
            } header: {
                Text("Your Mac")
            }
        }
    }

    private var disconnect: some View {
        Section {
            Button("Disconnect", role: .destructive) {
                store.disconnect()
                navigator.selection = nil
            }
        } footer: {
            Text("Kip on this device forgets your Mac. You can pair again anytime.")
        }
    }

    @ViewBuilder
    private var pairing: some View {
        if let pending {
            Section {
                LabeledContent("Mac", value: pending.displayHost)
                Button {
                    pair(pending)
                } label: {
                    HStack {
                        Text("Pair")
                        if connecting {
                            Spacer()
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(connecting)
                Button("Cancel", role: .cancel) {
                    self.pending = nil
                    problem = nil
                }
                .disabled(connecting)
            } header: {
                Text("Pair with Your Mac?")
            } footer: {
                if let problem {
                    Text(problem).foregroundStyle(.red)
                } else {
                    Text("Pair only with your own Mac. It will do what you ask from this device.")
                }
            }
        } else {
            Section {
                #if os(iOS)
                Button {
                    scanning = true
                } label: {
                    Label("Scan Code", systemImage: "qrcode.viewfinder")
                }
                #endif
                PasteButton(payloadType: String.self) { strings in
                    guard let text = strings.first else { return }
                    Task { @MainActor in fill(from: text) }
                }
            } header: {
                Text("Pair with Your Mac")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    #if os(macOS)
                    Text("Paste the pairing link for this Mac.")
                    #else
                    Text("On your Mac, open Kip's Settings and choose Pair iPhone or iPad. Then tap Scan Code and point this device at the code, or copy the link on your Mac and paste it here.")
                    #endif
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    }
                }
            }
        }
    }

    private func takePairing() {
        guard let link = navigator.pairing else { return }
        navigator.pairing = nil
        pending = link
        problem = nil
    }

    private func fill(from text: String) {
        if let link = PairingLink(text) {
            pending = link
            problem = nil
        } else {
            problem = String(localized: "That isn't a Kip pairing link. Copy it again from Kip on your Mac.")
        }
    }

    private func pair(_ link: PairingLink) {
        connecting = true
        problem = nil
        Task {
            do {
                switch link {
                case .invite(let invite):
                    try await store.pair(with: invite, deviceName: Self.deviceName)
                case .address(let address):
                    try await store.connect(to: address)
                }
                pending = nil
                #if os(iOS)
                dismiss()
                #endif
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            connecting = false
        }
    }

    /// What your Mac lists this device as.
    @MainActor
    static var deviceName: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #else
        UIDevice.current.name
        #endif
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

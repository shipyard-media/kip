import KipKit
import SwiftUI

struct ProfileFooter: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator

    var body: some View {
        @Bindable var navigator = navigator
        #if os(macOS)
        let name = ProfileSummary.name(profile: store.profile, localFullName: NSFullUserName())
        let status = ProfileStatus(connection: store.connection, isMac: true)
        #else
        let name = ProfileSummary.name(profile: store.profile, localFullName: nil)
        let status = ProfileStatus(connection: store.connection, isMac: false)
        #endif
        let words = ProfileSummary.statusWords(status)
        Button {
            navigator.showingProfileMenu = true
        } label: {
            HStack {
                ProfileAvatar(name: name, seed: store.profile?.userID ?? "")
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.callout.weight(.semibold)).lineLimit(1)
                    HStack(spacing: 4) {
                        statusIndicator(status)
                        Text(words).lineLimit(1)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.up").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 8)
            .padding(.horizontal)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(iOS)
        .background(.bar)
        #endif
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name), \(words)")
        .accessibilityHint("Opens Settings and connection details.")
        .popover(isPresented: $navigator.showingProfileMenu, arrowEdge: .top) {
            ProfileMenu(name: name, status: status)
                #if os(iOS)
                .presentationCompactAdaptation(.popover)
                // Runs once the popover's content has left the screen, after it closes.
                .onDisappear(perform: openSettingsAfterMenu)
                #endif
        }
        .task {
            // AppKit and iPadOS split-view skip presenting a popover whose binding starts true
            // before the sidebar is mounted. Re-triggering once it appears makes demo mode show it.
            guard DemoScreen(environment: ProcessInfo.processInfo.environment) == .profile,
                  navigator.showingProfileMenu else { return }
            navigator.showingProfileMenu = false
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard !Task.isCancelled else { return }
            navigator.showingProfileMenu = true
        }
    }

    /// Opens Settings once the profile popover has finished closing. On iPhone and iPad,
    /// showing the Settings sheet while the popover is still closing can drop the sheet.
    private func openSettingsAfterMenu() {
        #if os(iOS)
        guard let tab = navigator.settingsAfterProfileMenu else { return }
        navigator.settingsAfterProfileMenu = nil
        navigator.showingModelsAndConnections = tab == .connections
        navigator.showingSettings = true
        #endif
    }

    @ViewBuilder
    private func statusIndicator(_ status: ProfileStatus) -> some View {
        switch status {
        case .connecting: ProgressView().controlSize(.mini)
        case .offline: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
        case .thisMac, .connected: Circle().fill(.green).frame(width: 6, height: 6)
        case .notSetUp: Circle().fill(.gray).frame(width: 6, height: 6)
        }
    }
}

struct ProfileAvatar: View {
    let name: String
    let seed: String
    private static let colors: [Color] = [.indigo, .purple, .blue, .brown, .teal, .pink]

    var body: some View {
        ZStack {
            Circle().fill(Self.colors[ProfileSummary.tintIndex(for: seed, count: Self.colors.count)].gradient)
            Group {
                if let initials = ProfileSummary.initials(name) { Text(initials) }
                else { Image(systemName: "person.fill") }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }
}

struct ProfileMenu: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #else
    @Environment(PrivateNetworkController.self) private var network
    #endif
    let name: String
    let status: ProfileStatus
    @State private var github: GitHubConnection?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ProfileAvatar(name: name, seed: store.profile?.userID ?? "")
                VStack(alignment: .leading) {
                    Text(name).font(.headline).lineLimit(1)
                    if let device = store.profile?.deviceName { Text(device).font(.caption).lineLimit(1) }
                }
            }
            Divider()
            Button("Settings", systemImage: "gearshape") { settings(.general) }
            Divider()
            Button {
                settings(.connections)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Models & Connections", systemImage: "link")
                    Group {
                        Text("Default model: \(store.defaultModel?.name ?? String(localized: "None"))")
                        Text(github?.state == .connected ? "GitHub: Connected" : "GitHub: Not connected")
                        if store.modelList.models.contains(where: { !$0.available }) {
                            Text("Some models need attention.")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            #if os(iOS)
            .disabled(!store.isSetUp)
            #endif
            Divider()
            VStack(alignment: .leading, spacing: 3) {
                Text("Your Mac").font(.headline)
                Text(ProfileSummary.statusWords(status))
                #if os(iOS)
                if network.phase == .connected { Text("Over Tailscale") }
                if network.phase == .starting { Text("Connecting through Tailscale…") }
                #endif
            }
            .font(.caption)
            if case .offline = status {
                Button("Try Again") { Task { await store.refresh() } }
            }
            if store.profile?.switchable == true {
                Divider()
                Button("Switch Account…") {}
            }
        }
        .buttonStyle(.plain)
        .padding()
        .frame(width: 280, alignment: .leading)
        .task(id: store.isConnected) { github = await ConnectionsSection.load(from: store) }
    }

    private func settings(_ tab: SettingsTab) {
        #if os(macOS)
        navigator.showingProfileMenu = false
        navigator.settingsTab = tab
        openSettings()
        #else
        // Close the popover first; the footer opens Settings when it has finished closing.
        navigator.settingsAfterProfileMenu = tab
        navigator.showingProfileMenu = false
        #endif
    }
}

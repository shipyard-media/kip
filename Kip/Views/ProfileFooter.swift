import KipKit
import SwiftUI

struct ProfileFooter: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator

    /// On iPhone the Search field sits at the bottom of the screen, right under the profile
    /// bar, so a popover opening downward from the bar lands on it and gets clipped. There the
    /// menu comes up as a sheet instead. iPad and the Mac keep the popover. This goes by device
    /// rather than size class, because the iPad sidebar can report a compact width too.
    private var showsMenuAsSheet: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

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
        // Its own background on every platform, so nothing behind the bar can show through.
        // It reaches under the home indicator on iPhone.
        .background {
            #if os(macOS)
            Rectangle().fill(.bar)
            #else
            Rectangle().fill(.bar).ignoresSafeArea(edges: .bottom)
            #endif
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name), \(words)")
        .accessibilityHint("Opens Settings and connection details.")
        .modifier(ProfileMenuPresentation(name: name, status: status, asSheet: showsMenuAsSheet,
                                          isPresented: $navigator.showingProfileMenu,
                                          onDismiss: openSettingsAfterMenu))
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

/// Shows the profile menu: a sheet on iPhone, a popover on iPad and the Mac. Only one of the
/// two is attached, so they can't interfere with each other.
private struct ProfileMenuPresentation: ViewModifier {
    let name: String
    let status: ProfileStatus
    let asSheet: Bool
    @Binding var isPresented: Bool
    let onDismiss: () -> Void

    func body(content: Content) -> some View {
        #if os(iOS)
        if asSheet {
            content.sheet(isPresented: $isPresented) {
                ProfileMenu(name: name, status: status, fillsWidth: true)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    // Runs once the sheet has left the screen, after it closes.
                    .onDisappear(perform: onDismiss)
            }
        } else {
            content.popover(isPresented: $isPresented, arrowEdge: .top) {
                ProfileMenu(name: name, status: status)
                    // The iPad sidebar can report a compact width, where a popover would
                    // otherwise turn into a sheet.
                    .presentationCompactAdaptation(.popover)
                    // Runs once the popover's content has left the screen, after it closes.
                    .onDisappear(perform: onDismiss)
            }
        }
        #else
        content.popover(isPresented: $isPresented, arrowEdge: .top) {
            ProfileMenu(name: name, status: status)
        }
        #endif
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
    /// True in the iPhone sheet, where the menu stretches to the sheet's width.
    var fillsWidth = false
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
        .frame(width: fillsWidth ? nil : 280, alignment: .leading)
        .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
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

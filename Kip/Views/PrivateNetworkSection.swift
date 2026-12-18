import KipKit
import SwiftUI
#if canImport(SafariServices) && os(iOS)
import SafariServices
#endif

/// Settings: sign in with Tailscale once on each device, and your iPhone and iPad reach your
/// Mac from anywhere, with no other app.
struct PrivateNetworkSection: View {
    @Environment(PrivateNetworkController.self) private var network
    @Environment(\.openURL) private var openURL
    /// The sign-in page, once it's been opened, so it opens once.
    @State private var opened: URL?
    #if os(iOS)
    @State private var signInPage: SignInPage?
    #endif

    var body: some View {
        if network.phase != .unavailable {
            Section {
                rows
            } header: {
                Text("Reach Your Mac from Anywhere")
            } footer: {
                footer
            }
            .onChange(of: network.phase) { _, phase in
                if case .needsSignIn(let url?) = phase, url != opened {
                    opened = url
                    show(url)
                }
                if phase == .connected {
                    #if os(iOS)
                    signInPage = nil
                    #endif
                }
            }
            #if os(iOS)
            .sheet(item: $signInPage) { page in
                SafariView(url: page.url).ignoresSafeArea()
            }
            #endif
        }
    }

    @ViewBuilder
    private var rows: some View {
        switch network.phase {
        case .unavailable:
            EmptyView()
        case .off, .failed:
            Button("Sign In with Tailscale…") { network.join() }
        case .starting:
            HStack {
                Text("Connecting…").foregroundStyle(.secondary)
                Spacer()
                ProgressView().controlSize(.small)
            }
        case .needsSignIn(let url):
            if let url {
                Button("Continue Signing In…") { show(url) }
            } else {
                HStack {
                    Text("Opening Tailscale…").foregroundStyle(.secondary)
                    Spacer()
                    ProgressView().controlSize(.small)
                }
            }
            Button("Cancel", role: .cancel) { network.signOut() }
        case .needsApproval:
            Text("Waiting for approval")
                .foregroundStyle(.secondary)
            Button("Sign Out", role: .destructive) { network.signOut() }
        case .connected:
            LabeledContent("Account", value: network.status?.account ?? String(localized: "Signed in"))
            if let name = network.status?.name {
                LabeledContent("This Device", value: name.split(separator: ".").first.map(String.init) ?? name)
            }
            Button("Sign Out", role: .destructive) { network.signOut() }
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch network.phase {
        case .failed(let why):
            Text(why).foregroundStyle(.red)
        case .needsApproval:
            Text("Your Tailscale account needs to approve this device first. Approve it in Tailscale's admin console, and Kip connects by itself.")
        case .connected:
            #if os(macOS)
            if network.isLettingDevicesIn {
                Text("Your iPhone and iPad can reach this Mac on any network, as long as Kip is open here. Only your own devices, signed in with the same account, can.")
            } else if let why = network.doorProblem {
                Text(why).foregroundStyle(.red)
            } else {
                Text("Kip on your iPhone and iPad can reach your Mac on any network.")
            }
            #else
            Text("Kip on this device can reach your Mac on any network. Sign in with the same account in Kip on your Mac.")
            #endif
        default:
            #if os(macOS)
            Text("Sign in here and in Kip on your iPhone or iPad, with the same Tailscale account, and they can reach this Mac wherever you are. Only your own devices can.")
            #else
            Text("Sign in here and in Kip on your Mac, with the same Tailscale account, and this device can reach your Mac wherever you are. Only your own devices can.")
            #endif
        }
    }

    private func show(_ url: URL) {
        #if os(iOS)
        signInPage = SignInPage(url: url)
        #else
        openURL(url)
        #endif
    }
}

#if os(iOS)
private struct SignInPage: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// Tailscale's sign-in page, inside Kip, so Kip stays awake to finish joining.
private struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
#endif

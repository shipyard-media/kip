import KipKit
import SwiftUI
#if canImport(SafariServices) && os(iOS)
import SafariServices
#endif

/// Settings: sign in with Tailscale once on each device, and your iPhone and iPad reach your
/// Mac from anywhere, with no other app.
struct PrivateNetworkSection: View {
    @Environment(PrivateNetworkController.self) private var network

    var body: some View {
        if network.phase != .unavailable {
            // No sheet or onChange here: in a Form they'd attach to every row, and two sheets
            // on one binding close each other at once. `PrivateNetworkSignIn` shows the page.
            Section {
                rows
            } header: {
                Text("Reach Your Mac from Anywhere")
            } footer: {
                footer
            }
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
            if url != nil {
                Button("Continue Signing In…") { network.showSignInPage() }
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

}

/// Shows Tailscale's sign-in page when Kip has one to show: inside Kip on iPhone and iPad, so
/// Kip stays awake to finish joining, and in the browser on the Mac. Put it once on a view that
/// stays on screen (the Settings form), never on a row.
struct PrivateNetworkSignIn: ViewModifier {
    @Environment(PrivateNetworkController.self) private var network
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        #if os(iOS)
        content.sheet(item: page, onDismiss: network.signInPageDismissed) { page in
            SafariView(url: page.url).ignoresSafeArea()
        }
        #else
        content.onChange(of: network.pageToShow) { _, url in
            guard let url else { return }
            openURL(url)
            network.signInPageDismissed()
        }
        #endif
    }

    #if os(iOS)
    private var page: Binding<SignInPage?> {
        Binding(
            get: { network.pageToShow.map(SignInPage.init(url:)) },
            set: { if $0 == nil { network.signInPageDismissed() } }
        )
    }
    #endif
}

extension View {
    func privateNetworkSignIn() -> some View { modifier(PrivateNetworkSignIn()) }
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

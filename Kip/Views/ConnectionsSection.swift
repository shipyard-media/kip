import AuthenticationServices
import KipKit
import SwiftUI

/// Accounts Kip can use for you, the way Internet Accounts lists them. GitHub: sign in once on
/// your Mac (or from a paired device), choose repositories on GitHub, and the agent can push
/// branches and open pull requests there, asking you first. Google: Gmail and Calendar, read
/// freely, with an Allow card before anything is sent or changed.
///
/// Leaves itself out when your Mac doesn't know about connections yet.
struct ConnectionsSection: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.openURL) private var openURL

    /// nil until loaded, and when your Mac can't say. Settings loads it with `load(from:)`.
    @Binding var github: GitHubConnection?
    /// The code sheet on screen, or nil. The page that holds this section owns it and shows
    /// the sheet on its Form (gitHubCodeSheet), because a sheet attached to a Section
    /// inside a Form can be torn down on iPhone as soon as the list redraws, for example
    /// when Connect… turns into Show Code….
    @Binding var signIn: GitHubConnection.SignIn?
    @State private var working = false
    @State private var problem: String?
    @State private var confirmingDisconnect = false
    /// Whether this section is on screen. Connect can finish after you go back from
    /// Settings › Connections; then its code sheet shouldn't open later.
    @State private var presence = Presence()
    /// Gmail and Google Calendar; nil until loaded, and when your Mac can't say.
    @State private var google: GoogleConnection?
    @State private var googleProblem: String?
    @State private var confirmingGoogleDisconnect = false
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    var body: some View {
        if let github {
            Section {
                row(for: github)
                if github.isConnected {
                    repositories(for: github)
                }
            } header: {
                Text("Connections")
            } footer: {
                footer(for: github)
            }
            .onAppear { presence.onScreen = true }
            .onDisappear { presence.onScreen = false }
            .confirmationDialog("Disconnect GitHub?", isPresented: $confirmingDisconnect, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive, action: disconnect)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Kip forgets your GitHub sign-in on your Mac. Your agent can't push or open pull requests until you connect again.")
            }
            .task { google = try? await store.google() }

            if let google {
                Section {
                    googleRow(for: google)
                } footer: {
                    googleFooter(for: google)
                }
                .confirmationDialog("Disconnect Google?", isPresented: $confirmingGoogleDisconnect, titleVisibility: .visible) {
                    Button("Disconnect", role: .destructive, action: disconnectGoogle)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Kip forgets your Google sign-in on your Mac and asks Google to end it. Your agent can't read your mail or calendar until you connect again.")
                }
            }
        }
    }

    @MainActor
    static func load(from store: ChatStore) async -> GitHubConnection? {
        guard store.isConnected else { return nil }
        return try? await store.gitHub()
    }

    // MARK: Rows

    @ViewBuilder
    private func row(for github: GitHubConnection) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("GitHub")
                Text(subtitle(for: github))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            trailing(for: github)
        }
    }

    @ViewBuilder
    private func trailing(for github: GitHubConnection) -> some View {
        switch github.state {
        case .notConnected, .needsSignIn:
            Button(github.state == .needsSignIn ? LocalizedStringKey("Sign In…") : LocalizedStringKey("Connect…"), action: connect)
                .disabled(working)
        case .signingIn:
            if let code = github.signIn {
                Button("Show Code…") { signIn = code }
            } else {
                ProgressView().controlSize(.small)
            }
        case .connected:
            #if os(macOS)
            Button("Disconnect…", role: .destructive) { confirmingDisconnect = true }
                .buttonStyle(.borderless)
                .disabled(working)
            #else
            EmptyView()
            #endif
        case .notSetUp, .unknown:
            EmptyView()
        }
    }

    private func subtitle(for github: GitHubConnection) -> String {
        switch github.state {
        case .connected:
            if let account = github.account {
                if let name = github.accountName, !name.isEmpty { return "\(name) (\(account))" }
                return account
            }
            return String(localized: "Connected")
        case .signingIn: return String(localized: "Waiting for you on GitHub")
        case .needsSignIn: return String(localized: "Sign in again to keep using GitHub")
        case .notConnected: return String(localized: "Repositories and pull requests")
        case .notSetUp, .unknown: return String(localized: "Not available yet")
        }
    }

    @ViewBuilder
    private func repositories(for github: GitHubConnection) -> some View {
        if github.repositories.isEmpty {
            Text("No repositories chosen yet")
                .foregroundStyle(.secondary)
        } else {
            DisclosureGroup {
                ForEach(github.repositories, id: \.self) { repo in
                    Label {
                        Text(verbatim: repo)
                    } icon: {
                        Image(systemName: "book.closed")
                    }
                }
            } label: {
                LabeledContent("Repositories", value: github.repositories.count.formatted())
            }
        }
        if let choose = github.chooseRepositoriesURL {
            Button("Choose Repositories on GitHub…") { openURL(choose) }
        }
        Button("Check for Changes", action: refresh)
            .disabled(working)
    }

    @ViewBuilder
    private func footer(for github: GitHubConnection) -> some View {
        if let problem {
            Text(problem).foregroundStyle(.red)
        } else if github.state == .notSetUp {
            Text("GitHub will be available in a coming update.")
        } else if let error = github.problem, !github.isConnected {
            Text(error).foregroundStyle(.secondary)
        } else if github.isConnected {
            Text("Your agent can work only in the repositories you choose. It asks you before it pushes or opens a pull request, and only you can merge.")
        } else {
            Text("Let your agent push branches and open pull requests in the repositories you choose. It asks you first each time.")
        }
    }

    // MARK: Google

    @ViewBuilder
    private func googleRow(for google: GoogleConnection) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "envelope.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Color.blue, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Google")
                Text(googleSubtitle(for: google))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            switch google.state {
            case .notConnected, .needsSignIn, .signingIn:
                Button(google.state == .needsSignIn ? LocalizedStringKey("Sign In…") : LocalizedStringKey("Connect…"), action: connectGoogle)
                    .disabled(working)
            case .connected:
                #if os(macOS)
                Button("Disconnect…", role: .destructive) { confirmingGoogleDisconnect = true }
                    .buttonStyle(.borderless)
                    .disabled(working)
                #else
                EmptyView()
                #endif
            case .notSetUp, .unknown:
                EmptyView()
            }
        }
    }

    private func googleSubtitle(for google: GoogleConnection) -> String {
        switch google.state {
        case .connected:
            let services = google.sharedServices
            if let account = google.account { return "\(account) · \(services)" }
            return services
        case .signingIn: return String(localized: "Waiting for you on Google")
        case .needsSignIn: return String(localized: "Sign in again to keep using Gmail and Calendar")
        case .notConnected: return String(localized: "Gmail and Calendar")
        case .notSetUp, .unknown: return String(localized: "Not available yet")
        }
    }

    @ViewBuilder
    private func googleFooter(for google: GoogleConnection) -> some View {
        if let googleProblem {
            Text(googleProblem).foregroundStyle(.red)
        } else if google.state == .notSetUp {
            Text("Gmail and Calendar will be available in a coming update.")
        } else if let error = google.problem, !google.isConnected {
            Text(error).foregroundStyle(.secondary)
        } else if google.isConnected {
            Text("Your agent can read your mail and calendar and write drafts. It asks you each time before it sends an email, moves one to the trash, or adds, changes or deletes an event.")
        } else {
            Text("Let your agent read your mail and calendar. It asks you first before it sends anything or changes your calendar.")
        }
    }

    /// Opens Google's page in the system sign-in sheet, then hands the address Google sends
    /// back to your Mac, which finishes the sign-in. Kip never sees a Google token.
    private func connectGoogle() {
        working = true
        googleProblem = nil
        Task { @MainActor in
            defer { working = false }
            do {
                let started = try await store.startGoogleSignIn()
                google = started
                guard let page = started.signIn else {
                    googleProblem = started.problem ?? String(localized: "Google didn't start the sign-in. Try again.")
                    return
                }
                let callback: URL
                do {
                    callback = try await webAuthenticationSession.authenticate(using: page.url, callbackURLScheme: page.callbackScheme, preferredBrowserSession: .shared)
                } catch {
                    google = (try? await store.cancelGoogleSignIn()) ?? google
                    if (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin {
                        googleProblem = String(localized: "The Google sign-in didn't finish. Try again.")
                    }
                    return
                }
                google = try await store.finishGoogleSignIn(callback: callback)
            } catch {
                googleProblem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func disconnectGoogle() {
        working = true
        googleProblem = nil
        Task { @MainActor in
            defer { working = false }
            do {
                google = try await store.disconnectGoogle()
            } catch {
                googleProblem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    // MARK: Actions

    private func connect() {
        let presence = presence
        run {
            let status = try await store.startGitHubSignIn()
            github = status
            guard presence.onScreen else { return }
            signIn = status.signIn
        }
    }

    private func refresh() {
        run { github = try await store.refreshGitHubRepositories() }
    }

    private func disconnect() {
        run { github = try await store.disconnectGitHub() }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        working = true
        problem = nil
        Task { @MainActor in
            do {
                try await action()
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }
}

/// The code to type on GitHub, with Copy and Open GitHub. Closes by itself once GitHub says
/// you're signed in.
struct GitHubCodeSheet: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.openURL) private var openURL
    let signIn: GitHubConnection.SignIn
    /// Called with the latest status when done, or nil when you cancel.
    let done: (GitHubConnection?) -> Void

    @State private var copied = false
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Connect GitHub")
                .font(.title2.weight(.semibold))
            Text("Open GitHub, sign in if it asks, and enter this code.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            Text(verbatim: signIn.code)
                .font(.system(.largeTitle, design: .monospaced).weight(.semibold))
                .textSelection(.enabled)
                .accessibilityLabel(Text(verbatim: signIn.code.map(String.init).joined(separator: " ")))

            HStack(spacing: 12) {
                Button {
                    Clipboard.copy(signIn.code)
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy Code", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    Clipboard.copy(signIn.code)
                    openURL(signIn.url)
                } label: {
                    Text("Open GitHub").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)

            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Waiting for GitHub…")
                    .foregroundStyle(.secondary)
            }
            .font(.footnote)

            if let problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            Button("Cancel", role: .cancel) {
                Task {
                    let status = try? await store.cancelGitHubSignIn()
                    done(status)
                }
            }
        }
        .padding(24)
        #if os(macOS)
        .frame(width: 380)
        #endif
        .task { await waitForGitHub() }
    }

    /// Asks your Mac every few seconds until GitHub says yes, says no, or the code runs out.
    private func waitForGitHub() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))
            guard let status = try? await store.gitHub() else { continue }
            switch status.state {
            case .connected:
                done(status)
                return
            case .signingIn:
                continue
            default:
                problem = status.problem ?? String(localized: "GitHub didn't finish connecting. Try again.")
                return
            }
        }
    }
}

extension View {
    /// Shows the Connect GitHub code sheet over this view while signIn holds a code. Put it
    /// on the Form that holds ConnectionsSection, never on the section itself.
    func gitHubCodeSheet(signIn: Binding<GitHubConnection.SignIn?>, github: Binding<GitHubConnection?>) -> some View {
        modifier(GitHubCodeSheetPresenter(signIn: signIn, github: github))
    }
}

private struct GitHubCodeSheetPresenter: ViewModifier {
    @Environment(ChatStore.self) private var store
    @Binding var signIn: GitHubConnection.SignIn?
    @Binding var github: GitHubConnection?

    func body(content: Content) -> some View {
        content.sheet(item: $signIn) { code in
            GitHubCodeSheet(signIn: code) { result in
                signIn = nil
                if let result { github = result }
                Task { github = await ConnectionsSection.load(from: store) ?? github }
            }
            .environment(store)
        }
    }
}

/// Tracks whether the Connections section is on screen, shared with a Connect request
/// that's still waiting for your Mac.
@MainActor
private final class Presence {
    var onScreen = true
}

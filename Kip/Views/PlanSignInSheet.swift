import AuthenticationServices
import KipKit
import SwiftUI
import UniformTypeIdentifiers

/// Signs you in to a plan of your own, on any of your devices (kip#137). The service's page opens
/// over Kip and goes away again; the Mac that runs Kip finishes and keeps the sign-in.
///
/// Claude's page gives a code, which you copy and paste here. ChatGPT and Grok take a code that
/// Kip has already copied for you.
@MainActor
struct PlanSignInSheet: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    private let plan: ModelPlan
    private let onSignedIn: () -> Void
    private let chooseAnother: (() -> Void)?
    @State private var flow: PlanSignInFlow
    @State private var page = ServicePage()

    /// `chooseAnother`: where the sheet was opened from a list of plans.
    init(plan: ModelPlan, store: ChatStore, onSignedIn: @escaping () -> Void = {}, chooseAnother: (() -> Void)? = nil) {
        self.plan = plan
        self.onSignedIn = onSignedIn
        self.chooseAnother = chooseAnother
        _flow = State(initialValue: PlanSignInFlow(plan: plan.id, service: store))
    }

    var body: some View {
        NavigationStack {
            content
                .padding(24)
                .frame(maxWidth: 480, maxHeight: .infinity)
                .toolbar {
                    if flow.step != .done {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(flow.step == .gettingReady ? "Close" : "Cancel") { dismiss() }
                        }
                    }
                }
        }
        #if os(macOS)
        .frame(width: 420, height: 440)
        #endif
        .interactiveDismissDisabled(isOpenOnTheMac)
        .task { if flow.step == .checking { flow.start() } }
        .onChange(of: flow.step) { _, step in stepped(to: step) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { flow.lookNow() }
        }
        .onDisappear {
            page.close()
            if flow.step == .gettingReady { store.tellWhenReady(plan) }
            flow.close()
        }
        .accessibilityIdentifier("planSignInSheet")
    }

    /// A swipe shouldn't throw away a sign-in that's half done.
    private var isOpenOnTheMac: Bool {
        switch flow.step {
        case .approve, .paste, .finishing, .enter: true
        default: false
        }
    }

    // MARK: The steps

    @ViewBuilder
    private var content: some View {
        switch flow.step {
        case .checking:
            step("person.crop.circle", title: "Sign In to \(plan.name)", text: nil) {
                ProgressView()
            }
        case .gettingReady:
            step("arrow.down.circle", title: "Getting \(plan.name) Ready", text: gettingReady) {
                ProgressView()
            }
        case .needsTheMac:
            step("desktopcomputer", title: "\(plan.name) Isn\u{2019}t Set Up Yet", text: needsTheMac) {
                if !store.isMacOwner {
                    ShareLink(item: String(localized: "Could you add \(plan.name) in Kip on your Mac? It\u{2019}s in Settings, under Coding.")) {
                        Text("Let Them Know…").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                if let chooseAnother {
                    Button("Choose Another Plan") {
                        dismiss()
                        chooseAnother()
                    }
                    .buttonStyle(.borderless)
                }
            }
        case .settingFirst:
            step("switch.2", title: "First, One ChatGPT Setting",
                 text: "In ChatGPT\u{2019}s security settings, turn on device code login. You only do this once.") {
                Button { openURL(Self.chatGPTSettings) } label: { wide("Open ChatGPT Settings") }
                    .buttonStyle(.borderedProminent)
                Button("It\u{2019}s Already On") { flow.settingIsOn() }
                    .buttonStyle(.borderless)
            }
        case .approve:
            step("person.crop.circle", title: "Sign In to \(plan.name)",
                 text: "Approve on \(company) page, then copy the code it gives you. Kip brings you back here.",
                 note: keptOnTheMac) {
                Button { openPage() } label: { wide("Continue") }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("planSignInContinue")
            }
        case .paste(let refused):
            step("key", title: refused ? "That Code Didn\u{2019}t Work" : "One Tap Left",
                 text: refused
                    ? "Copy it from \(company) page again, or start over."
                    : "Paste the code you copied, and \(plan.name) finishes signing you in.",
                 note: timeLeft) {
                // The system's own button: one tap, and no question about allowing it.
                PasteButton(payloadType: String.self) { strings in
                    guard let code = strings.first else { return }
                    Task { @MainActor in flow.paste(code) }
                }
                .labelStyle(.titleOnly)
                if refused {
                    Button("Start Again") { flow.start() }
                        .buttonStyle(.borderless)
                } else {
                    Button("Open \(company) Page Again") { openPage() }
                        .buttonStyle(.borderless)
                }
            }
        case .finishing:
            step("key", title: "One Tap Left", text: "\(plan.name) is finishing signing you in.") {
                ProgressView()
            }
        case .enter(let code):
            step("person.crop.circle", title: "Sign In to \(plan.name)",
                 text: fillsTheCodeIn
                    ? "Check that \(company) page shows this code, then approve."
                    : "Paste this code on \(company) page.",
                 note: keptOnTheMac) {
                VStack(spacing: 4) {
                    Text(code)
                        .font(.system(.title, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .accessibilityLabel("Code \(code)")
                    Text("Copied for you")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("It closes by itself when you\u{2019}re signed in.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, 8)
                Button { openPage() } label: { wide("Open \(company) Page") }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("planSignInOpenPage")
            }
        case .done:
            step("checkmark", color: .green, title: "You\u{2019}re Signed In", text: signedIn) {
                Button { dismiss() } label: { wide("Done") }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        case .ranOut:
            step("clock", color: .secondary, title: "That Took a Little Long",
                 text: "A sign-in stays open for 15 minutes. Start a new one whenever you like.") {
                Button { flow.start() } label: { wide("Start Again") }
                    .buttonStyle(.borderedProminent)
            }
        case .failed(let why):
            step("exclamationmark.triangle", color: .secondary, title: "Kip Couldn\u{2019}t Sign You In", text: LocalizedStringKey(why)) {
                Button { flow.start() } label: { wide("Start Again") }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func step<Actions: View>(
        _ symbol: String,
        color: Color = .accentColor,
        title: LocalizedStringKey,
        text: LocalizedStringKey?,
        note: String? = nil,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(spacing: 0) {
            // Scrolls with large text, while the buttons stay in reach.
            ScrollView {
                VStack(spacing: 10) {
                    Image(systemName: symbol)
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(color)
                        .frame(width: 60, height: 60)
                        .background(.background, in: Circle())
                        .padding(.bottom, 6)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.title2.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    if let text {
                        Text(text).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 14) {
                if let note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actions()
                    .controlSize(.large)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func wide(_ title: LocalizedStringKey) -> some View {
        Text(title).frame(maxWidth: .infinity)
    }

    // MARK: Words

    /// Whose page opens: "Claude's", "OpenAI's", "xAI's", "Google's".
    private var company: String {
        switch plan.id {
        case "codex": String(localized: "OpenAI\u{2019}s")
        case "grok": String(localized: "xAI\u{2019}s")
        case "agy": String(localized: "Google\u{2019}s")
        default: String(localized: "\(plan.name)\u{2019}s")
        }
    }

    private var keptOnTheMac: String {
        store.isMacOwner
            ? String(localized: "Your sign-in is kept on your Mac. Kip never sees your password.")
            : String(localized: "Your sign-in is kept on the Mac that runs Kip, and only your Kip uses it. Kip never sees your password.")
    }

    private var gettingReady: LocalizedStringKey {
        store.isMacOwner
            ? "Your Mac is downloading what this plan needs. You can close this, and Kip tells you when it\u{2019}s ready."
            : "The Mac that runs Kip is downloading what this plan needs. You can close this, and Kip tells you when it\u{2019}s ready."
    }

    private var needsTheMac: LocalizedStringKey {
        store.isMacOwner
            ? "Add it in Kip on your Mac, in Settings under Coding."
            : "The person who set up Kip has to add it on their Mac first. Kip works as usual until then."
    }

    private var timeLeft: String? {
        flow.until.map { String(localized: "You have until \($0.formatted(date: .omitted, time: .shortened)) to finish.") }
    }

    /// Kip leaves quick questions with the model that already answers, when there is one.
    private var signedIn: LocalizedStringKey {
        store.defaultModel.map { !$0.isOnAPlan } ?? false
            ? "Kip uses your \(plan.name) plan when a job suits it, like code. Quick questions stay as they are."
            : "Kip answers with your \(plan.name) plan now."
    }

    /// xAI's page can arrive with the code in it.
    private var fillsTheCodeIn: Bool {
        guard case .enter(let code) = flow.step, let page = flow.page else { return false }
        return page.query()?.localizedCaseInsensitiveContains(code) == true
    }

    private static let chatGPTSettings = URL(string: "https://chatgpt.com/#settings/Security")!

    // MARK: The service's page

    private func openPage() {
        guard let url = flow.page else { return }
        if case .enter(let code) = flow.step {
            SignInClipboard.copy(code)
            page.open(url, closesOnCopy: false) {}
        } else {
            page.open(url, closesOnCopy: true) { flow.pageClosed() }
        }
    }

    private func stepped(to step: PlanSignInFlow.Step) {
        switch step {
        case .enter(let code):
            SignInClipboard.copy(code)
        case .done:
            page.close()
            Task {
                await store.plansChanged()
                onSignedIn()
            }
        case .ranOut, .failed:
            page.close()
        default:
            break
        }
    }
}

private extension AgentModel {
    var isOnAPlan: Bool { subscriptionAgentID != nil }
}

/// The clipboard, only as far as signing in needs it: Kip puts a code there, and sees that
/// something was copied, never what.
@MainActor
enum SignInClipboard {
    static var changes: Int {
        #if os(iOS)
        UIPasteboard.general.changeCount
        #else
        NSPasteboard.general.changeCount
        #endif
    }

    static func copy(_ text: String) {
        #if os(iOS)
        // Not to your other devices, and gone when the sign-in has run out.
        UIPasteboard.general.setItems([[UTType.plainText.identifier: text]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(15 * 60)])
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

/// A service's own page, in the system's sign-in sheet: it knows who's signed in to Safari, and
/// Kip can't see into it. Unlike a link opened in a browser, Kip can close it again.
@MainActor
final class ServicePage: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var watching: Task<Void, Never>?

    /// `closed` runs once, however the page went away. With `closesOnCopy`, copying something on
    /// the page closes it.
    func open(_ url: URL, closesOnCopy: Bool, closed: @escaping @MainActor () -> Void) {
        close()
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: SignInReturn.scheme) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.session != nil else { return }
                self.forget()
                closed()
            }
        }
        session.presentationContextProvider = self
        self.session = session
        guard session.start() else {
            forget()
            closed()
            return
        }
        guard closesOnCopy else { return }
        let before = SignInClipboard.changes
        watching = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                if SignInClipboard.changes != before {
                    self?.close()
                    closed()
                    return
                }
            }
        }
    }

    func close() {
        let open = session
        forget()
        open?.cancel()
    }

    private func forget() {
        watching?.cancel()
        watching = nil
        session = nil
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        #if os(iOS)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.keyWindow ?? ASPresentationAnchor()
        #else
        return NSApp.keyWindow ?? ASPresentationAnchor()
        #endif
    }
}

extension View {
    /// Signs in to `plan` when it's set. On the owner's own Mac that's the window with every way
    /// the service offers; anywhere else it's the short one.
    func planSignIn(_ plan: Binding<ModelPlan?>, signedIn: @escaping () -> Void = {}, chooseAnother: (() -> Void)? = nil) -> some View {
        modifier(PlanSignInPresenter(plan: plan, signedIn: signedIn, chooseAnother: chooseAnother))
    }
}

private struct PlanSignInPresenter: ViewModifier {
    @Environment(ChatStore.self) private var store
    @Binding var plan: ModelPlan?
    let signedIn: () -> Void
    let chooseAnother: (() -> Void)?

    func body(content: Content) -> some View {
        content.sheet(item: $plan) { plan in
            #if os(macOS)
            if store.isMacOwner {
                SignInSheet(
                    agent: CodingAgent(id: plan.id, name: SubscriptionSignInRequirement.agentDisplayName(for: plan.id)),
                    preferredMethod: SubscriptionSignInRequirement.preferredMethodID(for: plan.id),
                    refused: true,
                    plan: plan.name,
                    onSignedIn: {
                        Task { await store.plansChanged() }
                        signedIn()
                    }
                )
                .environment(store)
            } else {
                PlanSignInSheet(plan: plan, store: store, onSignedIn: signedIn, chooseAnother: chooseAnother)
                    .environment(store)
            }
            #else
            PlanSignInSheet(plan: plan, store: store, onSignedIn: signedIn, chooseAnother: chooseAnother)
                .environment(store)
            #endif
        }
    }
}

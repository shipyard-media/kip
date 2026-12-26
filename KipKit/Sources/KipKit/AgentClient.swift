import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why a request to your Mac's agent failed, worded for the person reading it: it never
/// names the pieces the agent is built from. English for now; the app's String Catalog covers
/// the views.
public enum AgentError: LocalizedError, Equatable, Sendable {
    case notConnected
    /// The agent doesn't know this device's token (it was removed, or never paired).
    case unauthorized
    /// Only the Mac that runs the agent may do this (managing paired devices).
    case notAllowed
    /// The pairing code is wrong, used already, or out of date.
    case badCode
    case unreachable(String)
    /// The Mac is on Kip's private network, and this device isn't signed in to it yet.
    case privateNetworkOff
    /// A pairing link that points at the Mac itself (`127.0.0.1`), which no other device can
    /// reach. Kip on an older Mac made these.
    case unreachableLink
    /// The Mac's agent is too old to sign coding agents in from Kip.
    case signInUnavailable
    /// A coding agent subscription needs to be signed in before running this model.
    case subscriptionSignInRequired(agent: String, message: String)
    case server(Int, String)
    case badResponse
    case missingHeadCommit
    case mergeNotConfirmed
    /// Your Mac's agent is too old to take photos and files.
    case attachmentsUnsupported
    case attachmentTooLarge
    /// It looks like a private key or certificate, which never leaves your devices.
    case attachmentPrivate
    case attachmentEmpty
    /// The agent on your Mac is too old for this.
    case needsUpdate
    /// A client_message_id conflicted with a different message already sent.
    case clientMessageIDConflict

    public var errorDescription: String? {
        switch self {
        case .notConnected:
            return "Kip isn't paired with your Mac yet."
        case .unauthorized:
            return "This device isn't paired with your Mac anymore. Pair it again from Kip on your Mac."
        case .notAllowed:
            return "Only Kip on your Mac can do that."
        case .badCode:
            return "That pairing code has expired or was already used. Show a new code on your Mac and try again."
        case .unreachable(let detail):
            return "Kip can't reach your Mac. " + detail
        case .privateNetworkOff:
            return "To reach your Mac from anywhere, sign in to Tailscale in Kip's Settings with the same account as your Mac."
        case .unreachableLink:
            return "This code only works on your Mac itself. Update Kip on your Mac, then show a new code."
        case .signInUnavailable:
            return "Update Kip on this Mac to sign coding agents in from here."
        case .subscriptionSignInRequired(let agent, _):
            return "Sign in to \(SubscriptionSignInRequirement.agentDisplayName(for: agent)) to use this model."
        case .server(_, let message):
            return AgentWords.error(message)
        case .missingHeadCommit:
            return "Your Mac didn't provide the head commit for this pull request. Open it on GitHub to merge."
        case .mergeNotConfirmed:
            return "GitHub didn't confirm that this pull request was merged."
        case .badResponse:
            return "Your Mac sent something Kip doesn't understand. Updating Kip on both devices may help."
        case .attachmentsUnsupported:
            return "Your Mac can't take photos or files yet. Updating Kip on your Mac may help."
        case .attachmentTooLarge:
            return "That's too big to send. Photos can be up to 20 MB, videos up to 100 MB and other files up to 50 MB."
        case .attachmentPrivate:
            return "That looks like a private key or certificate, so Kip didn't send it."
        case .attachmentEmpty:
            return "That file is empty."
        case .needsUpdate:
            return "Kip on your Mac needs an update for this."
        case .clientMessageIDConflict:
            return "That message couldn\u{2019}t be sent. Try sending it again."
        }
    }

    /// A request that never got an answer, in plain words with what to do: never the system's
    /// own wording ("A server with the specified hostname could not be found"), which says
    /// nothing a person can act on. `address` is where Kip was going: this Mac's own agent
    /// (a loopback address) or a Mac elsewhere.
    public static func couldNotReach(_ error: URLError, at address: URL) -> AgentError {
        .unreachable(reason(for: error.code, onThisMac: PrivateNetworkAddress.isLoopback(address),
                            fromAnotherLogin: FamilyMembership().joinedAnotherLogin))
    }

    /// `fromAnotherLogin`: this Mac login joined the Kip another login on this Mac runs, so
    /// the agent is only there while that login is.
    static func reason(for code: URLError.Code, onThisMac: Bool, fromAnotherLogin: Bool = false) -> String {
        switch code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive:
            return "This device is offline. Check Wi-Fi or cellular data, then try again."
        default:
            if onThisMac && fromAnotherLogin {
                return "Kip runs in another login on this Mac, so it only works while that login stays logged in. Switching users is fine, but logging out of it stops Kip for everyone on this Mac."
            }
            if onThisMac && LocalServicesActivity.comingUp {
                return "Kip is restarting its services on this Mac and reconnects by itself in a moment."
            }
            return onThisMac
                ? "Kip's agent on this Mac isn't answering. Quit Kip and open it again."
                : "Make sure your Mac is on, awake and connected to the internet, then try again."
        }
    }
}

/// Whether Kip on this Mac is starting or restarting its own helpers right now, so a request
/// to its agent that goes unanswered meanwhile isn't a reason to quit Kip (kip#150). Set by
/// `LocalDaemonManager`; read wherever an error is worded.
public enum LocalServicesActivity {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var value = false

    public static var comingUp: Bool {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}

/// The calls Kip makes. `ChatStore` talks to this, so previews and tests can stand in a fake.
public protocol AgentService: Sendable {
    func profile() async throws -> UserProfile?
    func setProfile(displayName: String?) async throws -> UserProfile
    func health() async throws -> AgentHealth
    func conversations() async throws -> [ConversationSummary]
    func createConversation() async throws -> String
    func createConversation(
        title: String?,
        alias: String?,
        message: CreateConversationMessage?
    ) async throws -> CreatedConversation
    func history(_ conv: String) async throws -> ConversationHistory
    /// The words behind a reply's steps (its plan, notes and thoughts), by step id. They're not
    /// part of the history, so opening a conversation stays quick.
    func stepTexts(run: String) async throws -> [String: String]
    /// Names a conversation; nil or blank goes back to the agent's name for it. Returns the
    /// conversation as it is now.
    func renameConversation(_ conv: String, to title: String?) async throws -> ConversationSummary
    /// Stops anything running in it, then deletes it from your Mac and every device.
    func deleteConversation(_ conv: String) async throws
    /// Saves the list's order, top first. Returns the list as it is now.
    func reorderConversations(_ ids: [String]) async throws -> [ConversationSummary]
    /// Posts a message; returns the run it started.
    func send(_ text: String, to conv: String) async throws -> String
    /// Gives your Mac a photo or file for a message you're about to send in `conv`.
    func upload(_ attachment: OutgoingAttachment, to conv: String) async throws -> Attachment
    /// Posts a message with photos and files already uploaded; returns the run it started.
    func send(_ text: String, attachments: [String], to conv: String) async throws -> String
    /// Posts a message with optional attachments; returns the run id and whether it was queued
    /// behind an active run.
    func sendMessage(_ text: String, attachments: [String], to conv: String) async throws -> SendReceipt
    /// Posts a message with idempotency key and mode; returns the disposition receipt.
    func sendMessage(
        _ text: String,
        attachments: [String],
        clientMessageID: String?,
        mode: SendMode?,
        to conv: String
    ) async throws -> SendReceipt
    /// A photo or file from a conversation, as it was sent.
    func attachmentData(_ id: String, in conv: String) async throws -> Data
    /// The media, files and links shared in a conversation, newest first, for the inspector.
    /// `kind` and `query` narrow it on your Mac. A Mac too old to list them answers 404 or 405
    /// (`AgentError.server`), and Kip finds them in the conversation itself instead.
    func assets(_ conv: String, kind: AssetQueryKind?, query: String?) async throws -> ConversationAssets
    func cancel(run: String) async throws
    func approvals() async throws -> [Approval]
    func approve(_ id: String) async throws
    func deny(_ id: String) async throws
    func answer(_ id: String, with text: String) async throws
    /// planloopd's live events, reconnecting as needed, until the task is cancelled.
    func events() -> AsyncStream<AgentStreamUpdate>
    /// The devices paired with your Mac. Only the Mac itself may ask (`AgentError.notAllowed`).
    func devices() async throws -> [PairedDevice]
    /// A new one-time code for pairing another device. Only the Mac itself may ask.
    func newPairingCode() async throws -> PairingOffer
    func removeDevice(_ id: String) async throws
    /// Whose space this device works in, and whether it may add people (the owner's Mac).
    func me() async throws -> KipMe
    /// Everyone with a space on the Mac, by name, and which model each family member gets.
    func family() async throws -> KipFamily
    /// Gives someone a space of their own on the Mac, with a code for their first device.
    /// Only the owner's Mac may. `alias` is the model their Kip answers with; nil lets the Mac
    /// pick one.
    func addPerson(named name: String, alias: String?) async throws -> NewKipPerson
    /// The model a family member's Kip answers with from now on.
    func setModel(_ alias: String?, forPerson id: String) async throws
    /// Their devices stop working at once; their conversations and files stay on the Mac.
    func removePerson(_ id: String) async throws
    /// A code for another of that person's devices, such as their iPhone.
    func newPairingCode(forPerson id: String) async throws -> PairingOffer
    /// A code for Kip in your own Mac login, when Kip runs in a Mac login of its own: that Kip
    /// joins as you and can change everything this Mac's Kip can. Only the Mac itself may ask.
    func newOwnLoginCode() async throws -> PairingOffer
    /// Allow a website for good ("Always Allow"), not only for this run. Only a `.site` ask
    /// takes `always`; for anything else it is the same as `approve(_:)`.
    func approve(_ id: String, always: Bool) async throws
    /// Allow a command on a Mac this iPhone was linked to, with the proof that Mac checks.
    func approve(_ id: String, proof: String) async throws
    /// The same for every ordinary command in this chat. `proof` as above, or nil on the Mac itself
    /// and where Kip's agent can vouch.
    func approve(_ id: String, proof: String?, chat: ChatGrant) async throws
    /// Allow an install and have that software in every chat from now on.
    func approveForEveryChat(_ id: String) async throws
    /// Kip asks before each command in this chat again.
    func askAboutCommands(in conv: String) async throws
    /// The websites you always allow, like "linkedin.com", sorted.
    func allowedSites() async throws -> [String]
    /// Today's model use and the daily limit.
    func usage() async throws -> UsageSummary
    /// The daily limit, in tokens, for every day. nil goes back to the standard limit.
    func setDailyLimit(_ tokens: Int?) async throws -> UsageSummary
    /// More tokens for today only.
    func raiseDailyLimit(by tokens: Int) async throws -> UsageSummary
    /// How much one request may use before Kip asks, in dollars. nil: no limit.
    func setRequestLimit(_ usd: Double?) async throws -> UsageSummary
    /// Stop allowing a website; the agent asks again the next time it wants it.
    func removeAllowedSite(_ site: String) async throws
    /// The kinds of software you chose Always Allow for, like Node packages.
    func allowedSoftware() async throws -> [AllowedSoftware]
    /// Ask again before installing that kind of software.
    func removeAllowedSoftware(_ kind: String) async throws
    /// Online services the agent can use (remote MCP servers your Mac keeps).
    func connectors() async throws -> ConnectorList
    /// Adds or replaces one. Leave `token` nil to keep the current one while the address stays
    /// the same. Only the Mac itself may ask.
    func saveConnector(name: String, url: String, token: String?) async throws -> ConnectorList
    /// Removes one: your Mac asks the service to end the sign-in, and forgets it.
    func removeConnector(_ name: String) async throws -> ConnectorList
    /// Starts signing in to a listed service, or to a connector your Mac has. The service sends
    /// the browser back to `address` on this device.
    func startConnectorSignIn(_ name: String, returningTo address: URL) async throws -> ConnectorList
    /// Hands the Mac the address the browser came back to. The Mac checks it and signs in.
    func finishConnectorSignIn(_ name: String, callback: String) async throws -> ConnectorList
    func cancelConnectorSignIn(_ name: String) async throws -> ConnectorList
    /// What the agent knows how to do well: the skills that come with Kip and yours.
    func skills() async throws -> SkillList
    /// Turns one on or off, from your next message on. Any paired device may.
    func setSkill(_ name: String, on: Bool) async throws -> SkillList
    /// Removes one you saved, or your version of one that comes with Kip.
    func removeSkill(_ name: String) async throws -> SkillList
    /// Reminders and scheduled tasks: those waiting, and those that ended this week.
    func schedule() async throws -> [ScheduledItem]
    /// You're done with a reminder that went off, on every device.
    func finishReminder(_ id: String) async throws
    /// A reminder that went off goes off again in a while.
    func moveReminder(_ id: String, minutes: Int) async throws
    /// Cancels one that's still waiting. Gone already: no error.
    func cancelScheduled(_ id: String) async throws

    /// Ticks a thing in a list in one of the replies, or takes the tick off.
    func tick(_ tick: Tick, in conv: String) async throws
    /// What the agent made in every conversation, newest first. `before` is an earlier page's `next`.
    func made(before: String?) async throws -> MadePage
    /// When you last looked at Kip on any device. nil: never said.
    func lastLooked() async throws -> Date?
    /// You looked just now.
    func look() async throws
    /// This device has the conversation on screen, so your others needn't notify you about it.
    func seen(_ conv: String) async throws

    // What the agent made (see `AgentPreview`).

    /// A file from the project folder on your Mac. `range` is an HTTP Range value
    /// (`bytes=0-`), for video. A refusal comes back as a `ProjectFile` with its status, so the
    /// viewer can say why in its own words. `conv` is the conversation whose folder it's in; nil
    /// for the shared folder.
    func projectFile(_ path: String, in conv: String?, range: String?) async throws -> ProjectFile
    /// The picture your Mac took of a page it checked.
    func previewPicture(_ id: String) async throws -> Data
    /// A cart Kip filled: its page and the store's cookies, so you can open the same cart.
    func cartHandoff(_ id: String, in conv: String) async throws -> CartHandoff
    /// A 24-hour link to a page's folder that a browser on your other devices can open. Only
    /// the Mac itself may ask. `conv` as in `projectFile`.
    func share(_ path: String, in conv: String?) async throws -> SharedLink
    func stopSharing(_ id: String) async throws
    /// The next page the agent wants Kip on the Mac to look at, or nil when none came in a
    /// while. Only the Mac itself may ask.
    func nextPageCheck() async throws -> PageCheckRequest?
    /// The next thing the agent asks of Kip on this Mac, or nil when nothing came in a while.
    func nextMacJob(_ hello: MacHello) async throws -> MacJob?
    /// What came of one: a JSON object.
    func reportMacJob(_ id: String, result: Data) async throws
    /// What Kip on the Mac saw, with the picture it took.
    func reportPageCheck(_ id: String, result: PageCheckResult, picture: Data?) async throws
    /// The models your Mac can answer with, and the default.
    func models() async throws -> ModelList
    /// The app-wide default for conversations that don't keep a model of their own.
    func setDefaultModel(_ alias: String?) async throws
    /// The model one conversation uses from its next message. nil: follow the default.
    func setModel(_ alias: String?, for conv: String) async throws
    /// GitHub as your Mac sees it. A Mac too old to know about connections answers 404.
    func gitHub() async throws -> GitHubConnection
    /// Asks GitHub for a code to type on github.com/login/device.
    func startGitHubSignIn() async throws -> GitHubConnection
    func cancelGitHubSignIn() async throws -> GitHubConnection
    /// Forgets the sign-in on your Mac. Only the Mac itself may ask.
    func disconnectGitHub() async throws -> GitHubConnection
    /// Reads again which repositories you chose for Kip on GitHub.
    func refreshGitHubRepositories() async throws -> GitHubConnection
    /// Gmail and Google Calendar as your Mac sees them. A Mac too old to know answers 404.
    func google() async throws -> GoogleConnection
    /// A Google sign-in page to open; the Mac keeps what it needs to finish.
    func startGoogleSignIn() async throws -> GoogleConnection
    /// Hands the Mac the address Google sent Kip back to. The Mac checks it and signs in.
    func finishGoogleSignIn(callback: URL) async throws -> GoogleConnection
    func cancelGoogleSignIn() async throws -> GoogleConnection
    /// Forgets the sign-in on your Mac and asks Google to end it. Only the Mac itself may ask.
    func disconnectGoogle() async throws -> GoogleConnection
    func pullRequest(_ ref: PullRequestRef) async throws -> PullRequestStatus
    /// Apple Contacts, Notes and Reminders on your Mac. A Mac too old to know them answers 404.
    func appleConnections() async throws -> AppleConnections
    /// Turns one on or off for the agent's next run. Any paired device may.
    func setAppleConnection(_ kind: AppleConnections.Kind, enabled: Bool) async throws -> AppleConnections
    /// Merges it on GitHub. Kip calls this only when you tap Merge.
    func merge(_ ref: PullRequestRef, sha: String) async throws
    /// The coding agents your Mac can run, and which are on it.
    func codingAgents() async throws -> CodingAgentList
    /// Downloads one of them. Only the Mac itself may ask; it carries on in the background.
    func addCodingAgent(_ id: String) async throws
    /// Adds an agent from a recipe nobody has checked, once the person has agreed to that.
    func addUncheckedCodingAgent(recipe: String) async throws
    /// Downloads its newest release.
    func updateCodingAgent(_ id: String) async throws
    /// Removes it from your Mac. Its sign-in stays.
    func removeCodingAgent(_ id: String) async throws
    /// Which added agent does coding work when you don't name one. Any paired device may
    /// choose; nil goes back to your Mac's own setting.
    func setDefaultAgent(_ id: String?) async throws
    /// Change on Kip's settings card in `conv`: your Mac applies the changes it offered there.
    func applySettingsOffer(_ id: String, in conv: String) async throws -> SettingsOfferResult
    /// Not Now on a model Kip suggested in `conv`.
    func dismissModelOffer(_ id: String, in conv: String) async throws
    /// Not Now on Kip's settings card in `conv`.
    func dismissSettingsOffer(_ id: String, in conv: String) async throws
    /// How an agent is signed in, and the ways it can be. Kip on the Mac only.
    func signInStatus(_ id: String) async throws -> SignInStatus
    /// Saves a key or token on your Mac. Kip on the Mac only; it goes to this Mac itself and
    /// never across the network.
    func signIn(_ id: String, method: String, value: String) async throws -> SignInChange
    /// Starts an account sign-in on your Mac; the status then shows a page and a code.
    func startAccountSignIn(_ id: String, method: String) async throws -> SignInStatus
    /// Submits a pasted authorization code for an in-flight subscription sign-in.
    func submitSignInCode(_ id: String, method: String, code: String) async throws -> SignInStatus
    /// Forgets a saved key or token, or signs out of the account.
    func signOut(_ id: String, method: String) async throws -> SignInChange
    /// Forgets a saved key/token or cancels an in-flight sign-in without wiping an existing session.
    func signOut(_ id: String, method: String, cancelOnly: Bool) async throws -> SignInChange
    /// The plans of the person using this device: never anyone else's. Any paired device may ask.
    /// A Mac too old to know them answers 404.
    func ownPlans() async throws -> [OwnPlan]
    /// Adds to the Mac what a plan signs in with; `ownPlans()` shows when it's there.
    func addPlanTool(_ id: String) async throws
    func planSignIn(_ id: String) async throws -> PlanSignIn
    /// Starts signing in on the Mac, or shows the sign-in under way.
    func startPlanSignIn(_ id: String) async throws -> PlanSignIn
    /// Hands over the code the service's page gave.
    func finishPlanSignIn(_ id: String, code: String) async throws -> PlanSignIn
    /// Stops a sign-in under way. One that's finished stays.
    func cancelPlanSignIn(_ id: String) async throws
    func signOutOfPlan(_ id: String) async throws
    /// Not Now on the offer of a plan: never again, on any device.
    func answerPlanOffer() async throws
    /// Does a request that stopped at a plan's limit once the plan is ready again.
    func doItLater(plan: String, run: String, in conv: String) async throws
    /// The model services that take a key, and whether your Mac has one for each. Never a key.
    /// A Mac too old to know them, or that isn't yours, refuses.
    func modelKeys() async throws -> [ModelKey]
    /// Saves a service's key on your Mac, with no coding agent involved. Kip on the Mac only;
    /// like a sign-in, it never crosses the network.
    func saveModelKey(_ id: String, value: String) async throws -> ModelKeyChange
    /// Forgets a service's key, for conversations and coding agents alike.
    func removeModelKey(_ id: String) async throws -> ModelKeyChange
    /// The service Kip looks things up with. Its key is one of `modelKeys()`.
    func webSearch() async throws -> WebSearchChoice
    /// Picks another, from the next search on.
    func setWebSearch(_ provider: String) async throws -> WebSearchChoice
    /// What Kip's assistant may reach, and what a Mac set up earlier still lacks.
    func siteAccess() async throws -> SiteAccess
    /// Ask about new websites, or open any. Kip on the owner's Mac only.
    func setNewSites(_ choice: NewSitesChoice) async throws -> SiteAccess
    /// Lets the assistant use everything `SiteAccess.update` names, at once. Kip on the owner's
    /// Mac only.
    func updateAccess() async throws -> SiteAccess
    /// Kip on the Mac's latest Doctor report, and the fixes waiting for it.
    func doctor() async throws -> DoctorSnapshot
    /// Kip on the Mac hands over its Doctor report; `handled` lists requests it ran.
    func publishDoctor(_ report: DoctorReport, handled: [String]) async throws -> DoctorSnapshot
    /// Asks Kip on the Mac to run a fix its Doctor offers this device.
    func requestDoctorFix(_ fix: String) async throws
}

public extension AgentService {
    func stepTexts(run: String) async throws -> [String: String] { [:] }

    func upload(_ attachment: OutgoingAttachment, to conv: String) async throws -> Attachment {
        throw AgentError.attachmentsUnsupported
    }

    func send(_ text: String, attachments: [String], to conv: String) async throws -> String {
        guard attachments.isEmpty else { throw AgentError.attachmentsUnsupported }
        return try await send(text, to: conv)
    }

    func sendMessage(_ text: String, attachments: [String], to conv: String) async throws -> SendReceipt {
        let run: String
        if attachments.isEmpty {
            run = try await send(text, to: conv)
        } else {
            run = try await send(text, attachments: attachments, to: conv)
        }
        return SendReceipt(run: run, queued: false)
    }

    func sendMessage(
        _ text: String,
        attachments: [String],
        clientMessageID: String?,
        mode: SendMode?,
        to conv: String
    ) async throws -> SendReceipt {
        try await sendMessage(text, attachments: attachments, to: conv)
    }

    func createConversation(
        title: String?,
        alias: String?,
        message: CreateConversationMessage?
    ) async throws -> CreatedConversation {
        guard message == nil else { throw AgentError.needsUpdate }
        let id = try await createConversation()
        return CreatedConversation(id: id)
    }

    func attachmentData(_ id: String, in conv: String) async throws -> Data {
        throw AgentError.attachmentsUnsupported
    }

    /// A test double or a Mac too old to list them: Kip finds them in the conversation instead.
    func assets(_ conv: String, kind: AssetQueryKind?, query: String?) async throws -> ConversationAssets {
        throw AgentError.needsUpdate
    }

    /// Everything shared in a conversation.
    func assets(_ conv: String) async throws -> ConversationAssets {
        try await assets(conv, kind: nil, query: nil)
    }

    // A test double or an older agent that can't rename, delete or arrange conversations.
    func renameConversation(_ conv: String, to title: String?) async throws -> ConversationSummary { throw AgentError.needsUpdate }
    func deleteConversation(_ conv: String) async throws { throw AgentError.needsUpdate }
    func reorderConversations(_ ids: [String]) async throws -> [ConversationSummary] { throw AgentError.needsUpdate }
    func approve(_ id: String, always: Bool) async throws { try await approve(id) }
    func approve(_ id: String, proof: String) async throws { try await approve(id) }
    func approve(_ id: String, proof: String?, chat: ChatGrant) async throws { try await approve(id) }
    func approveForEveryChat(_ id: String) async throws { try await approve(id) }
    func askAboutCommands(in conv: String) async throws { throw AgentError.needsUpdate }
    func allowedSites() async throws -> [String] { [] }
    // A test double or a Mac too old to keep a limit Kip can change.
    func profile() async throws -> UserProfile? { nil }
    func setProfile(displayName: String?) async throws -> UserProfile { throw AgentError.needsUpdate }
    // A test double or a Mac too old to have a Doctor.
    func doctor() async throws -> DoctorSnapshot { throw AgentError.needsUpdate }
    func publishDoctor(_ report: DoctorReport, handled: [String]) async throws -> DoctorSnapshot { throw AgentError.needsUpdate }
    func requestDoctorFix(_ fix: String) async throws { throw AgentError.needsUpdate }
    func usage() async throws -> UsageSummary { throw AgentError.needsUpdate }
    func setDailyLimit(_ tokens: Int?) async throws -> UsageSummary { throw AgentError.needsUpdate }
    func raiseDailyLimit(by tokens: Int) async throws -> UsageSummary { throw AgentError.needsUpdate }
    func setRequestLimit(_ usd: Double?) async throws -> UsageSummary { throw AgentError.needsUpdate }
    func removeAllowedSite(_ site: String) async throws { throw AgentError.notAllowed }
    // A test double or a Mac too old to install software.
    func allowedSoftware() async throws -> [AllowedSoftware] { throw AgentError.needsUpdate }
    func removeAllowedSoftware(_ kind: String) async throws { throw AgentError.needsUpdate }
    // A test double or a Mac too old to use online services.
    func connectors() async throws -> ConnectorList { throw AgentError.needsUpdate }
    func saveConnector(name: String, url: String, token: String?) async throws -> ConnectorList { throw AgentError.needsUpdate }
    func removeConnector(_ name: String) async throws -> ConnectorList { throw AgentError.needsUpdate }
    func startConnectorSignIn(_ name: String, returningTo address: URL) async throws -> ConnectorList { throw AgentError.needsUpdate }
    func finishConnectorSignIn(_ name: String, callback: String) async throws -> ConnectorList { throw AgentError.needsUpdate }
    func cancelConnectorSignIn(_ name: String) async throws -> ConnectorList { throw AgentError.needsUpdate }
    // A test double or a Mac too old to list its skills.
    func skills() async throws -> SkillList { throw AgentError.needsUpdate }
    func setSkill(_ name: String, on: Bool) async throws -> SkillList { throw AgentError.needsUpdate }
    func removeSkill(_ name: String) async throws -> SkillList { throw AgentError.needsUpdate }
    // A test double or a Mac too old to keep reminders.
    func schedule() async throws -> [ScheduledItem] { throw AgentError.needsUpdate }
    func finishReminder(_ id: String) async throws { throw AgentError.needsUpdate }
    func moveReminder(_ id: String, minutes: Int) async throws { throw AgentError.needsUpdate }
    func cancelScheduled(_ id: String) async throws { throw AgentError.needsUpdate }
    func tick(_ tick: Tick, in conv: String) async throws { throw AgentError.needsUpdate }
    func made(before: String?) async throws -> MadePage { throw AgentError.needsUpdate }
    func lastLooked() async throws -> Date? { throw AgentError.needsUpdate }
    func look() async throws { throw AgentError.needsUpdate }
    func seen(_ conv: String) async throws { throw AgentError.needsUpdate }
    func models() async throws -> ModelList { ModelList(models: [], defaultAlias: nil) }
    func setDefaultModel(_ alias: String?) async throws { throw AgentError.notAllowed }
    func setModel(_ alias: String?, for conv: String) async throws { throw AgentError.notAllowed }
    func devices() async throws -> [PairedDevice] { throw AgentError.notAllowed }
    func newPairingCode() async throws -> PairingOffer { throw AgentError.notAllowed }
    func removeDevice(_ id: String) async throws { throw AgentError.notAllowed }
    // A test double or a Mac from before family spaces: everything is the owner's.
    func me() async throws -> KipMe { KipMe(person: KipPerson(id: "owner", name: nil, owner: true, me: true), managesPeople: false) }
    func family() async throws -> KipFamily { KipFamily(people: []) }
    func addPerson(named name: String, alias: String?) async throws -> NewKipPerson { throw AgentError.needsUpdate }
    func setModel(_ alias: String?, forPerson id: String) async throws { throw AgentError.needsUpdate }
    func removePerson(_ id: String) async throws { throw AgentError.needsUpdate }
    func newPairingCode(forPerson id: String) async throws -> PairingOffer { throw AgentError.needsUpdate }
    func newOwnLoginCode() async throws -> PairingOffer { throw AgentError.needsUpdate }
    func projectFile(_ path: String, in conv: String?, range: String?) async throws -> ProjectFile { throw AgentError.needsUpdate }
    func previewPicture(_ id: String) async throws -> Data { throw AgentError.needsUpdate }
    func cartHandoff(_ id: String, in conv: String) async throws -> CartHandoff { throw AgentError.needsUpdate }
    func share(_ path: String, in conv: String?) async throws -> SharedLink { throw AgentError.notAllowed }
    func stopSharing(_ id: String) async throws { throw AgentError.notAllowed }
    func nextPageCheck() async throws -> PageCheckRequest? { throw AgentError.notAllowed }
    func nextMacJob(_ hello: MacHello) async throws -> MacJob? { throw AgentError.needsUpdate }
    func reportMacJob(_ id: String, result: Data) async throws { throw AgentError.needsUpdate }
    func reportPageCheck(_ id: String, result: PageCheckResult, picture: Data?) async throws { throw AgentError.notAllowed }
    func gitHub() async throws -> GitHubConnection { throw AgentError.notAllowed }
    func startGitHubSignIn() async throws -> GitHubConnection { throw AgentError.notAllowed }
    func cancelGitHubSignIn() async throws -> GitHubConnection { throw AgentError.notAllowed }
    func disconnectGitHub() async throws -> GitHubConnection { throw AgentError.notAllowed }
    func refreshGitHubRepositories() async throws -> GitHubConnection { throw AgentError.notAllowed }
    func google() async throws -> GoogleConnection { throw AgentError.notAllowed }
    func startGoogleSignIn() async throws -> GoogleConnection { throw AgentError.notAllowed }
    func finishGoogleSignIn(callback: URL) async throws -> GoogleConnection { throw AgentError.notAllowed }
    func cancelGoogleSignIn() async throws -> GoogleConnection { throw AgentError.notAllowed }
    func disconnectGoogle() async throws -> GoogleConnection { throw AgentError.notAllowed }
    func pullRequest(_ ref: PullRequestRef) async throws -> PullRequestStatus { throw AgentError.notAllowed }
    func appleConnections() async throws -> AppleConnections { throw AgentError.needsUpdate }
    func setAppleConnection(_ kind: AppleConnections.Kind, enabled: Bool) async throws -> AppleConnections { throw AgentError.needsUpdate }
    func merge(_ ref: PullRequestRef, sha: String) async throws { throw AgentError.notAllowed }
    func codingAgents() async throws -> CodingAgentList { throw AgentError.notAllowed }
    func addCodingAgent(_ id: String) async throws { throw AgentError.notAllowed }
    func addUncheckedCodingAgent(recipe: String) async throws { throw AgentError.notAllowed }
    func updateCodingAgent(_ id: String) async throws { throw AgentError.notAllowed }
    func removeCodingAgent(_ id: String) async throws { throw AgentError.notAllowed }
    func setDefaultAgent(_ id: String?) async throws { throw AgentError.needsUpdate }
    func applySettingsOffer(_ id: String, in conv: String) async throws -> SettingsOfferResult { throw AgentError.needsUpdate }
    func dismissSettingsOffer(_ id: String, in conv: String) async throws { throw AgentError.needsUpdate }
    func dismissModelOffer(_ id: String, in conv: String) async throws { throw AgentError.needsUpdate }
    func signInStatus(_ id: String) async throws -> SignInStatus { throw AgentError.notAllowed }
    // A test double or a Mac from before everyone had plans of their own.
    func ownPlans() async throws -> [OwnPlan] { throw AgentError.needsUpdate }
    func addPlanTool(_ id: String) async throws { throw AgentError.needsUpdate }
    func planSignIn(_ id: String) async throws -> PlanSignIn { throw AgentError.needsUpdate }
    func startPlanSignIn(_ id: String) async throws -> PlanSignIn { throw AgentError.needsUpdate }
    func finishPlanSignIn(_ id: String, code: String) async throws -> PlanSignIn { throw AgentError.needsUpdate }
    func cancelPlanSignIn(_ id: String) async throws { throw AgentError.needsUpdate }
    func signOutOfPlan(_ id: String) async throws { throw AgentError.needsUpdate }
    func answerPlanOffer() async throws { throw AgentError.needsUpdate }
    func doItLater(plan: String, run: String, in conv: String) async throws { throw AgentError.needsUpdate }
    func modelKeys() async throws -> [ModelKey] { throw AgentError.needsUpdate }
    func saveModelKey(_ id: String, value: String) async throws -> ModelKeyChange { throw AgentError.needsUpdate }
    func removeModelKey(_ id: String) async throws -> ModelKeyChange { throw AgentError.needsUpdate }
    func webSearch() async throws -> WebSearchChoice { throw AgentError.needsUpdate }
    func setWebSearch(_ provider: String) async throws -> WebSearchChoice { throw AgentError.needsUpdate }
    func siteAccess() async throws -> SiteAccess { throw AgentError.needsUpdate }
    func setNewSites(_ choice: NewSitesChoice) async throws -> SiteAccess { throw AgentError.needsUpdate }
    func updateAccess() async throws -> SiteAccess { throw AgentError.needsUpdate }
    func signIn(_ id: String, method: String, value: String) async throws -> SignInChange { throw AgentError.notAllowed }
    func startAccountSignIn(_ id: String, method: String) async throws -> SignInStatus { throw AgentError.notAllowed }
    func submitSignInCode(_ id: String, method: String, code: String) async throws -> SignInStatus { throw AgentError.notAllowed }
    func signOut(_ id: String, method: String) async throws -> SignInChange { throw AgentError.notAllowed }
    func signOut(_ id: String, method: String, cancelOnly: Bool) async throws -> SignInChange {
        if !cancelOnly { return try await signOut(id, method: method) }
        throw AgentError.notAllowed
    }
}

/// A device paired with your Mac: `{id, name, admin, created, current}`.
public struct PairedDevice: Decodable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    /// The Mac that runs the agent; it can pair and remove the others.
    public var admin: Bool
    public var created: Date?
    /// Whether this is the device asking: the Mac you're using. nil from an agent too old to say.
    public var current: Bool?
    /// When it last reached your Mac, to the nearest few minutes (kip#151). nil when it hasn't
    /// since, or from an agent too old to say.
    public var lastSeen: Date?

    enum CodingKeys: String, CodingKey { case id, name, admin, created, current, lastSeen = "last_seen" }

    /// The token everything shared before each device got its own.
    static let fromBeforeDevicesID = "dev_legacy"

    public init(id: String, name: String, admin: Bool = false, created: Date? = nil, current: Bool? = nil, lastSeen: Date? = nil) {
        self.lastSeen = lastSeen
        self.id = id
        self.name = name
        self.admin = admin
        self.created = created
        self.current = current
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        admin = try c.decodeIfPresent(Bool.self, forKey: .admin) ?? false
        created = Timestamp.date(try c.decodeIfPresent(String.self, forKey: .created))
        current = try c.decodeIfPresent(Bool.self, forKey: .current)
        lastSeen = Timestamp.date(try? c.decodeIfPresent(String.self, forKey: .lastSeen))
    }

    /// A device paired with a link before each device had its own token.
    public var isFromBeforeDevices: Bool { id == Self.fromBeforeDevicesID }

    /// The name to show. The shared token from before is "Paired earlier", whatever the agent
    /// calls it.
    public var displayName: String {
        if isFromBeforeDevices { return String(localized: "Paired earlier") }
        return name.isEmpty ? String(localized: "Unnamed Device") : name
    }

    /// Every device but the one you're using can be removed. An agent that doesn't say which
    /// one that is gets the old rule: only devices that can't pair others.
    public var canBeRemoved: Bool {
        if let current { return !current }
        return !admin
    }
}

/// A one-time pairing code from `POST /v1/devices/pairing`: `{code, expires, url, link}`.
/// `link` is the `kip://pair?url=…&code=…` the QR code holds; it's missing when the agent
/// isn't listening for other devices.
public struct PairingOffer: Decodable, Hashable, Sendable, Identifiable {
    public var code: String
    public var id: String { code }
    public var expires: Date?
    public var link: String?
    /// Why there's no link, when there isn't (`tailscale_missing`, `tailscale_https_off`, …).
    public var problem: String?

    enum CodingKeys: String, CodingKey { case code, expires, link, problem }
    private struct Problem: Decodable { var code: String? }

    public init(code: String, expires: Date?, link: String?, problem: String? = nil) {
        self.code = code
        self.expires = expires
        self.link = link
        self.problem = problem
    }

    /// The link a phone can use: never one that points at the Mac itself.
    public var usableLink: String? {
        guard let link, let invite = PairingInvite(link: link), invite.isReachableFromOtherDevices else { return nil }
        return link
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        expires = Timestamp.date(try c.decodeIfPresent(String.self, forKey: .expires))
        link = try c.decodeIfPresent(String.self, forKey: .link)
        problem = (try? c.decodeIfPresent(Problem.self, forKey: .problem))?.code
    }
}

/// What the event stream tells the app.
public enum AgentStreamUpdate: Sendable, Equatable {
    case connected
    case disconnected(String)
    case event(AgentEvent)
}

/// Talks to planloopd's HTTP API over the network listener (`PLANLOOP_LISTEN`).
public struct AgentClient: AgentService {
    public var address: AgentAddress
    /// For an address that isn't on Kip's private network (this Mac itself, or a Mac on the
    /// same Wi-Fi). Never use it directly: every request goes through `urlSession()`, which
    /// picks the private network's session for a `ts.net` or `100.x` address. The system
    /// itself can't find those names, so a request sent straight fails with "a server with the
    /// specified hostname could not be found" while everything else works.
    private let directSession: URLSession
    private var taskDelegate: (any URLSessionTaskDelegate)?
    /// Carries requests to an address on Kip's private network (`PrivateNetworkAddress`).
    private let network: (any PrivateNetwork)?

    public init(address: AgentAddress, session: URLSession? = nil, network: (any PrivateNetwork)? = nil) {
        self.address = address
        self.network = network
        if let session {
            self.directSession = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 20
            config.waitsForConnectivity = false
            config.httpAdditionalHeaders = ["Accept": "application/json"]
            self.directSession = URLSession(configuration: config)
        }
    }

    // MARK: Calls

    public func health() async throws -> AgentHealth {
        try await get("v1/health")
    }

    public func conversations() async throws -> [ConversationSummary] {
        struct List: Decodable { var conversations: [ConversationSummary] }
        return try await (get("v1/conversations") as List).conversations
    }

    public func createConversation() async throws -> String {
        struct Made: Decodable { var id: String }
        return try await (send("POST", "v1/conversations", body: [String: String]()) as Made).id
    }

    public func createConversation(
        title: String? = nil,
        alias: String? = nil,
        message: CreateConversationMessage?
    ) async throws -> CreatedConversation {
        struct Body: Encodable {
            var title: String?
            var alias: String?
            var message: CreateConversationMessage?
        }
        var sanitized = message
        if var msg = sanitized {
            msg.clientMessageID = Self.validClientMessageID(msg.clientMessageID)
            sanitized = msg
        }
        return try await send("POST", "v1/conversations", body: Body(title: title, alias: alias, message: sanitized))
    }

    public func history(_ conv: String) async throws -> ConversationHistory {
        let safe = try Self.segment(conv)
        return try await get("v1/conversations/\(safe)/messages")
    }

    public func stepTexts(run: String) async throws -> [String: String] {
        struct Steps: Decodable { var steps: [Lenient<WorkStep.Row>] }
        let safe = try Self.segment(run)
        let found: Steps = try await get("v1/runs/\(safe)/steps")
        return found.steps.reduce(into: [:]) { texts, row in
            if let row = row.value, let text = row.text { texts[row.id] = text }
        }
    }

    public func renameConversation(_ conv: String, to title: String?) async throws -> ConversationSummary {
        /// Encodes a missing title as null, which clears the name.
        struct Rename: Encodable {
            var title: String?
            enum CodingKeys: String, CodingKey { case title }
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(title, forKey: .title)
            }
        }
        let safe = try Self.segment(conv)
        return try await send("PATCH", "v1/conversations/\(safe)", body: Rename(title: title))
    }

    public func deleteConversation(_ conv: String) async throws {
        let safe = try Self.segment(conv)
        try await sendWithoutBody("DELETE", "v1/conversations/\(safe)")
    }

    public func reorderConversations(_ ids: [String]) async throws -> [ConversationSummary] {
        struct List: Decodable { var conversations: [ConversationSummary] }
        return try await (send("PUT", "v1/conversations/order", body: ["ids": ids]) as List).conversations
    }

    /// `client: "kip"` tells the agent the message comes from Kip: it answers as Kip, names the
    /// model it's using, and never the parts it's built from.
    public func send(_ text: String, to conv: String) async throws -> String {
        try await sendMessage(text, attachments: [], alias: nil, to: conv).run
    }

    public func send(_ text: String, attachments: [String], to conv: String) async throws -> String {
        try await sendMessage(text, attachments: attachments, alias: nil, to: conv).run
    }

    public func send(_ text: String, attachments: [String] = [], alias: String?, to conv: String) async throws -> String {
        try await sendMessage(text, attachments: attachments, alias: alias, to: conv).run
    }

    public func sendMessage(_ text: String, attachments: [String], to conv: String) async throws -> SendReceipt {
        try await sendMessage(text, attachments: attachments, alias: nil, clientMessageID: nil, mode: nil, to: conv)
    }

    public func sendMessage(
        _ text: String,
        attachments: [String],
        clientMessageID: String?,
        mode: SendMode?,
        to conv: String
    ) async throws -> SendReceipt {
        try await sendMessage(text, attachments: attachments, alias: nil, clientMessageID: clientMessageID, mode: mode, to: conv)
    }

    public func sendMessage(
        _ text: String,
        attachments: [String] = [],
        alias: String?,
        clientMessageID: String? = nil,
        mode: SendMode? = nil,
        to conv: String
    ) async throws -> SendReceipt {
        struct Body: Encodable {
            var content: String
            var attachments: [String]?
            var alias: String?
            var client_message_id: String?
            var mode: SendMode?
            let client = "kip"
            var time_zone = TimeZone.current.identifier
        }
        let safe = try Self.segment(conv)
        for id in attachments { _ = try Self.segment(id) }
        let body = Body(
            content: text,
            attachments: attachments.isEmpty ? nil : attachments,
            alias: alias,
            client_message_id: Self.validClientMessageID(clientMessageID),
            mode: mode
        )
        return try await send("POST", "v1/conversations/\(safe)/messages", body: body)
    }

    static func validClientMessageID(_ id: String?) -> String? {
        guard let id, !id.isEmpty, id.count <= 128 else { return nil }
        guard id.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value <= 0x7E }) else { return nil }
        return id
    }

    public func upload(_ attachment: OutgoingAttachment, to conv: String) async throws -> Attachment {
        let safe = try Self.segment(conv)
        var request = makeRequest("POST", "v1/conversations/\(safe)/attachments")
        request.url = Self.withName(attachment.name, request.url!)
        request.setValue(attachment.type, forHTTPHeaderField: "Content-Type")
        // A 50 MB file over a phone's connection takes a while.
        request.timeoutInterval = 5 * 60
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession().upload(for: request, from: attachment.data)
        } catch let error as URLError {
            throw AgentError.couldNotReach(error, at: address.url)
        }
        try Self.check(response, body: data)
        do {
            return try JSONDecoder().decode(Attachment.self, from: data)
        } catch {
            throw AgentError.badResponse
        }
    }

    public func attachmentData(_ id: String, in conv: String) async throws -> Data {
        let safeConv = try Self.segment(conv)
        let safe = try Self.segment(id)
        var request = makeRequest("GET", "v1/conversations/\(safeConv)/attachments/\(safe)", accept: "*/*")
        request.timeoutInterval = 5 * 60
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession().data(for: request)
        } catch let error as URLError {
            throw AgentError.couldNotReach(error, at: address.url)
        }
        try Self.check(response, body: data)
        return data
    }

    public func assets(_ conv: String, kind: AssetQueryKind? = nil, query: String? = nil) async throws -> ConversationAssets {
        let safe = try Self.segment(conv)
        var request = makeRequest("GET", "v1/conversations/\(safe)/assets")
        request.url = Self.withAssetQuery(kind: kind, query: query, request.url!)
        return try await perform(request)
    }

    /// `?kind=…&q=…`, the search escaped like `?name=` (your Mac reads `+` as a space).
    static func withAssetQuery(kind: AssetQueryKind?, query: String?, _ url: URL) -> URL {
        var items: [String] = []
        if let kind { items.append("kind=" + kind.rawValue) }
        if let query = query?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty {
            items.append("q=" + strictlyEscaped(query))
        }
        guard !items.isEmpty, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.percentEncodedQuery = items.joined(separator: "&")
        return parts.url ?? url
    }

    /// Everything but letters, digits and `-._~` percent-escaped.
    static func strictlyEscaped(_ text: String) -> String {
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    /// `?name=` with everything but letters, digits and `-._~` escaped: your Mac reads `+` as
    /// a space, so "a+b.txt" has to go as `a%2Bb.txt`.
    static func withName(_ name: String, _ url: URL) -> URL {
        let encoded = strictlyEscaped(name)
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.percentEncodedQuery = "name=" + encoded
        return parts?.url ?? url
    }

    public func cancel(run: String) async throws {
        let safe = try Self.segment(run)
        try await sendIgnoringReply("POST", "v1/runs/\(safe)/cancel")
    }

    public func approvals() async throws -> [Approval] {
        try await (get("v1/approvals") as ApprovalList).all
    }

    public func approve(_ id: String) async throws {
        let safe = try Self.segment(id)
        try await sendIgnoringReply("POST", "v1/approvals/\(safe)/approve")
    }

    public func approve(_ id: String, always: Bool) async throws {
        guard always else { return try await approve(id) }
        let safe = try Self.segment(id)
        struct Always: Encodable { var always = true }
        struct Anything: Decodable {}
        let _: Anything = try await send("POST", "v1/approvals/\(safe)/approve", body: Always())
    }

    public func approve(_ id: String, proof: String) async throws {
        let safe = try Self.segment(id)
        struct Anything: Decodable {}
        let _: Anything = try await send("POST", "v1/approvals/\(safe)/approve", body: ["proof": proof])
    }

    public func approve(_ id: String, proof: String?, chat: ChatGrant) async throws {
        let safe = try Self.segment(id)
        struct Body: Encodable {
            var proof: String?
            var chat: ChatGrant
        }
        struct Anything: Decodable {}
        let _: Anything = try await send("POST", "v1/approvals/\(safe)/approve", body: Body(proof: proof, chat: chat))
    }

    public func approveForEveryChat(_ id: String) async throws {
        let safe = try Self.segment(id)
        struct Anything: Decodable {}
        let _: Anything = try await send("POST", "v1/approvals/\(safe)/approve", body: ["every": true])
    }

    public func askAboutCommands(in conv: String) async throws {
        try await sendWithoutBody("DELETE", "v1/conversations/\(Self.segment(conv))/commands")
    }

    public func deny(_ id: String) async throws {
        let safe = try Self.segment(id)
        try await sendIgnoringReply("POST", "v1/approvals/\(safe)/deny")
    }

    public func answer(_ id: String, with text: String) async throws {
        let safe = try Self.segment(id)
        try await sendIgnoringReply("POST", "v1/approvals/\(safe)/answer", body: ["text": text])
    }

    // MARK: Allowed websites

    public func allowedSites() async throws -> [String] {
        struct List: Decodable { var sites: [String] }
        return try await (get("v1/sites") as List).sites.sorted()
    }

    public func removeAllowedSite(_ site: String) async throws {
        guard let safe = ExeatApproval.plainSite(site) else { throw AgentError.badResponse }
        var request = makeRequest("DELETE", "v1/sites/\(safe)")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let response: URLResponse
        do {
            (_, response) = try await urlSession().data(for: request)
        } catch let error as URLError {
            throw AgentError.couldNotReach(error, at: address.url)
        }
        do {
            try Self.check(response, body: nil)
        } catch AgentError.server(404, _) {
            // Already off the list.
        }
    }

    // MARK: Reminders and scheduled tasks

    public func schedule() async throws -> [ScheduledItem] {
        struct List: Decodable { var items: [Lenient<ScheduledItem>] }
        var request = makeRequest("GET", "v1/schedule")
        if let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.percentEncodedQuery = "finished=1"
            request.url = parts.url ?? url
        }
        return try await (perform(request) as List).items.compactMap(\.value)
    }

    public func finishReminder(_ id: String) async throws {
        let _: Ignored = try await send("POST", "v1/schedule/\(Self.segment(id))/done", body: [String: String]())
    }

    public func moveReminder(_ id: String, minutes: Int) async throws {
        let _: Ignored = try await send("POST", "v1/schedule/\(Self.segment(id))/later", body: ["minutes": minutes])
    }

    public func tick(_ tick: Tick, in conv: String) async throws {
        let _: Tick = try await send("PUT", "v1/conversations/\(Self.segment(conv))/ticks", body: tick)
    }

    public func made(before: String?) async throws -> MadePage {
        var request = makeRequest("GET", "v1/made")
        if let before, let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            // It holds a time zone, whose "+" a query reads as a space.
            let safe = before.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? before
            parts.percentEncodedQuery = "before=\(safe)"
            request.url = parts.url
        }
        return try await perform(request)
    }

    private struct Looked: Decodable { var at: String? }

    public func lastLooked() async throws -> Date? {
        // Kip waits for this before it shows what came back, so not for long.
        let looked: Looked = try await perform(makeRequest("GET", "v1/looked", timeout: 5))
        return Timestamp.date(looked.at)
    }

    public func look() async throws {
        try await sendWithoutBody("PUT", "v1/looked")
    }

    public func seen(_ conv: String) async throws {
        try await sendWithoutBody("PUT", "v1/conversations/\(Self.segment(conv))/seen")
    }

    public func cancelScheduled(_ id: String) async throws {
        let safe = try Self.segment(id)
        do {
            try await sendWithoutBody("DELETE", "v1/schedule/\(safe)")
        } catch AgentError.server(404, _) {
            // Already gone.
        }
    }

    // MARK: Allowed software

    public func allowedSoftware() async throws -> [AllowedSoftware] {
        struct Kept: Decodable {
            var id: String
            var name: String
            var state: String?
        }
        struct List: Decodable {
            var allowed: [AllowedSoftware]
            var kept: [Kept]?
        }
        let list: List = try await get("v1/installs")
        return (list.kept ?? []).map { AllowedSoftware(kind: $0.id, what: $0.name, state: $0.state ?? "ready") } + list.allowed
    }

    public func removeAllowedSoftware(_ kind: String) async throws {
        guard AllowedSoftware.isPlainKind(kind) else { throw AgentError.badResponse }
        var request = makeRequest("DELETE", "v1/installs/\(kind)")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let response: URLResponse
        do {
            (_, response) = try await urlSession().data(for: request)
        } catch let error as URLError {
            throw AgentError.couldNotReach(error, at: address.url)
        }
        do {
            try Self.check(response, body: nil)
        } catch AgentError.server(404, _) {
            // Already off the list.
        }
    }

    public func profile() async throws -> UserProfile? {
        do {
            let profile: UserProfile = try await get("v1/profile")
            return profile
        } catch AgentError.server(404, _) {
            return nil
        }
    }

    public func setProfile(displayName: String?) async throws -> UserProfile {
        return try await send("PUT", "v1/profile", body: ["display_name": displayName])
    }

    // MARK: Usage

    public func usage() async throws -> UsageSummary {
        try await get("v1/usage")
    }

    // MARK: Doctor

    public func doctor() async throws -> DoctorSnapshot {
        try await get("v1/doctor")
    }

    public func publishDoctor(_ report: DoctorReport, handled: [String]) async throws -> DoctorSnapshot {
        struct Body: Encodable {
            var report: DoctorReport
            var handled: [String]
        }
        return try await send("PUT", "v1/doctor", body: Body(report: report, handled: handled))
    }

    public func requestDoctorFix(_ fix: String) async throws {
        let _: Ignored = try await send("POST", "v1/doctor/fixes", body: ["fix": fix])
    }

    public func setDailyLimit(_ tokens: Int?) async throws -> UsageSummary {
        struct Body: Encodable {
            var tokens: Int?
            enum CodingKeys: String, CodingKey { case tokens = "daily_tokens" }
            // `null` on purpose: it means the standard limit.
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(tokens, forKey: .tokens)
            }
        }
        return try await send("PUT", "v1/usage/limit", body: Body(tokens: tokens))
    }

    public func raiseDailyLimit(by tokens: Int) async throws -> UsageSummary {
        try await send("POST", "v1/usage/raise", body: ["tokens": tokens])
    }

    public func setRequestLimit(_ usd: Double?) async throws -> UsageSummary {
        struct Body: Encodable {
            var usd: Double?
            enum CodingKeys: String, CodingKey { case usd }
            // `null` on purpose: it means no limit.
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(usd, forKey: .usd)
            }
        }
        return try await send("PUT", "v1/usage/request-limit", body: Body(usd: usd))
    }

    // MARK: Models

    public func models() async throws -> ModelList {
        try await get("v1/models")
    }

    public func setDefaultModel(_ alias: String?) async throws {
        let _: Ignored = try await send("PUT", "v1/models/default", body: AliasBody(alias: alias))
    }

    public func setModel(_ alias: String?, for conv: String) async throws {
        let safe = try Self.segment(conv)
        let _: Ignored = try await send("PUT", "v1/conversations/\(safe)/model", body: AliasBody(alias: alias))
    }

    // MARK: Settings cards

    public func applySettingsOffer(_ id: String, in conv: String) async throws -> SettingsOfferResult {
        let (c, tc) = (try Self.segment(conv), try Self.segment(id))
        return try await send("POST", "v1/conversations/\(c)/settings-offers/\(tc)/apply", body: [String: String]())
    }

    public func dismissSettingsOffer(_ id: String, in conv: String) async throws {
        let (c, tc) = (try Self.segment(conv), try Self.segment(id))
        let _: Ignored = try await send("POST", "v1/conversations/\(c)/settings-offers/\(tc)/dismiss", body: [String: String]())
    }

    public func dismissModelOffer(_ id: String, in conv: String) async throws {
        let (c, tc) = (try Self.segment(conv), try Self.segment(id))
        let _: Ignored = try await send("POST", "v1/conversations/\(c)/model-offers/\(tc)/dismiss", body: [String: String]())
    }

    /// `{"alias": "…"}`, or `{"alias": null}` to follow the default again.
    private struct AliasBody: Encodable {
        var alias: String?
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(alias, forKey: .alias)
        }
        enum CodingKeys: String, CodingKey { case alias }
    }

    private struct Ignored: Decodable {}

    // MARK: Paired devices

    public func devices() async throws -> [PairedDevice] {
        struct List: Decodable { var devices: [PairedDevice] }
        return try await (get("v1/devices") as List).devices
    }

    public func newPairingCode() async throws -> PairingOffer {
        try await send("POST", "v1/devices/pairing", body: [String: String]())
    }

    // MARK: Family

    public func me() async throws -> KipMe {
        do {
            return try await get("v1/me")
        } catch AgentError.server(404, _) {
            // A Mac from before family spaces: this device is the owner's.
            return KipMe(person: KipPerson(id: "owner", name: nil, owner: true, me: true), managesPeople: false)
        }
    }

    public func family() async throws -> KipFamily {
        try await get("v1/people")
    }

    public func addPerson(named name: String, alias: String?) async throws -> NewKipPerson {
        var body = ["name": name]
        if let alias { body["alias"] = alias }
        return try await send("POST", "v1/people", body: body)
    }

    public func setModel(_ alias: String?, forPerson id: String) async throws {
        let safe = try Self.segment(id)
        let _: Ignored = try await send("PUT", "v1/people/\(safe)/model", body: AliasBody(alias: alias))
    }

    public func removePerson(_ id: String) async throws {
        let safe = try Self.segment(id)
        try await sendWithoutBody("DELETE", "v1/people/\(safe)")
    }

    public func newPairingCode(forPerson id: String) async throws -> PairingOffer {
        let safe = try Self.segment(id)
        return try await send("POST", "v1/people/\(safe)/pairing", body: [String: String]())
    }

    public func newOwnLoginCode() async throws -> PairingOffer {
        try await send("POST", "v1/devices/pairing", body: ["admin": true])
    }

    public func removeDevice(_ id: String) async throws {
        let safe = try Self.segment(id)
        var request = makeRequest("DELETE", "v1/devices/\(safe)")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let response: URLResponse
        do {
            (_, response) = try await urlSession().data(for: request)
        } catch let error as URLError {
            throw AgentError.couldNotReach(error, at: address.url)
        }
        try Self.check(response, body: nil)
    }

    // MARK: Plans of your own

    public func ownPlans() async throws -> [OwnPlan] {
        let list: OwnPlanList = try await get("v1/plans")
        return list.plans
    }

    public func addPlanTool(_ id: String) async throws {
        let safe = try Self.segment(id)
        try await sendIgnoringReply("POST", "v1/plans/\(safe)/tool")
    }

    public func planSignIn(_ id: String) async throws -> PlanSignIn {
        let safe = try Self.segment(id)
        return try await get("v1/plans/\(safe)/sign-in")
    }

    public func startPlanSignIn(_ id: String) async throws -> PlanSignIn {
        try await planSignIn(id, body: [:])
    }

    public func finishPlanSignIn(_ id: String, code: String) async throws -> PlanSignIn {
        try await planSignIn(id, body: ["code": code])
    }

    private func planSignIn(_ id: String, body: [String: String]) async throws -> PlanSignIn {
        let safe = try Self.segment(id)
        var request = makeRequest("POST", "v1/plans/\(safe)/sign-in", timeout: Self.signInTimeout)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return try await perform(request)
    }

    public func cancelPlanSignIn(_ id: String) async throws {
        try await endPlanSignIn(id, cancelOnly: true)
    }

    public func signOutOfPlan(_ id: String) async throws {
        try await endPlanSignIn(id, cancelOnly: false)
    }

    private func endPlanSignIn(_ id: String, cancelOnly: Bool) async throws {
        let safe = try Self.segment(id)
        var request = makeRequest("DELETE", "v1/plans/\(safe)/sign-in", timeout: Self.signInTimeout)
        if cancelOnly, let url = request.url {
            request.url = url.appending(queryItems: [URLQueryItem(name: "cancel_only", value: "true")])
        }
        let _: PlanSignIn = try await perform(request)
    }

    public func answerPlanOffer() async throws {
        try await sendIgnoringReply("POST", "v1/plans/offer/dismiss")
    }

    public func doItLater(plan: String, run: String, in conv: String) async throws {
        let safe = try Self.segment(plan)
        try await sendIgnoringReply("POST", "v1/plans/\(safe)/later", body: ["conv": conv, "run": run])
    }

    // MARK: Connectors

    /// How long the Mac may take over one step of a sign-in: it asks the service a few things.
    private static let signInTimeout: TimeInterval = 40

    public func connectors() async throws -> ConnectorList {
        try await get("v1/connections/mcp")
    }

    public func startConnectorSignIn(_ name: String, returningTo address: URL) async throws -> ConnectorList {
        try await connectorSignIn("POST", name, "sign-in", body: ["redirect_uri": address.absoluteString])
    }

    public func finishConnectorSignIn(_ name: String, callback: String) async throws -> ConnectorList {
        try await connectorSignIn("POST", name, "sign-in/finish", body: ["callback_url": callback])
    }

    public func cancelConnectorSignIn(_ name: String) async throws -> ConnectorList {
        try await connectorSignIn("DELETE", name, "sign-in", body: [:])
    }

    private func connectorSignIn(_ method: String, _ name: String, _ step: String, body: [String: String]) async throws -> ConnectorList {
        guard Connector.isPlainName(name) else { throw AgentError.badResponse }
        var request = makeRequest(method, "v1/connections/mcp/\(name)/\(step)", timeout: Self.signInTimeout)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return try await perform(request)
    }

    /// Removing one holds no secret, so it works from any paired device.
    public func removeConnector(_ name: String) async throws -> ConnectorList {
        guard Connector.isPlainName(name) else { throw AgentError.badResponse }
        return try await send("DELETE", "v1/connections/mcp/\(name)", body: [String: String]())
    }

    /// Adding a connector by address goes from this Mac straight to exeat's own socket, never
    /// over the network and never through the agent, so the token stays on the Mac.
    public func saveConnector(name: String, url: String, token: String?) async throws -> ConnectorList {
        guard Connector.isPlainName(name) else { throw AgentError.badResponse }
        struct Body: Encodable {
            var url: String
            var token: String?
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(url, forKey: .url)
                // Absent keeps the current token; present sets it.
                try c.encodeIfPresent(token, forKey: .token)
            }
            enum CodingKeys: String, CodingKey { case url, token }
        }
        #if os(macOS)
        let body = try JSONEncoder().encode(Body(url: url.trimmingCharacters(in: .whitespacesAndNewlines), token: token))
        guard PrivateNetworkAddress.isLocalAgent(address.url) else { throw AgentError.notAllowed }
        let socket = DaemonConfiguration.standard().exeatSocketURL.path
        let (status, data) = try await Task.detached(priority: .userInitiated) {
            try ExeatSocket.request(method: "PUT", path: "/v1/connections/mcp/\(name)", body: body, socketPath: socket)
        }.value
        guard (200..<300).contains(status) else {
            struct Problem: Decodable { var error: String? }
            let message = (try? JSONDecoder().decode(Problem.self, from: data))?.error
                ?? HTTPURLResponse.localizedString(forStatusCode: status)
            if status == 404, message == HTTPURLResponse.localizedString(forStatusCode: 404) {
                throw AgentError.needsUpdate
            }
            throw AgentError.server(status, message)
        }
        guard let list = try? JSONDecoder().decode(ConnectorList.self, from: data) else { throw AgentError.badResponse }
        return list
        #else
        throw AgentError.notAllowed
        #endif
    }

    // MARK: Connections

    public func gitHub() async throws -> GitHubConnection {
        try await get("v1/connections/github")
    }

    public func startGitHubSignIn() async throws -> GitHubConnection {
        try await send("POST", "v1/connections/github/sign-in", body: [String: String]())
    }

    public func cancelGitHubSignIn() async throws -> GitHubConnection {
        try await send("DELETE", "v1/connections/github/sign-in", body: [String: String]())
    }

    public func disconnectGitHub() async throws -> GitHubConnection {
        try await send("DELETE", "v1/connections/github", body: [String: String]())
    }

    public func refreshGitHubRepositories() async throws -> GitHubConnection {
        try await send("POST", "v1/connections/github/repos/refresh", body: [String: String]())
    }

    public func google() async throws -> GoogleConnection {
        try await get("v1/connections/google")
    }

    public func startGoogleSignIn() async throws -> GoogleConnection {
        try await send("POST", "v1/connections/google/sign-in", body: [String: String]())
    }

    public func finishGoogleSignIn(callback: URL) async throws -> GoogleConnection {
        try await send("POST", "v1/connections/google/sign-in/finish", body: ["callback_url": callback.absoluteString])
    }

    public func cancelGoogleSignIn() async throws -> GoogleConnection {
        try await send("DELETE", "v1/connections/google/sign-in", body: [String: String]())
    }

    public func disconnectGoogle() async throws -> GoogleConnection {
        try await send("DELETE", "v1/connections/google", body: [String: String]())
    }

    public func pullRequest(_ ref: PullRequestRef) async throws -> PullRequestStatus {
        try await get("v1/connections/github/pulls/\(ref.owner)/\(ref.repo)/\(ref.number)")
    }

    public func skills() async throws -> SkillList {
        try await get("v1/skills")
    }

    public func setSkill(_ name: String, on: Bool) async throws -> SkillList {
        guard KipSkill.isPlainName(name) else { throw AgentError.badResponse }
        return try await send("PUT", "v1/skills/\(name)", body: ["on": on])
    }

    public func removeSkill(_ name: String) async throws -> SkillList {
        guard KipSkill.isPlainName(name) else { throw AgentError.badResponse }
        var request = makeRequest("DELETE", "v1/skills/\(name)")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await perform(request)
    }

    public func appleConnections() async throws -> AppleConnections {
        try await get("v1/connections/apple")
    }

    public func setAppleConnection(_ kind: AppleConnections.Kind, enabled: Bool) async throws -> AppleConnections {
        try await send("PUT", "v1/connections/apple/\(kind.rawValue)", body: ["enabled": enabled])
    }

    public func merge(_ ref: PullRequestRef, sha: String) async throws {
        struct Merged: Decodable { var merged: Bool? }
        guard PullRequestStatus.isCommitSHA(sha) else { throw AgentError.missingHeadCommit }
        let result: Merged = try await send("POST", "v1/connections/github/pulls/\(ref.owner)/\(ref.repo)/\(ref.number)/merge",
                                            body: ["method": "merge", "sha": sha])
        guard result.merged == true else { throw AgentError.mergeNotConfirmed }
    }

    // MARK: Coding agents

    public func codingAgents() async throws -> CodingAgentList {
        try await get("v1/coding-agents")
    }

    public func addCodingAgent(_ id: String) async throws {
        let safe = try Self.segment(id)
        try await sendIgnoringReply("POST", "v1/coding-agents", body: ["id": safe])
    }

    public func addUncheckedCodingAgent(recipe: String) async throws {
        struct Body: Encodable { var recipe: String; var unchecked = true }
        struct Anything: Decodable {}
        let _: Anything = try await send("POST", "v1/coding-agents", body: Body(recipe: recipe))
    }

    public func updateCodingAgent(_ id: String) async throws {
        let safe = try Self.segment(id)
        try await sendIgnoringReply("POST", "v1/coding-agents/\(safe)/update")
    }

    public func removeCodingAgent(_ id: String) async throws {
        let safe = try Self.segment(id)
        try await sendIgnoringReply("DELETE", "v1/coding-agents/\(safe)")
    }

    public func setDefaultAgent(_ id: String?) async throws {
        struct Body: Encodable {
            var agent: String?
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(agent, forKey: .agent)
            }
            enum CodingKeys: String, CodingKey { case agent }
        }
        struct Anything: Decodable {}
        let _: Anything = try await send("PUT", "v1/default-agent", body: Body(agent: id))
    }

    // MARK: Signing coding agents in (Kip on the Mac only)

    /// Sign-ins go through a door planloopd opens on 127.0.0.1 alone, never through the
    /// address a phone uses, so a key never crosses the network. The door takes this Mac's
    /// own token; the agent refuses any other device.
    func signInDoor() async throws -> AgentClient {
        guard PrivateNetworkAddress.isLocalAgent(address.url) else { throw AgentError.notAllowed }
        var door = AgentClient(address: address, session: directSession)
        door.taskDelegate = RefuseRedirects()
        let mac: ThisMac = try await door.get("v1/devices/this-mac")
        guard let url = ThisMac.loopback(mac.signInURL) else { throw AgentError.signInUnavailable }
        door.address.url = url
        return door
    }

    public func signInStatus(_ id: String) async throws -> SignInStatus {
        let safe = try Self.segment(id)
        return try await signInDoor().get("v1/coding-agents/\(safe)/sign-in")
    }

    public func signIn(_ id: String, method: String, value: String) async throws -> SignInChange {
        struct Body: Encodable { var method: String; var value: String }
        let safe = try Self.segment(id)
        let how = try Self.segment(method)
        return try await signInDoor().send("POST", "v1/coding-agents/\(safe)/sign-in", body: Body(method: how, value: value))
    }

    public func startAccountSignIn(_ id: String, method: String) async throws -> SignInStatus {
        struct Body: Encodable { var method: String }
        let safe = try Self.segment(id)
        let how = try Self.segment(method)
        let door = try await signInDoor()
        let status: SignInStatus = try await door.send("POST", "v1/coding-agents/\(safe)/sign-in", body: Body(method: how))
        if !status.methods.isEmpty { return status }
        return try await door.get("v1/coding-agents/\(safe)/sign-in")
    }

    public func submitSignInCode(_ id: String, method: String, code: String) async throws -> SignInStatus {
        struct Body: Encodable { var method: String; var code: String }
        let safe = try Self.segment(id)
        let how = try Self.segment(method)
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AgentError.server(400, "Enter the code shown in your browser.")
        }
        let door = try await signInDoor()
        let status: SignInStatus = try await door.send("POST", "v1/coding-agents/\(safe)/sign-in", body: Body(method: how, code: trimmed))
        if !status.methods.isEmpty { return status }
        return try await door.get("v1/coding-agents/\(safe)/sign-in")
    }

    public func signOut(_ id: String, method: String) async throws -> SignInChange {
        try await signOut(id, method: method, cancelOnly: false)
    }

    public func signOut(_ id: String, method: String, cancelOnly: Bool) async throws -> SignInChange {
        struct Nothing: Encodable {}
        let safe = try Self.segment(id)
        let how = try Self.segment(method)
        let door = try await signInDoor()
        if !cancelOnly {
            return try await door.send("DELETE", "v1/coding-agents/\(safe)/sign-in/\(how)", body: Nothing())
        }
        var request = door.makeRequest("DELETE", "v1/coding-agents/\(safe)/sign-in/\(how)")
        if let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.percentEncodedQuery = "cancel_only=true"
            request.url = parts.url ?? url
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Nothing())
        return try await door.perform(request)
    }

    // MARK: Model keys

    public func modelKeys() async throws -> [ModelKey] {
        do {
            let list: ModelKeyList = try await get("v1/keys")
            return ModelKey.ordered(list.keys)
        } catch AgentError.server(404, _) {
            throw AgentError.needsUpdate
        }
    }

    public func saveModelKey(_ id: String, value: String) async throws -> ModelKeyChange {
        struct Body: Encodable { var value: String }
        let safe = try Self.segment(id)
        return try await signInDoor().send("PUT", "v1/keys/\(safe)", body: Body(value: value))
    }

    public func removeModelKey(_ id: String) async throws -> ModelKeyChange {
        struct Nothing: Encodable {}
        let safe = try Self.segment(id)
        return try await signInDoor().send("DELETE", "v1/keys/\(safe)", body: Nothing())
    }

    // MARK: Web search

    public func webSearch() async throws -> WebSearchChoice {
        do {
            return try await get("v1/web-search")
        } catch AgentError.server(404, _) {
            throw AgentError.needsUpdate
        }
    }

    public func setWebSearch(_ provider: String) async throws -> WebSearchChoice {
        try await send("PUT", "v1/web-search", body: ["provider": provider])
    }

    // MARK: What Kip may reach

    public func siteAccess() async throws -> SiteAccess {
        do {
            return try await get("v1/access")
        } catch AgentError.server(404, _) {
            throw AgentError.needsUpdate
        }
    }

    public func setNewSites(_ choice: NewSitesChoice) async throws -> SiteAccess {
        try await send("PUT", "v1/access/new-sites", body: ["choice": choice.rawValue])
    }

    public func updateAccess() async throws -> SiteAccess {
        struct Nothing: Encodable {}
        return try await send("POST", "v1/access/update", body: Nothing())
    }

    /// Trades a one-time code from your Mac's QR code for this device's own token, and returns
    /// the address to keep. Needs no token itself.
    public static func pair(_ invite: PairingInvite, name: String, session: URLSession? = nil, network: (any PrivateNetwork)? = nil) async throws -> AgentAddress {
        // `install`: this install's own id, so pairing again replaces its old entry on the Mac
        // instead of adding another one with the same name (kip#151). An older Mac ignores it.
        struct Body: Encodable { var code: String; var name: String; var install: String }
        struct Paired: Decodable { var token: String }
        guard !PrivateNetworkAddress.isLoopback(invite.url) else { throw AgentError.unreachableLink }
        let client = AgentClient(address: AgentAddress(url: invite.url, token: ""), session: session, network: network)
        let paired: Paired = try await client.send("POST", "v1/pair", body: Body(code: invite.code, name: name, install: Self.installID()))
        guard !paired.token.isEmpty else { throw AgentError.badResponse }
        return AgentAddress(url: invite.url, token: paired.token)
    }

    /// An id this install of Kip made for itself the first time it paired, and keeps.
    public static func installID(defaults: UserDefaults = .standard) -> String {
        let key = "KipInstallID"
        if let id = defaults.string(forKey: key), !id.isEmpty { return id }
        let id = UUID().uuidString
        defaults.set(id, forKey: key)
        return id
    }

    // MARK: What the agent made

    public func projectFile(_ path: String, in conv: String?, range: String?) async throws -> ProjectFile {
        guard let conv else { return try await file(path, under: "v1/files/", range: range) }
        let own = try await file(path, under: "v1/conversations/\(Self.segment(conv))/files/", range: range)
        // A Mac from before conversations had their own folders doesn't know the address, and its
        // 404 has no code. One that does know it says so, and its answer stands: another
        // conversation's file of the same name must never open instead.
        guard own.status == 404, !own.hasProblemCode else { return own }
        return try await file(path, under: "v1/files/", range: range)
    }

    private func file(_ path: String, under prefix: String, range: String?) async throws -> ProjectFile {
        guard let encoded = Self.filePath(path),
              let url = Self.url(on: address.url, percentEncodedPath: prefix + encoded) else {
            return ProjectFile(data: Data(#"{"code":"bad_path"}"#.utf8), status: 400, headers: [:])
        }
        var request = makeRequest("GET", "", accept: "*/*", timeout: 120)
        request.url = url
        if let range { request.setValue(range, forHTTPHeaderField: "Range") }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession().data(for: request)
        } catch let error as URLError {
            throw AgentError.couldNotReach(error, at: address.url)
        }
        guard let http = response as? HTTPURLResponse else { throw AgentError.badResponse }
        if http.statusCode == 401 { throw AgentError.unauthorized }
        var headers: [String: String] = [:]
        for name in ["Content-Type", "Content-Length", "Content-Range", "Accept-Ranges"] {
            if let value = http.value(forHTTPHeaderField: name) { headers[name] = value }
        }
        return ProjectFile(data: data, status: http.statusCode, headers: headers)
    }

    public func previewPicture(_ id: String) async throws -> Data {
        let safe = try Self.segment(id)
        let request = makeRequest("GET", "v1/previews/\(safe)/image", accept: "image/png")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession().data(for: request)
        } catch let error as URLError {
            throw AgentError.couldNotReach(error, at: address.url)
        }
        try Self.check(response, body: data)
        return data
    }

    public func cartHandoff(_ id: String, in conv: String) async throws -> CartHandoff {
        let cart = try Self.segment(id)
        let safeConv = try Self.segment(conv)
        return try await get("v1/conversations/\(safeConv)/carts/\(cart)/handoff")
    }

    public func share(_ path: String, in conv: String?) async throws -> SharedLink {
        struct Body: Encodable { var path: String; var conv: String? }
        return try await send("POST", "v1/shares", body: Body(path: path, conv: conv))
    }

    public func stopSharing(_ id: String) async throws {
        let safe = try Self.segment(id)
        var request = makeRequest("DELETE", "v1/shares/\(safe)")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession().data(for: request)
        } catch let error as URLError {
            throw AgentError.couldNotReach(error, at: address.url)
        }
        // Already stopped or expired is what you wanted.
        if (response as? HTTPURLResponse)?.statusCode == 404 { return }
        try Self.check(response, body: data)
    }

    public func nextPageCheck() async throws -> PageCheckRequest? {
        // The agent holds the request for up to 25 seconds when there's nothing to check.
        let request = makeRequest("GET", "v1/renders/next", timeout: 40)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession().data(for: request)
        } catch let error as URLError {
            throw AgentError.couldNotReach(error, at: address.url)
        }
        guard let http = response as? HTTPURLResponse else { throw AgentError.badResponse }
        if http.statusCode == 204 { return nil }
        if http.statusCode == 404 { throw AgentError.needsUpdate }
        try Self.check(response, body: data)
        do {
            return try JSONDecoder().decode(PageCheckRequest.self, from: data)
        } catch {
            throw AgentError.badResponse
        }
    }

    public func nextMacJob(_ hello: MacHello) async throws -> MacJob? {
        // Held for up to 25 seconds when there's nothing to do, like a page check.
        var request = makeRequest("POST", "v1/macs/next", timeout: 40)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(hello)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession().data(for: request)
        } catch let error as URLError {
            throw AgentError.couldNotReach(error, at: address.url)
        }
        guard let http = response as? HTTPURLResponse else { throw AgentError.badResponse }
        if http.statusCode == 204 { return nil }
        if http.statusCode == 404 { throw AgentError.needsUpdate }
        try Self.check(response, body: data)
        do {
            return try JSONDecoder().decode(MacJob.self, from: data)
        } catch {
            throw AgentError.badResponse
        }
    }

    public func reportMacJob(_ id: String, result: Data) async throws {
        let safe = try Self.segment(id)
        var request = makeRequest("POST", "v1/macs/jobs/\(safe)")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = result
        do {
            let (data, response) = try await urlSession().data(for: request)
            try Self.check(response, body: data)
        } catch let error as URLError {
            throw AgentError.couldNotReach(error, at: address.url)
        }
    }

    public func reportPageCheck(_ id: String, result: PageCheckResult, picture: Data?) async throws {
        let safe = try Self.segment(id)
        // The picture first: the agent goes on as soon as it has the result.
        if let picture {
            var request = makeRequest("POST", "v1/renders/\(safe)/image")
            request.setValue("image/png", forHTTPHeaderField: "Content-Type")
            request.httpBody = picture
            do {
                let (data, response) = try await urlSession().data(for: request)
                try Self.check(response, body: data)
            } catch let error as URLError {
                throw AgentError.couldNotReach(error, at: address.url)
            }
        }
        let _: [String: Bool] = try await send("POST", "v1/renders/\(safe)", body: result)
    }

    /// A project path for a URL: each part percent-encoded, nothing that climbs out. A
    /// trailing `/` stays, for a folder's page. nil for `..`, `.`, empty parts or a leading `/`.
    static func filePath(_ path: String) -> String? {
        var parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let trailing = parts.count > 1 && parts.last == ""
        if trailing { parts.removeLast() }
        if parts == [""] { return "" }
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0") }) else {
            return nil
        }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = parts.compactMap { $0.addingPercentEncoding(withAllowedCharacters: allowed) }
        guard encoded.count == parts.count else { return nil }
        return encoded.joined(separator: "/") + (trailing ? "/" : "")
    }

    /// `base` with `path` (already percent-encoded) after the base's own path.
    static func url(on base: URL, percentEncodedPath path: String) -> URL? {
        guard var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        var prefix = c.percentEncodedPath
        if !prefix.hasSuffix("/") { prefix += "/" }
        c.percentEncodedPath = prefix + path
        c.query = nil
        c.fragment = nil
        return c.url
    }

    // MARK: Events

    public func events() -> AsyncStream<AgentStreamUpdate> {
        let request = makeRequest("GET", "v1/events", accept: "text/event-stream", timeout: 60 * 60 * 24)
        let client = self
        return AsyncStream { continuation in
            let task = Task {
                var backoff: UInt64 = 1
                while !Task.isCancelled {
                    do {
                        // Asked again each time: the private network may have restarted.
                        let session = try await client.urlSession()
                        let (bytes, response) = try await session.bytes(for: request)
                        try Self.check(response, body: nil)
                        continuation.yield(.connected)
                        backoff = 1
                        var parser = ServerSentEventParser()
                        for try await byte in bytes {
                            if let sse = parser.feed(byte), let event = AgentEvent.decode(sse.data) {
                                continuation.yield(.event(event))
                            }
                        }
                        continuation.yield(.disconnected("The connection closed."))
                    } catch is CancellationError {
                        break
                    } catch let error as AgentError {
                        continuation.yield(.disconnected(error.localizedDescription))
                        if error == .unauthorized { break }
                    } catch let error as URLError {
                        if Task.isCancelled { break }
                        continuation.yield(.disconnected(AgentError.couldNotReach(error, at: client.address.url).localizedDescription))
                    } catch {
                        if Task.isCancelled { break }
                        continuation.yield(.disconnected(error.localizedDescription))
                    }
                    try? await Task.sleep(nanoseconds: backoff * 1_000_000_000)
                    backoff = min(backoff * 2, 30)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Plumbing

    /// The private network's session for an address on it, when Kip has one; else the
    /// direct session.
    func urlSession() async throws -> URLSession {
        if let network, PrivateNetworkAddress.contains(address.url) {
            return try await network.session()
        }
        return directSession
    }

    /// Ids go into paths; planloop's are `c_…`, `r_…`, `tc_…`, exeat's similar. Refuse anything else.
    static func segment(_ id: String) throws -> String {
        let ok = !id.isEmpty && id.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-"
        }
        guard ok else { throw AgentError.badResponse }
        return id
    }

    func makeRequest(_ method: String, _ path: String, accept: String = "application/json", timeout: TimeInterval? = nil) -> URLRequest {
        var request = URLRequest(url: address.url.appending(path: path))
        request.httpMethod = method
        if !address.token.isEmpty {
            request.setValue("Bearer \(address.token)", forHTTPHeaderField: "Authorization")
        }
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let timeout { request.timeoutInterval = timeout }
        return request
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        try await perform(makeRequest("GET", path))
    }

    private func send<T: Decodable, B: Encodable>(_ method: String, _ path: String, body: B) async throws -> T {
        var request = makeRequest(method, path)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return try await perform(request)
    }

    /// A request with no body whose answer only matters for its status (DELETE).
    private func sendWithoutBody(_ method: String, _ path: String) async throws {
        var request = makeRequest(method, path)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession().data(for: request)
        } catch let error as URLError {
            throw AgentError.couldNotReach(error, at: address.url)
        }
        try Self.check(response, body: data)
    }

    private func sendIgnoringReply(_ method: String, _ path: String, body: [String: String] = [:]) async throws {
        struct Anything: Decodable {}
        let _: Anything = try await send(method, path, body: body)
    }

    private func perform<T: Decodable>(_ request: URLRequest) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession().data(for: request, delegate: taskDelegate)
        } catch let error as URLError {
            throw AgentError.couldNotReach(error, at: address.url)
        }
        try Self.check(response, body: data)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw AgentError.badResponse
        }
    }

    /// The agent's errors are `{error, code?}`; the codes Kip knows become plain words, so a
    /// person never sees the agent's own wording for them.
    static func check(_ response: URLResponse, body: Data?) throws {
        guard let http = response as? HTTPURLResponse else { throw AgentError.badResponse }
        if (200..<300).contains(http.statusCode) { return }
        struct Problem: Decodable { var error: String?; var code: String?; var agent: String? }
        let problem = body.flatMap { try? JSONDecoder().decode(Problem.self, from: $0) }
        switch problem?.code {
        case "bad_code": throw AgentError.badCode
        case "not_admin", "mac_only", "owner_only": throw AgentError.notAllowed
        case "unpaired": throw AgentError.unauthorized
        case "too_large": throw AgentError.attachmentTooLarge
        case "secret_file": throw AgentError.attachmentPrivate
        case "empty": throw AgentError.attachmentEmpty
        case "subscription_sign_in_required":
            if let req = SubscriptionSignInRequirement.extract(code: problem?.code, agent: problem?.agent, error: problem?.error) {
                throw AgentError.subscriptionSignInRequired(agent: req.agent, message: problem?.error ?? "")
            }
        case "client_message_id_conflict": throw AgentError.clientMessageIDConflict
        default: break
        }
        if http.statusCode == 409,
           let req = SubscriptionSignInRequirement.extract(code: problem?.code, agent: problem?.agent, error: problem?.error) {
            throw AgentError.subscriptionSignInRequired(agent: req.agent, message: problem?.error ?? "")
        }
        if http.statusCode == 401 { throw AgentError.unauthorized }
        // Too big for your Mac to even read: no code, only the status.
        if http.statusCode == 413 { throw AgentError.attachmentTooLarge }
        let message = problem?.error ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
        throw AgentError.server(http.statusCode, message)
    }
}

/// Keep both the Mac's token and any provider key on the original sign-in request.
private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

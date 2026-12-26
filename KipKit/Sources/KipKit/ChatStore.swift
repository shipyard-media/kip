import Foundation
import Observation

/// Everything Kip shows, kept in step with the agent on your Mac: the conversations, the messages of the
/// ones you've opened, what the agent is doing, and what's waiting for you.
@Observable
@MainActor
public final class ChatStore {
    public enum Connection: Equatable {
        /// No agent paired yet.
        case notSetUp
        case connecting
        case connected
        /// Paired, but the agent can't be reached right now.
        case offline(String)
    }

    public private(set) var connection: Connection
    public private(set) var address: AgentAddress?
    public private(set) var agent: AgentHealth?
    public private(set) var conversations: [ConversationSummary] = []
    public private(set) var messages: [String: [ChatMessage]] = [:]
    /// The run each conversation is waiting on.
    public private(set) var activeRuns: [String: String] = [:] {
        didSet {
            keepBoats(Set(oldValue.keys).symmetricDifference(activeRuns.keys))
            for conv in stopsWanted where activeRuns[conv] != nil {
                stopsWanted.remove(conv)
                Task { await stopRun(in: conv) }
            }
        }
    }
    /// Conversations where you tapped Stop before the request had started: it stops as soon as it
    /// has (kip#239).
    private var stopsWanted: Set<String> = []
    /// Conversations where Kip runs ordinary commands on your Mac without asking (kip#238).
    public private(set) var commandsAllowed: Set<String> = []
    /// When each conversation's boat rocks, and when it last stopped (kip#212). Here rather than in
    /// a view, so the boat never starts over when one line takes another's place.
    public private(set) var boats: [String: BoatClock] = [:]
    /// Runs seen starting or ending over the event stream, so a send receipt that arrives late
    /// doesn't mark a message queued after its run has already started or finished.
    @ObservationIgnored private var startedRuns: Set<String> = []
    @ObservationIgnored private var endedRuns: Set<String> = []
    /// Runs that ended because an agent wasn't signed in. Getting one back for a message sent
    /// again means it wasn't really sent again.
    @ObservationIgnored private var refusedRuns: Set<String> = []
    /// Runs seen waiting behind another run (a queued event, a queued receipt, or history's
    /// queued list). When one of these starts, it is a follow-up being promoted, not a new send.
    @ObservationIgnored private var queuedRuns: Set<String> = []
    /// Assistant reply rows closed by a tool event rather than settled by their own content event.
    @ObservationIgnored private var toolClosedMessages: Set<String> = []
    /// Runs where a subscription-agent tool (`agent.agy`, `agent.<agent>`) ran. That tool wraps the
    /// whole reply, so text streamed while it ran is the reply itself, not pre-tool commentary.
    @ObservationIgnored private var subscriptionAgentRuns: Set<String> = []
    /// Tool-closed reply rows whose text streamed while a subscription-agent tool was running.
    @ObservationIgnored private var agentStreamedMessages: Set<String> = []
    /// What the agent is doing right now in a conversation ("Using shell.exec").
    public private(set) var activity: [String: String] = [:]
    /// What the agent did in each conversation, reply by reply, oldest first.
    public private(set) var work: [String: [WorkStep]] = [:]
    /// How long each finished reply took, by run.
    public private(set) var runTimes: [String: RunTime] = [:]
    /// Suggested models put away here, so a history read before your Mac heard of it doesn't
    /// bring the card back.
    private var putAwayOffers: Set<String> = []
    /// How often a conversation's saved messages have come in: when it opens, and again each time
    /// your Mac is back. The conversation finds its place anew then.
    public private(set) var historyLoads: [String: Int] = [:]
    /// The words behind a reply's steps, by run and step: loaded when you open them.
    public private(set) var stepTexts: [String: [String: String]] = [:]
    /// The steps the agent is working through in each conversation, for its latest request.
    public private(set) var plans: [String: AgentPlan] = [:]
    /// The coding agent working on your project in a conversation, by the name people know it
    /// by ("Grok Build"), while that tool runs.
    public private(set) var activityAgent: [String: String] = [:]
    /// The last run's error, shown under the conversation until you send again.
    public private(set) var runErrors: [String: String] = [:]
    /// The last run stopped at today's usage limit, shown under the conversation with a way to
    /// raise it, until you send again.
    public private(set) var limitHits: [String: UsageLimitHit] = [:]
    /// The last send or run stopped because a coding agent subscription is not signed in.
    public private(set) var reauthNeeded: [String: SubscriptionSignInRequirement] = [:]
    public private(set) var profile: UserProfile?
    /// Whose space this device works in on the Mac (`GET /v1/me`). nil until it's read; a Mac
    /// from before family spaces reads as the owner's.
    public private(set) var me: KipMe?
    /// Whether this device works in the Mac owner's own space. True until the Mac says
    /// otherwise, so nothing the owner can change is hidden from them while it's read.
    public var isMacOwner: Bool { me?.isOwner ?? true }
    /// Everyone who uses this Mac's Kip, for its owner (`loadFamily()`).
    public private(set) var family = KipFamily(people: [])
    /// A profile event can arrive while a GET is waiting for its response.
    private var profileRevision = 0
    /// Today's model use and the daily limit, once Settings or a limit card has read it.
    public private(set) var usage: UsageSummary?
    /// Kip on the Mac's latest Doctor report, as other devices see it.
    public private(set) var doctorReport: DoctorReport?
    /// On the Mac: another device asked for a Doctor fix (request id, fix id). Set by Kip on
    /// the Mac, which runs it and says so in its next report.
    @ObservationIgnored public var onDoctorFixRequested: (@MainActor (String, String) -> Void)?
    /// Pending approvals and questions, oldest first.
    public private(set) var approvals: [Approval] = [] {
        didSet { keepBoats(Set((oldValue + approvals).compactMap(\.conv))) }
    }
    /// Runs currently stopping (`Stop` tapped or `cancelling` event received).
    public private(set) var cancellingRuns: Set<String> = []
    @ObservationIgnored private var serverCancellingRuns: Set<String> = []
    /// Local message IDs whose send has exceeded `slowSendThreshold` without confirmation.
    public private(set) var slowSendingIDs: Set<String> = []
    /// Conversations where a non-busy optimistic send is awaiting its initial run.
    public private(set) var optimisticWorkingConversations: Set<String> = [] {
        didSet { keepBoats(oldValue.symmetricDifference(optimisticWorkingConversations)) }
    }
    /// Maps a local temporary conversation ID (`local-conv-...`) to its promoted server ID.
    public private(set) var promotedConversations: [String: String] = [:]
    @ObservationIgnored private var slowSendingTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var slowSendThreshold: Duration = .milliseconds(1500)
    @ObservationIgnored private var pendingCreations: [String: Task<String?, Never>] = [:]
    @ObservationIgnored private var pendingCreationAliases: [String: String?] = [:]
    @ObservationIgnored private var viewIdentities: [String: String] = [:]
    @ObservationIgnored private var appliedSteers: [String: String?] = [:]
    @ObservationIgnored private var rejectedSteers: [String: String] = [:]
    @ObservationIgnored private var promotedSteers: [String: String] = [:]
    @ObservationIgnored private var promotingQueuedRuns: Set<String> = []
    @ObservationIgnored private var cancellingQueuedRuns: Set<String> = []
    private var pendingInterruptRuns: Set<String> = []
    /// What the agent showed you in each conversation, oldest first.
    public private(set) var previews: [String: [AgentPreview]] = [:]
    /// Carts the agent filled for you, per conversation.
    public private(set) var carts: [String: [AgentCart]] = [:]
    /// Media, files and links in each conversation, for the inspector: what your Mac listed,
    /// with what `assets.updated` added since. The inspector reads `assets(in:)`.
    public private(set) var assets: [String: ConversationAssets] = [:]
    /// Conversations whose Mac is too old to list their media, files and links: Kip finds them
    /// in the conversation on this device instead, so they keep up as messages arrive.
    public private(set) var derivedAssets: Set<String> = []
    /// Conversations whose media, files and links are being read.
    public private(set) var loadingAssets: Set<String> = []
    /// What `assets.updated` added while a read was on its way, laid over its answer. Removed
    /// when the conversation is, so an answer for a deleted conversation is dropped.
    @ObservationIgnored private var assetsDuringLoad: [String: ConversationAssets] = [:]
    /// Where a browser on your other devices reaches this Mac (its address on Kip's private
    /// network), for share links. The app sets it on the Mac; nil elsewhere.
    @ObservationIgnored public var shareBase: (@MainActor () -> URL?)?
    @ObservationIgnored private var pictures: [String: Data] = [:]
    @ObservationIgnored private var htmlTitles: [String: String?] = [:]
    @ObservationIgnored private var verifiedHTMLPaths: [String: AgentPreview?] = [:]
    public private(set) var htmlPathRevision = 0
    /// Approvals and questions that ran out of time before you answered. Each stays in its
    /// conversation, with Try Again, until you try again or send something else there.
    public private(set) var timedOut: [Approval] = []
    /// A failed action to show once (approving after it expired, for instance).
    public var alert: String?

    #if os(macOS)
    /// On the Mac, remembers that the person chose Disconnect, so Kip doesn't pair itself with
    /// the local agent again on the next launch. Only the app's own store remembers it.
    /// Internal, not private, so tests can give a store its own defaults.
    @ObservationIgnored var localDisconnectMemory = LocalMacDisconnectMemory(defaults: nil)
    /// Counted up on the Mac each time the person disconnects, so an auto-pair attempt that
    /// was already under way doesn't undo that Disconnect.
    @ObservationIgnored public private(set) var localDisconnectCount = 0
    #endif
    /// Small pictures of photos and videos in conversations, by attachment id.
    public private(set) var thumbnails: [String: Data] = [:]
    /// The models your Mac can answer with, and the app-wide default. Empty with a Mac whose
    /// agent can't change models from here.
    public private(set) var modelList = ModelList(models: [], defaultAlias: nil)
    /// Latest coding agents list fetched on this session, used to reconcile subscription auth state.
    public private(set) var codingAgentsCache: CodingAgentList?
    /// The model services that take a key, and whether your Mac has one. nil until Settings has
    /// asked, and when this Mac doesn't say: it's older, or it isn't yours.
    public private(set) var modelKeys: [ModelKey]?
    /// The services Kip can look things up with, and whether each has a key. nil when your Mac
    /// can't say.
    public private(set) var searchKeys: [ModelKey]?
    /// The one it looks things up with, by id.
    public private(set) var searchService: String?
    /// Whether a search with it would work now, and if not, why. nil when your Mac can't say.
    public private(set) var searchState: WebSearchChoice.State?
    /// What Kip may reach on your Mac, for its owner. nil until Settings has asked, and when
    /// your Mac can't say.
    public private(set) var siteAccess: SiteAccess?
    /// Switch cards the agent offered, by conversation, until you tap Switch or Not Now.
    public private(set) var modelOffers: [String: [ModelOffer]] = [:]
    /// Conversations where coding work started on a Mac with no coding tool, until answered.
    public private(set) var codingToolOffers: Set<String> = []
    /// The plans of the person using this device. nil until loaded, and from a Mac that can't say.
    public private(set) var ownPlans: [OwnPlan]?
    /// The reply under which to offer a family member a plan of their own, by conversation.
    public private(set) var planOffers: [String: String] = [:]
    /// The plan whose sign-in ended, and the reply that came without it, by conversation.
    public private(set) var planSignInsEnded: [String: (run: String, plan: String)] = [:]
    /// What a plan's limit did to a reply, by run.
    public private(set) var planLimits: [String: PlanLimit] = [:]
    /// Cards about a limit that were answered here.
    private var answeredLimits: Set<String> = []
    /// A plan the Mac finished getting ready after its sheet was closed.
    public var planNowReady: ModelPlan?
    @ObservationIgnored private var gettingPlansReady: [String: Task<Void, Never>] = [:]
    /// Settings cards Kip offered, by conversation, until you tap Not Now or put a changed
    /// card away.
    public private(set) var settingsOffers: [String: [SettingsOffer]] = [:]
    /// Goes up when the default coding agent changed from a settings card, so Settings reads
    /// the agents again.
    public private(set) var codingAgentsRevision = 0
    /// The model picked for a new message before it's sent. nil: the default.
    public var newMessageModel: String?
    /// Reminders and scheduled tasks: those waiting, soonest first, then those that ended this
    /// week. Empty with a Mac too old to keep them.
    public private(set) var scheduled: [ScheduledItem] = []
    /// Whether the schedule is known: read from your Mac at least once since this device
    /// connected to it, or your Mac said it keeps no reminders. Until then an empty list means
    /// "not read yet", not "nothing scheduled", and this device's reminder notifications stay.
    public private(set) var scheduleLoaded = false
    /// Goes up whenever the schedule changes here: a schedule event, a cancel, a new pairing.
    /// A read that started before the latest change doesn't replace what that change did.
    private var scheduleRevision = 0
    /// Which Mac this device is connected to, counted up on each pairing or disconnect, so an
    /// answer from the previous Mac is ignored.
    private var pairing = 0
    /// The session used to reach a newly paired Mac; nil for the usual one. Tests set their own.
    var connectSession: URLSession?
    /// For each item, how many times a schedule event changed it, to tell whether a cancel's
    /// item was changed elsewhere while the cancel was on its way.
    private var itemChanges: [String: Int] = [:]

    /// Kip's own way to reach your Mac from anywhere, when the app has one. Set it before
    /// `start()`.
    public var network: (any PrivateNetwork)? {
        didSet {
            if let address, service is AgentClient {
                service = AgentClient(address: address, network: network)
            }
        }
    }
    private var service: (any AgentService)?
    private var streamTask: Task<Void, Never>?
    private let saved: AddressStore?
    private var opened: Set<String> = []
    /// Photos and files in messages that haven't reached your Mac yet, kept for Try Again.
    private var outgoing: [String: OutgoingAttachment] = [:]
    /// Copies of photos and files opened from a conversation, for Quick Look.
    private var files: [String: URL] = [:]
    private var loadingPreviews: Set<String> = []

    /// What you ticked in the lists in each request's replies: conversation, run, then the
    /// thing's number.
    private var ticked: [String: [String: [Int: Bool]]] = [:]
    @ObservationIgnored private var unsentTicks = UnsentTicks(defaults: nil)
    @ObservationIgnored private var sendingTicks = false

    /// What Kip made in every conversation, newest first, as far as it's been read.
    public private(set) var made: [MadeThing] = []
    @ObservationIgnored private var madeNext: String?
    @ObservationIgnored private var loadingMade = false

    /// A store with no agent and nothing saved: for previews and tests.
    public init(service: (any AgentService)? = nil, address: AgentAddress? = nil) {
        self.service = service
        self.address = address
        self.saved = nil
        connection = service == nil ? .notSetUp : .connecting
    }

    private init(saved: AddressStore) {
        self.saved = saved
        unsentTicks = UnsentTicks(defaults: .standard)
        if let address = saved.load() {
            self.address = address
            service = AgentClient(address: address)
            connection = .connecting
        } else {
            connection = .notSetUp
        }
    }

    /// The app's store: the paired agent from the Keychain, or the demo agent when the
    /// environment has `KIP_DEMO=1` (screenshots, previews). The demo screens `pairing` and
    /// `unpaired` start with nothing paired, the way a new iPhone does.
    public static func live(environment: [String: String] = ProcessInfo.processInfo.environment) -> ChatStore {
        if environment["KIP_DEMO"] == "1" {
            if DemoAgent.unpairedScreens.contains(environment["KIP_DEMO_SCREEN"] ?? "") {
                return ChatStore()
            }
            return ChatStore(service: DemoAgent(), address: DemoAgent.address)
        }
        let store = ChatStore(saved: .shared)
        #if os(macOS)
        store.localDisconnectMemory = LocalMacDisconnectMemory(defaults: .standard)
        #endif
        return store
    }

    #if os(macOS)
    /// Whether the person chose Disconnect on this Mac since they last paired.
    public var localAgentDisconnectedByUser: Bool { localDisconnectMemory.disconnectedByUser }
    #endif

    public var isSetUp: Bool { address != nil }

    /// Whether this store keeps its agent address (the app's store does; previews and tests don't).
    public var persistsAddress: Bool { saved != nil }

    public var isConnected: Bool { connection == .connected }

    public var pendingApprovals: [Approval] { approvals.filter(\.isPending) }

    /// Whether your Mac takes photos and files. An older agent doesn't, so Kip doesn't offer them.
    public var canAttach: Bool { agent?.capabilities.contains("attachments") ?? false }
    public var supportsFastSubmit: Bool { agent?.supportsFastSubmit ?? false }
    public var supportsMidRunSteer: Bool { agent?.supportsMidRunSteer ?? false }
    public var supportsCreateAndSend: Bool { agent?.supportsCreateAndSend ?? false }

    // MARK: Connecting

    /// Starts listening to the agent and loads the conversation list.
    public func start() {
        guard let service, streamTask == nil else { return }
        connection = .connecting
        let stream = service.events()
        streamTask = Task { [weak self] in
            for await update in stream {
                guard let self else { return }
                self.handle(update)
            }
        }
        Task { await refresh() }
        Task { await refreshMe() }
        Task { await loadOwnPlans() }
    }

    /// Reads whose space this device works in.
    public func refreshMe() async {
        guard let service else { return }
        let generation = pairing
        if let fresh = try? await service.me(), generation == pairing {
            me = fresh
        }
    }

    // MARK: Family (the owner's Mac adds people)

    /// Reads who uses this Mac's Kip. An answer that doesn't come keeps what was known.
    public func loadFamily() async {
        guard let service, isMacOwner else {
            family = KipFamily(people: [])
            return
        }
        let generation = pairing
        if let fresh = try? await service.family(), generation == pairing { family = fresh }
    }

    public func addPerson(named name: String, alias: String?) async throws -> NewKipPerson {
        guard let service else { throw AgentError.notConnected }
        return try await service.addPerson(named: name, alias: alias)
    }

    public func setModel(_ alias: String?, forPerson id: String) async throws {
        guard let service else { throw AgentError.notConnected }
        try await service.setModel(alias, forPerson: id)
    }

    /// A family member's Kip with nothing to answer with yet: only the person who set Kip up can
    /// change that, on their Mac (kip#202).
    public var waitsForTheMacsOwner: Bool {
        guard let me else { return false }
        return !me.isOwner && me.canChat == false
    }

    /// How the plans and keys stand together, for the sentences in Settings.
    public func plansAndKeys(agents: CodingAgentList?) -> PlansAndKeys {
        PlansAndKeys(
            plans: ModelPlan.all.filter { $0.state(agents: agents, models: modelList) == .ready },
            defaultPlan: ModelPlan.plan(defaultModel?.subscriptionAgentID),
            savedKeys: modelKeys?.filter(\.saved) ?? [],
            canSearch: searchKey.map { $0.saved && $0.usable } ?? false,
            hasFamily: !family.members.isEmpty
        )
    }

    public func removePerson(_ id: String) async throws {
        guard let service else { throw AgentError.notConnected }
        try await service.removePerson(id)
    }

    public func newPairingCode(forPerson id: String) async throws -> PairingOffer {
        guard let service else { throw AgentError.notConnected }
        return try await service.newPairingCode(forPerson: id)
    }

    public func newOwnLoginCode() async throws -> PairingOffer {
        guard let service else { throw AgentError.notConnected }
        return try await service.newOwnLoginCode()
    }

    public func stop() {
        streamTask?.cancel()
        streamTask = nil
    }

    /// Checks the agent answers with this address and token, then saves them and connects.
    public func connect(to address: AgentAddress) async throws {
        try await connect(to: address, onlyIfUnpaired: false)
    }

    /// Connects only while this device has no agent yet, for pairing this Mac's Kip with the
    /// local agent it started itself. Returns false, changing nothing, when an agent is already
    /// set up, including one paired while the new address was being checked.
    @discardableResult
    public func connectIfUnpaired(to address: AgentAddress) async throws -> Bool {
        guard self.address == nil else { return false }
        return try await connect(to: address, onlyIfUnpaired: true)
    }

    @discardableResult
    private func connect(to address: AgentAddress, onlyIfUnpaired: Bool) async throws -> Bool {
        let client = AgentClient(address: address, session: connectSession, network: network)
        let health = try await client.health()
        if onlyIfUnpaired, self.address != nil { return false }
        stop()
        saved?.save(address)
        #if os(macOS)
        if saved != nil { localDisconnectMemory.setDisconnectedByUser(false) }
        #endif
        self.address = address
        service = client
        profile = nil
        agent = health
        conversations = []
        messages = [:]
        previews = [:]
        carts = [:]
        clearAssets()
        pictures = [:]
        htmlTitles = [:]
        verifiedHTMLPaths = [:]
        thumbnails = [:]
        outgoing = [:]
        files = [:]
        opened = []
        approvals = []
        timedOut = []
        runErrors = [:]
        limitHits = [:]
        reauthNeeded = [:]
        codingAgentsCache = nil
        family = KipFamily(people: [])
        take(keys: nil)
        take(search: nil)
        siteAccess = nil
        modelList = ModelList(models: [], defaultAlias: nil)
        toolClosedMessages = []
        subscriptionAgentRuns = []
        agentStreamedMessages = []
        startedRuns = []
        endedRuns = []
        refusedRuns = []
        queuedRuns = []
        stopsWanted = []
        commandsAllowed = []
        activeRuns = [:]
        activity = [:]
        activityAgent = [:]
        runErrors = [:]
        limitHits = [:]
        work = [:]
        runTimes = [:]
        forgetTicksAndMade()
        stepTexts = [:]
        plans = [:]
        modelOffers = [:]
        codingToolOffers = []
        ownPlans = nil
        planOffers = [:]
        planSignInsEnded = [:]
        planLimits = [:]
        answeredLimits = []
        planNowReady = nil
        for task in gettingPlansReady.values { task.cancel() }
        gettingPlansReady = [:]
        settingsOffers = [:]
        resetTransientState()
        // The previous Mac's reminders: its list, and whether it was read.
        pairing += 1
        me = nil
        scheduled = []
        scheduleLoaded = false
        itemChanges = [:]
        start()
        return true
    }

    /// Pairs this device using a one-time code from your Mac's QR code, then connects. The
    /// code becomes this device's own token, which your Mac can remove on its own later.
    public func pair(with invite: PairingInvite, deviceName: String) async throws {
        let address = try await AgentClient.pair(invite, name: deviceName, network: network)
        try await connect(to: address)
    }

    // MARK: Paired devices (your Mac only)

    /// The devices paired with your Mac. Throws `AgentError.notAllowed` anywhere but the Mac
    /// that runs the agent, which is how Settings knows whether to offer pairing.
    public func pairedDevices() async throws -> [PairedDevice] {
        guard let service else { throw AgentError.notConnected }
        return try await service.devices()
    }

    public func newPairingCode() async throws -> PairingOffer {
        guard let service else { throw AgentError.notConnected }
        return try await service.newPairingCode()
    }

    public func removeDevice(_ id: String) async throws {
        guard let service else { throw AgentError.notConnected }
        try await service.removeDevice(id)
    }

    /// The websites you always allow, for Settings.
    public func allowedSites() async throws -> [String] {
        guard let service else { throw AgentError.notConnected }
        return try await service.allowedSites()
    }

    public func removeAllowedSite(_ site: String) async throws {
        guard let service else { throw AgentError.notConnected }
        try await service.removeAllowedSite(site)
    }

    /// The kinds of software you always allow Kip to install, for Settings.
    public func allowedSoftware() async throws -> [AllowedSoftware] {
        guard let service else { throw AgentError.notConnected }
        return try await service.allowedSoftware()
    }

    public func removeAllowedSoftware(_ kind: String) async throws {
        guard let service else { throw AgentError.notConnected }
        try await service.removeAllowedSoftware(kind)
    }

    // MARK: Connectors

    /// Online services the agent can use. Throws when your Mac doesn't know about them yet,
    /// which is how Settings knows to leave the section out.
    public func connectors() async throws -> ConnectorList {
        try await connected().connectors()
    }

    public func saveConnector(name: String, url: String, token: String?) async throws -> ConnectorList {
        try await connected().saveConnector(name: name, url: url, token: token)
    }

    public func removeConnector(_ name: String) async throws -> ConnectorList {
        try await connected().removeConnector(name)
    }

    public func startConnectorSignIn(_ name: String, returningTo address: URL) async throws -> ConnectorList {
        try await connected().startConnectorSignIn(name, returningTo: address)
    }

    public func finishConnectorSignIn(_ name: String, callback: String) async throws -> ConnectorList {
        try await connected().finishConnectorSignIn(name, callback: callback)
    }

    public func cancelConnectorSignIn(_ name: String) async throws -> ConnectorList {
        try await connected().cancelConnectorSignIn(name)
    }

    // MARK: Skills

    /// Whether your Mac lists its skills: Settings shows them only then.
    public var canListSkills: Bool {
        agent?.capabilities.contains("skills") == true
    }

    public func skills() async throws -> SkillList {
        try await connected().skills()
    }

    public func setSkill(_ name: String, on: Bool) async throws -> SkillList {
        try await connected().setSkill(name, on: on)
    }

    public func removeSkill(_ name: String) async throws -> SkillList {
        try await connected().removeSkill(name)
    }

    // MARK: Connections

    /// GitHub as your Mac sees it. Throws when your Mac doesn't know about connections yet,
    /// which is how Settings knows to leave the section out.
    public func gitHub() async throws -> GitHubConnection {
        try await connected().gitHub()
    }

    public func startGitHubSignIn() async throws -> GitHubConnection {
        try await connected().startGitHubSignIn()
    }

    public func cancelGitHubSignIn() async throws -> GitHubConnection {
        try await connected().cancelGitHubSignIn()
    }

    public func disconnectGitHub() async throws -> GitHubConnection {
        try await connected().disconnectGitHub()
    }

    public func refreshGitHubRepositories() async throws -> GitHubConnection {
        try await connected().refreshGitHubRepositories()
    }

    public func google() async throws -> GoogleConnection {
        try await connected().google()
    }

    public func startGoogleSignIn() async throws -> GoogleConnection {
        try await connected().startGoogleSignIn()
    }

    public func finishGoogleSignIn(callback: URL) async throws -> GoogleConnection {
        try await connected().finishGoogleSignIn(callback: callback)
    }

    public func cancelGoogleSignIn() async throws -> GoogleConnection {
        try await connected().cancelGoogleSignIn()
    }

    public func disconnectGoogle() async throws -> GoogleConnection {
        try await connected().disconnectGoogle()
    }

    /// Apple Contacts, Notes and Reminders on your Mac. Throws when your Mac doesn't know them
    /// yet, which is how Settings knows to leave them out.
    public func appleConnections() async throws -> AppleConnections {
        try await connected().appleConnections()
    }

    public func setAppleConnection(_ kind: AppleConnections.Kind, enabled: Bool) async throws -> AppleConnections {
        try await connected().setAppleConnection(kind, enabled: enabled)
    }

    public func pullRequest(_ ref: PullRequestRef) async throws -> PullRequestStatus {
        try await connected().pullRequest(ref)
    }

    public func merge(_ ref: PullRequestRef, sha: String) async throws {
        try await connected().merge(ref, sha: sha)
    }

    private func connected() throws -> any AgentService {
        guard let service else { throw AgentError.notConnected }
        return service
    }

    // MARK: Coding agents (adding and removing: your Mac only)

    public func codingAgents() async throws -> CodingAgentList {
        guard let service else { throw AgentError.notConnected }
        let list = try await service.codingAgents()
        codingAgentsCache = list
        modelList = modelList.reconciling(codingAgents: list)
        return list
    }

    public func addCodingAgent(_ id: String) async throws {
        guard let service else { throw AgentError.notConnected }
        try await service.addCodingAgent(id)
    }

    public func addUncheckedCodingAgent(recipe: String) async throws {
        guard let service else { throw AgentError.notConnected }
        try await service.addUncheckedCodingAgent(recipe: recipe)
    }

    public func updateCodingAgent(_ id: String) async throws {
        guard let service else { throw AgentError.notConnected }
        try await service.updateCodingAgent(id)
    }

    public func removeCodingAgent(_ id: String) async throws {
        guard let service else { throw AgentError.notConnected }
        try await service.removeCodingAgent(id)
    }

    /// Makes an added agent the one that does coding work when you don't name one.
    public func setDefaultAgent(_ id: String?) async throws {
        guard let service else { throw AgentError.notConnected }
        try await service.setDefaultAgent(id)
    }

    // MARK: Signing coding agents in (Kip on the Mac that runs them, only)

    /// Keys are typed only on the Mac that runs the agents. Elsewhere this refuses before
    /// anything is sent, and the Mac's agent refuses too.
    private func macService() throws -> AgentService {
        #if os(macOS)
        guard let service else { throw AgentError.notConnected }
        return service
        #else
        throw AgentError.notAllowed
        #endif
    }

    public func signInStatus(_ id: String) async throws -> SignInStatus {
        try await macService().signInStatus(id)
    }

    public func signIn(_ id: String, method: String, value: String) async throws -> SignInChange {
        try await macService().signIn(id, method: method, value: value)
    }

    public func startAccountSignIn(_ id: String, method: String) async throws -> SignInStatus {
        try await macService().startAccountSignIn(id, method: method)
    }

    public func submitSignInCode(_ id: String, method: String, code: String) async throws -> SignInStatus {
        try await macService().submitSignInCode(id, method: method, code: code)
    }

    public func signOut(_ id: String, method: String) async throws -> SignInChange {
        try await signOut(id, method: method, cancelOnly: false)
    }

    public func signOut(_ id: String, method: String, cancelOnly: Bool) async throws -> SignInChange {
        try await macService().signOut(id, method: method, cancelOnly: cancelOnly)
    }

    // MARK: Plans of your own (kip#137)

    /// Reads this person's plans. An answer that doesn't come keeps what was known.
    public func loadOwnPlans() async {
        guard let service else {
            ownPlans = nil
            return
        }
        let generation = pairing
        do {
            let fresh = try await service.ownPlans()
            if generation == pairing { ownPlans = fresh }
        } catch AgentError.needsUpdate, AgentError.notAllowed, AgentError.server(404, _) {
            if generation == pairing { ownPlans = nil }
        } catch {
            // Out of reach for a moment.
        }
    }

    func planService() throws -> any AgentService { try connected() }

    func take(ownPlans fresh: [OwnPlan]) { ownPlans = fresh }

    public func signOutOfPlan(_ id: String) async throws {
        try await connected().signOutOfPlan(id)
        await plansChanged()
    }

    /// After signing in or out: what Kip can answer with changes with it.
    public func plansChanged() async {
        await loadOwnPlans()
        let ready = Set((ownPlans ?? []).filter { $0.state == .ready }.map(\.id))
        planSignInsEnded = planSignInsEnded.filter { !ready.contains($0.value.plan) }
        if !ready.isEmpty { planOffers = [:] }
        await refreshMe()
        await loadModels()
    }

    /// Not Now on the offer of a plan, or a plan chosen from it: it never comes back.
    public func answerPlanOffer() {
        planOffers = [:]
        guard let service else { return }
        Task { try? await service.answerPlanOffer() }
    }

    /// Not Now on "Sign In to Claude Again". From then on only the row in Settings says it.
    public func dismissEndedSignIn(in conv: String) {
        planSignInsEnded[conv] = nil
    }

    /// Not Now on the card of a request that waits for a sign-in.
    public func dismissReauth(in conv: String) {
        reauthNeeded[resolvedConversationID(conv)] = nil
    }

    /// Not Now on a request that stopped at a plan's limit.
    public func dismissLimit(_ limit: PlanLimit) {
        answeredLimits.insert(limit.run)
    }

    /// The Mac does a request that stopped at a plan's limit when the plan is ready again. It
    /// shows in the conversation as something scheduled.
    public func doItLater(_ limit: PlanLimit, in conv: String) async throws {
        try await connected().doItLater(plan: limit.plan, run: limit.run, in: conv)
        answeredLimits.insert(limit.run)
    }

    /// The limit that ended the newest request in a conversation, while nothing has been done
    /// about it.
    public func limitThatStopped(_ conv: String) -> PlanLimit? {
        guard activeRuns[conv] == nil, let run = lastRequestRun(in: conv),
              let limit = planLimits[run], limit.stopped, !answeredLimits.contains(run) else { return nil }
        // Asked for later already, here or on another device.
        let request = request(for: run, in: conv)?.text
        if scheduled.contains(where: { $0.conv == conv && $0.isActive && $0.kind == .task && $0.text == request }) { return nil }
        return limit
    }

    /// The sheet was closed while the Mac still downloads what a plan needs: says so when it's
    /// there, for as long as Kip is open.
    public func tellWhenReady(_ plan: ModelPlan) {
        guard gettingPlansReady[plan.id] == nil else { return }
        gettingPlansReady[plan.id] = Task { [weak self] in
            defer { self?.gettingPlansReady[plan.id] = nil }
            // An hour is longer than any download takes.
            for _ in 0..<720 {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled, self.address != nil else { return }
                await self.loadOwnPlans()
                switch self.ownPlans?.first(where: { $0.id == plan.id })?.state {
                case .adding, nil: continue
                case .signIn, .signInAgain:
                    self.planNowReady = plan
                    return
                default: return
                }
            }
        }
    }

    // MARK: Model keys

    /// Whether Kip has a plan or a key to answer with.
    public func hasPlanOrKey(agents: CodingAgentList?) -> Bool {
        ModelPlan.all.contains { $0.state(agents: agents, models: modelList) == .ready }
            || modelKeys?.contains { $0.saved } == true
    }

    public func loadModelKeys() async {
        guard let service, isMacOwner else {
            take(keys: nil)
            return
        }
        do {
            take(keys: try await service.modelKeys())
        } catch AgentError.needsUpdate, AgentError.notAllowed {
            take(keys: nil)
        } catch {
            // Out of reach for a moment: keep what was known.
        }
    }

    /// Saves a service's key and reads the models again, so the ones it brings can be picked
    /// at once.
    public func saveModelKey(_ id: String, value: String) async throws -> ModelKeyChange {
        let change = try await macService().saveModelKey(id, value: value)
        if let keys = change.keys { take(keys: keys) }
        await loadModels()
        await loadSearchService()
        return change
    }

    public func removeModelKey(_ id: String) async throws -> ModelKeyChange {
        let change = try await macService().removeModelKey(id)
        if let keys = change.keys { take(keys: keys) }
        await loadModels()
        await loadSearchService()
        return change
    }

    private func take(keys: [ModelKey]?) {
        modelKeys = keys.map { ModelKey.ordered($0.filter { $0.usedFor == .models }) }
        searchKeys = keys.map { $0.filter { $0.usedFor == .search } }
    }

    // MARK: Web search

    /// The service Kip looks things up with and its key, or nil when your Mac can't say.
    public var searchKey: ModelKey? {
        searchKeys?.first { $0.id == searchService }
    }

    public func loadWebSearch() async {
        await loadModelKeys()
        await loadSearchService()
    }

    private func loadSearchService() async {
        guard let service, isMacOwner else {
            // The service and its key are the owner's. Whether search works stays known.
            searchService = nil
            return
        }
        do {
            take(search: try await service.webSearch())
        } catch AgentError.needsUpdate, AgentError.notAllowed {
            take(search: nil)
        } catch {
            // Out of reach for a moment: keep what was known.
        }
    }

    public func setSearchService(_ id: String) async throws {
        take(search: try await macService().setWebSearch(id))
    }

    private func take(search: WebSearchChoice?) {
        searchService = search?.provider
        searchState = search?.state
    }

    /// Only whether search works, which anyone with a Kip on this Mac may ask: the line under a
    /// reply that couldn't be checked online shows for them too (kip#225).
    public func loadSearchState() async {
        guard let service, let choice = try? await service.webSearch() else { return }
        searchState = choice.state
    }

    // MARK: What Kip may reach

    public func loadSiteAccess() async {
        guard let service, isMacOwner else {
            siteAccess = nil
            return
        }
        do {
            siteAccess = try await service.siteAccess()
        } catch AgentError.needsUpdate, AgentError.notAllowed {
            siteAccess = nil
        } catch {
            // Out of reach for a moment: keep what was known.
        }
    }

    /// Ask about new websites, or open any. Only Kip on the owner's Mac can.
    public func setNewSites(_ choice: NewSitesChoice) async throws {
        siteAccess = try await macService().setNewSites(choice)
    }

    /// Lets the assistant use what a Mac set up earlier still lacks, and reads the models again.
    public func updateAccess() async throws {
        siteAccess = try await macService().updateAccess()
        await loadModels()
    }

    /// Forgets the token and stops listening.
    public func disconnect() {
        stop()
        #if os(macOS)
        if saved != nil { localDisconnectMemory.setDisconnectedByUser(true) }
        localDisconnectCount += 1
        #endif
        saved?.clear()
        service = nil
        profile = nil
        address = nil
        agent = nil
        connection = .notSetUp
        conversations = []
        messages = [:]
        previews = [:]
        carts = [:]
        clearAssets()
        pictures = [:]
        htmlTitles = [:]
        verifiedHTMLPaths = [:]
        approvals = []
        timedOut = []
        runErrors = [:]
        limitHits = [:]
        reauthNeeded = [:]
        codingAgentsCache = nil
        family = KipFamily(people: [])
        take(keys: nil)
        take(search: nil)
        siteAccess = nil
        modelList = ModelList(models: [], defaultAlias: nil)
        stopsWanted = []
        commandsAllowed = []
        activeRuns = [:]
        activity = [:]
        opened = []
        thumbnails = [:]
        outgoing = [:]
        files = [:]
        toolClosedMessages = []
        subscriptionAgentRuns = []
        agentStreamedMessages = []
        startedRuns = []
        endedRuns = []
        refusedRuns = []
        queuedRuns = []
        activityAgent = [:]
        runErrors = [:]
        limitHits = [:]
        work = [:]
        runTimes = [:]
        forgetTicksAndMade()
        stepTexts = [:]
        plans = [:]
        modelOffers = [:]
        codingToolOffers = []
        settingsOffers = [:]
        resetTransientState()
        pairing += 1
        me = nil
        scheduled = []
        scheduleLoaded = false
        itemChanges = [:]
    }

    /// Reloads the conversation list, the approvals and every open conversation.
    public func refresh() async {
        guard let service else { return }
        do {
            // Every time, not just the first: your Mac may have been updated while this device
            // stayed open, and what it can do (a daily limit, models) comes from here.
            agent = try await service.health()
            async let list = service.conversations()
            async let waiting = service.approvals()
            let (convs, pending) = try await (list, waiting)
            await loadModels()
            // The agent keeps your own order, like channels: new conversations on top, and a
            // reply never moves one. Preserve any unpromoted local conversations so a refresh
            // while creation is in flight (or failed awaiting Retry) doesn't kick you out.
            let localConvs = conversations.filter { isLocalConversation($0.id) && promotedConversations[$0.id] == nil }
            conversations = localConvs + convs
            take(pending: pending)
            onRefreshed?()
            for conv in convs {
                if let run = conv.activeRun { activeRuns[conv.id] = run } else {
                    activeRuns[conv.id] = nil
                    clearOptimisticWorkingIfIdle(in: conv.id)
                }
            }
            for conv in opened { await load(conv) }
            // Events may have been missed while offline or lagging: read again what the
            // inspector has shown.
            for conv in Set(assets.keys).union(derivedAssets) { await loadAssets(conv) }
            // After the conversations are shown: a slow answer here doesn't hold up the chat.
            await refreshProfile()
            await refreshSchedule()
            await sendTicks()
            await refreshMade()
        } catch {
            note(error)
        }
    }

    // MARK: Lists to tick

    /// Whether this Mac keeps ticks. An older one doesn't, and its lists stay text.
    public var canTick: Bool { agent?.capabilities.contains("ticks") == true }

    /// What you changed in the lists in a request's replies.
    public func ticks(run: String, in conv: String) -> [Int: Bool] {
        ticked[resolvedConversationID(conv)]?[run] ?? [:]
    }

    /// How many things there are to tick in the request's replies before this one. The Mac numbers
    /// them over all of its replies.
    public func firstItem(of message: ChatMessage, in conv: String) -> Int {
        guard let run = message.run, let list = messages[resolvedConversationID(conv)] else { return 0 }
        return list.prefix { $0.id != message.id }
            .filter { $0.run == run && $0.role == .assistant && $0.kind == .message }
            .reduce(0) { $0 + ReplyPart.itemCount(in: $1.text) }
    }

    /// Ticks a thing, or takes the tick off. It shows at once; if the Mac is out of reach it's
    /// kept on this device and sent later.
    public func tick(_ item: Int, run: String, done: Bool, in conv: String) async {
        let conv = resolvedConversationID(conv)
        ticked[conv, default: [:]][run, default: [:]][item] = done
        unsentTicks.keep(Tick(run: run, item: item, done: done), in: conv)
        await sendTicks()
    }

    private func sendTicks() async {
        guard let service, canTick, !sendingTicks else { return }
        sendingTicks = true
        defer { sendingTicks = false }
        let mac = pairing
        while mac == pairing, let (conv, ticks) = unsentTicks.ticks.first, let tick = ticks.first {
            do {
                try await service.tick(tick, in: conv)
            } catch AgentError.server(400 ..< 500, _) {
                // The conversation or its list is gone.
                guard mac == pairing else { return }
                ticked[conv]?[tick.run]?[tick.item] = nil
            } catch {
                return
            }
            guard mac == pairing else { return }
            unsentTicks.sent(tick, in: conv)
        }
    }

    /// The Mac's ticks for a conversation, under those it hasn't heard of yet.
    private func show(_ ticks: [Tick], in conv: String) {
        var shown: [String: [Int: Bool]] = [:]
        for tick in ticks + (unsentTicks.ticks[conv] ?? []) { shown[tick.run, default: [:]][tick.item] = tick.done }
        if ticked[conv] ?? [:] != shown { ticked[conv] = shown }
    }

    private func forgetTicksAndMade() {
        ticked = [:]
        unsentTicks.forgetAll()
        made = []
        madeNext = nil
    }

    // MARK: What Kip made

    public var canListMade: Bool { agent?.capabilities.contains("made") == true }

    /// Reads the newest things again, keeping the older ones already here.
    public func refreshMade() async {
        guard let service, canListMade else { return }
        let mac = pairing
        guard let page = try? await service.made(before: nil), mac == pairing else { return }
        let ids = Set(page.items.map(\.id))
        let oldest = page.items.last?.date ?? .distantPast
        let older = page.next == nil ? [] : made.filter { !ids.contains($0.id) && ($0.date ?? .distantPast) < oldest }
        // With nothing older here, the next page is the one after this.
        if older.isEmpty { madeNext = page.next }
        let now = Self.once(page.items + older)
        if made != now { made = now }
    }

    /// Reads the page after the last thing here, when the list has scrolled to it.
    public func loadMoreMade() async {
        guard let service, let next = madeNext, !loadingMade else { return }
        loadingMade = true
        defer { loadingMade = false }
        let mac = pairing
        guard let page = try? await service.made(before: next), mac == pairing else { return }
        madeNext = page.next
        made = Self.once(made + page.items)
    }

    /// Each thing once, the first time it's there.
    private static func once(_ things: [MadeThing]) -> [MadeThing] {
        var seen = Set<String>()
        return things.filter { seen.insert($0.id).inserted }
    }

    // MARK: When you last looked

    private var keepsLooks: Bool { agent?.capabilities.contains("looked") == true }

    /// When you last looked at Kip on any device, as the Mac has it. nil: it can't say.
    public func lastLookedAnywhere() async -> Date? {
        guard let service, agent == nil || keepsLooks else { return nil }
        return try? await service.lastLooked()
    }

    public func look() async {
        guard let service, keepsLooks else { return }
        try? await service.look()
    }

    // MARK: Notices for closed devices (kip#134)

    /// Hears each event once the store has taken it in, window open or not.
    @ObservationIgnored public var onEvent: (@MainActor (AgentEvent) -> Void)?
    /// The list, and what waits for you, were read again.
    @ObservationIgnored public var onRefreshed: (@MainActor () -> Void)?

    /// Tells your other devices that this one has the conversation on screen.
    public func seen(_ conv: String) async {
        guard let service, agent?.capabilities.contains("seen") == true, !isLocalConversation(conv) else { return }
        try? await service.seen(conv)
    }

    // MARK: Models

    /// Whether this Mac lets Kip pick models: the menu under a conversation's title and Model
    /// in Settings show only then.
    public var canChooseModels: Bool {
        agent?.capabilities.contains("model_choice") == true && !modelList.models.isEmpty
    }

    /// The model a conversation keeps, while your Mac still has it. nil: it follows the default.
    /// With no conversation yet, the model picked for the new message.
    public func ownModel(of conv: String?) -> AgentModel? {
        guard let conv else { return modelList.model(newMessageModel) }
        return modelList.model(conversations.first { $0.id == conv }?.alias)
    }

    /// The model that answers the next message in a conversation (or a new message).
    public func model(for conv: String?) -> AgentModel? {
        ownModel(of: conv) ?? modelList.defaultModel
    }

    public var defaultModel: AgentModel? { modelList.defaultModel }

    /// The model to name at the top of a conversation: only one that differs from the default,
    /// or one that can't be reached.
    public func modelWorthShowing(in conv: String?) -> AgentModel? {
        modelList.modelWorthShowing(own: ownModel(of: conv))
    }

    /// Moves a conversation to another model from its next message on; nil follows the default
    /// again. With no conversation yet, it applies to the new message once it's sent.
    public func setModel(_ alias: String?, for conv: String?) async {
        if let alias, let chosen = modelList.model(alias), !chosen.effectiveAvailable {
            return
        }
        guard let rawConv = conv else {
            newMessageModel = alias
            return
        }
        let conv = resolvedConversationID(rawConv)
        guard let service, let i = conversations.firstIndex(where: { $0.id == conv }) else { return }
        let before = conversations[i].alias
        conversations[i].alias = alias
        modelOffers[conv] = nil
        do {
            try await service.setModel(alias, for: conv)
            reauthNeeded[conv] = nil
        } catch {
            if let j = conversations.firstIndex(where: { $0.id == conv }) { conversations[j].alias = before }
            alert = message(for: error)
        }
    }

    /// The model new conversations start with, on every paired device.
    public func setDefaultModel(_ alias: String) async {
        if let chosen = modelList.model(alias), !chosen.effectiveAvailable {
            return
        }
        guard let service else { return }
        let before = modelList.defaultAlias
        modelList.defaultAlias = alias
        do {
            try await service.setDefaultModel(alias)
        } catch {
            modelList.defaultAlias = before
            alert = message(for: error)
        }
    }

    public func refreshProfile() async {
        guard let service else { return }
        let generation = pairing
        let revision = profileRevision
        do {
            let fresh = try await service.profile()
            guard generation == pairing else { return }
            if revision == profileRevision {
                profile = fresh
            } else if let deviceName = fresh?.deviceName {
                profile?.deviceName = deviceName
            }
        } catch {
            // Keep the last known profile if the Mac is temporarily unreachable.
        }
    }

    public func setDisplayName(_ name: String) async throws {
        guard let service else { throw AgentError.notConnected }
        let generation = pairing
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let updated = try await service.setProfile(displayName: trimmed.isEmpty ? nil : trimmed)
        guard generation == pairing else { return }
        profileRevision += 1
        profile = updated
    }

    // MARK: Daily usage limit

    /// Your Mac keeps a daily limit Kip can show and change.
    /// Asks your Mac again what it can do, for Settings.
    public func refreshHealth() async {
        guard let service, let health = try? await service.health() else { return }
        agent = health
    }

    // MARK: Doctor

    /// Your Mac's agent passes Kip on the Mac's Doctor report to this device.
    public var canDoctor: Bool {
        agent?.capabilities.contains("doctor") == true
    }

    /// Reads the Mac's Doctor report again. Quiet when it can't: the Doctor shows what it last
    /// knew.
    public func refreshDoctor() async {
        guard let service, canDoctor else { return }
        let generation = pairing
        guard let snapshot = try? await service.doctor(), generation == pairing else { return }
        doctorReport = snapshot.report
    }

    /// Asks Kip on the Mac to run one of its Doctor's fixes.
    public func requestDoctorFix(_ fix: DoctorFix) async throws {
        guard let service else { throw AgentError.notConnected }
        try await service.requestDoctorFix(fix.id)
    }

    /// Kip on the Mac hands its report to its own agent, for other devices. Returns the fixes
    /// other devices asked for that the Mac hasn't run yet, or nil when it couldn't.
    @discardableResult
    public func publishDoctor(_ report: DoctorReport, handled: [String] = []) async -> [DoctorSnapshot.Request]? {
        guard let service, canDoctor else { return nil }
        guard let snapshot = try? await service.publishDoctor(report, handled: handled) else { return nil }
        doctorReport = snapshot.report ?? report
        return snapshot.pending
    }

    public var canManageUsage: Bool {
        agent?.capabilities.contains("usage_limit") == true
    }

    /// Reads today's use again. Quiet when it can't: Settings shows what it last knew.
    public func refreshUsage() async {
        guard let service, canManageUsage else { return }
        if let fresh = try? await service.usage() { usage = fresh }
    }

    /// Sets the limit for every day; nil goes back to the standard limit.
    public func setDailyLimit(_ tokens: Int?) async {
        guard let service else { return }
        do {
            usage = try await service.setDailyLimit(tokens)
        } catch {
            alert = message(for: error)
        }
    }

    /// Whether this device can change how much one request may use: the Mac's owner can.
    public var canSetRequestLimit: Bool { isMacOwner && usage?.requestLimit != nil }

    /// How much one request may use before Kip asks, in dollars; nil for no limit.
    public func setRequestLimit(_ usd: Double?) async {
        guard let service else { return }
        do {
            usage = try await service.setRequestLimit(usd)
        } catch {
            alert = message(for: error)
        }
    }

    /// Raise for Today. True when it was raised, so a card can carry on with your request.
    @discardableResult
    public func raiseDailyLimit(by tokens: Int) async -> Bool {
        guard let service else { return false }
        do {
            usage = try await service.raiseDailyLimit(by: tokens)
            return true
        } catch {
            alert = message(for: error)
            return false
        }
    }

    /// Raises today's limit, then sends the request the limit stopped again, in place: the
    /// same bubble moves to the end and goes out once more, the way Try Again on a failed
    /// message does, so it doesn't show twice.
    public func raiseAndContinue(by tokens: Int, run: String?, in conv: String) async {
        guard await raiseDailyLimit(by: tokens) else { return }
        limitHits[conv] = nil
        // It got somewhere before the limit: carry on from its answer instead of starting over.
        if let run, runTimes[run]?.earlyStop != nil, answer(of: run, in: conv) != nil {
            await send(EarlyStopWords.carryOn, in: conv)
            return
        }
        guard let run, let request = request(for: run, in: conv),
              let i = messages[conv]?.firstIndex(where: { $0.id == request.id }) else { return }
        var again = messages[conv]!.remove(at: i)
        again.status = .sending
        again.date = Date()
        again.run = nil
        again.clientMessageID = UUID().uuidString.lowercased()
        again.disposition = nil
        again.steerID = nil
        again.targetRun = nil
        again.steerState = nil
        let busy = activeRuns[conv] != nil || (messages[conv] ?? []).contains { $0.status == .queued }
        again.sentWhileBusy = busy
        messages[conv, default: []].append(again)
        if !busy {
            stopsWanted.remove(conv)
            optimisticWorkingConversations.insert(conv)
        }
        scheduleSlowSending(for: again.id, in: conv)
        runErrors[conv] = nil
        reauthNeeded[conv] = nil
        await deliver(again.id, in: conv, mode: .auto)
    }

    /// You signed in: sends the message that was waiting for it, once, without asking.
    ///
    /// The message may never have reached your Mac (a sync 409, left as failed), or your Mac
    /// may have saved it and then stopped its run at the sign-in. Both go out again under the
    /// same `clientMessageID`, so your Mac shows it as one message. If the blocked message
    /// can't be found, nothing is sent. reauthNeeded[conv] is only cleared once the message is
    /// on its way, or once you have moved on by sending something newer, so the card never
    /// goes away with the message still unsent.
    public func retryAfterReauth(in started: String) async {
        var conv = resolvedConversationID(started)
        guard let req = reauthNeeded[conv] else { return }
        func blocked(in list: [ChatMessage]) -> ChatMessage? {
            if let messageID = req.messageID {
                return list.first { $0.id == messageID && $0.role == .user }
            }
            guard let run = req.run else { return nil }
            return list.first {
                $0.run == run && $0.role == .user && $0.kind == .message
                    && $0.disposition?.startsNothing != true
            }
        }
        let before = messages[conv] ?? []

        await refreshModels()

        // A new conversation can get its real id while the models load.
        conv = resolvedConversationID(conv)
        guard reauthNeeded[conv] == req else { return }
        let list = messages[conv] ?? []
        guard let target = blocked(in: list) else {
            if list.map(\.id) != before.map(\.id) { reauthNeeded[conv] = nil }
            return
        }
        // You sent something newer yourself, so you've moved on: hide the card.
        if let i = list.firstIndex(where: { $0.id == target.id }),
           list[(i + 1)...].contains(where: { $0.role == .user }) {
            reauthNeeded[conv] = nil
            return
        }

        if case .failed = target.status {} else {
            update(target.id, in: conv) {
                $0.status = .failed(String(localized: "Signed in. Tap Try Again to send this again."))
            }
        }
        reauthNeeded[conv] = nil
        runErrors[conv] = nil
        await retry(target, in: conv)
    }

    /// Reloads the models your Mac can answer with.
    public func refreshModels() async {
        await loadModels()
    }

    /// Switch on the agent's card.
    public func accept(_ offer: ModelOffer) async {
        await setModel(offer.alias, for: offer.conv)
    }

    /// Not Now on the agent's card. One Kip suggested goes away on every device, and stays away.
    public func dismiss(_ offer: ModelOffer) {
        modelOffers[offer.conv]?.removeAll { $0.id == offer.id }
        guard offer.suggestion != nil else { return }
        putAwayOffers.insert(offer.id)
        guard let service else { return }
        Task { try? await service.dismissModelOffer(offer.id, in: offer.conv) }
    }

    /// The coding tool offer was answered: it goes from every conversation.
    public func dismissCodingToolOffers() {
        codingToolOffers = []
    }

    public func modelOffers(in conv: String) -> [ModelOffer] {
        modelOffers[conv] ?? []
    }

    // MARK: Settings cards

    public func settingsOffers(in conv: String) -> [SettingsOffer] {
        settingsOffers[conv] ?? []
    }

    /// Change on Kip's settings card: your Mac applies what it offered and says what changed.
    /// The settings themselves update as they do from Settings, on every paired device.
    public func accept(_ offer: SettingsOffer) async {
        guard let service,
              let current = settingsOffers[offer.conv]?.first(where: { $0.id == offer.id }),
              current.state != .changing, !current.isSettled else { return }
        setState(of: offer, to: .changing)
        do {
            let result = try await service.applySettingsOffer(offer.id, in: offer.conv)
            settled(offer.conv, offer.id, result)
        } catch {
            refused(offer, error)
        }
    }

    /// Not Now on Kip's settings card, or Done on one that's finished. Every device puts it away.
    public func dismiss(_ offer: SettingsOffer) async {
        let current = settingsOffers[offer.conv]?.first(where: { $0.id == offer.id }) ?? offer
        settingsOffers[offer.conv]?.removeAll { $0.id == offer.id }
        guard !current.isSettled, let service else { return }
        try? await service.dismissSettingsOffer(offer.id, in: offer.conv)
    }

    /// A card that finished never goes back: a late error or a second answer leaves it be.
    private func setState(of offer: SettingsOffer, to state: SettingsOffer.State) {
        guard let i = settingsOffers[offer.conv]?.firstIndex(where: { $0.id == offer.id }),
              settingsOffers[offer.conv]?[i].isSettled == false else { return }
        settingsOffers[offer.conv]?[i].state = state
    }

    /// What your Mac's refusal means for the card. Another device changed it first: it's
    /// changed. Put away, too old, gone or left part way: it can't be used. Anything else
    /// (a setting that no longer fits, your Mac out of reach) can be tried again.
    private func refused(_ offer: SettingsOffer, _ error: Error) {
        let why = message(for: error)
        guard case AgentError.server(let status, let text) = error else {
            setState(of: offer, to: .failed(why))
            return
        }
        switch status {
        case 409 where text.contains("changed already"):
            setState(of: offer, to: .changed)
        case 409 where text.contains("stopped part way"), 404, 410:
            setState(of: offer, to: .unavailable(why))
        default:
            setState(of: offer, to: .failed(why))
        }
    }

    /// What Change did, from this device's tap or another's.
    private func settled(_ conv: String, _ id: String, _ result: SettingsOfferResult) {
        if result.changes.contains(where: { $0.setting == "default_coding_agent" }) {
            codingAgentsRevision += 1
        }
        guard let i = settingsOffers[conv]?.firstIndex(where: { $0.id == id }) else { return }
        settingsOffers[conv]?[i].landed.formUnion(result.changes.map(\.setting))
        guard settingsOffers[conv]?[i].isSettled == false else { return }
        if result.ok {
            settingsOffers[conv]?[i].state = .changed
        } else {
            // Try Again applies only what hasn't changed yet; the card keeps every setting.
            let why = result.error ?? String(localized: "These settings couldn't be changed.")
            settingsOffers[conv]?[i].state = .failed(why)
        }
    }

    private func loadModels() async {
        guard let service, agent?.capabilities.contains("model_choice") == true else { return }
        async let modelsTask = service.models()
        let freshAgents = try? await service.codingAgents()
        if let freshAgents {
            codingAgentsCache = freshAgents
        }
        if let list = try? await modelsTask {
            modelList = list.reconciling(codingAgents: freshAgents ?? codingAgentsCache)
        } else if let freshAgents {
            modelList = modelList.reconciling(codingAgents: freshAgents)
        }
    }

    // MARK: Reminders and scheduled tasks

    /// Whether your Mac keeps reminders: Settings lists them only then.
    public var canSchedule: Bool {
        agent?.capabilities.contains("schedule") == true
    }

    /// The reminders and tasks still waiting, soonest first.
    public var upcoming: [ScheduledItem] {
        scheduled.filter(\.isActive)
    }

    /// A reminder or task as it is now, by id, while your Mac still lists it.
    public func scheduledItem(_ id: String) -> ScheduledItem? {
        scheduled.first { $0.id == id }
    }

    /// Reads the list again. Quiet when it can't: what was known stays. An answer older than
    /// the latest change here (a schedule event, a cancel) or from a previous pairing is
    /// dropped, and the schedule counts as loaded only once a full list is applied. When your
    /// Mac keeps no reminders, the list is known to be empty.
    public func refreshSchedule() async {
        guard let service, let agent else { return }
        let mac = pairing
        guard agent.capabilities.contains("schedule") else {
            // Connected to a Mac without reminders: nothing of a previous Mac's stays.
            scheduled = []
            scheduleLoaded = true
            return
        }
        // If the first read, before anything was loaded, is dropped because a schedule event
        // or a cancel came in while it was waiting, read again: that event only added its own
        // item, so the list here is partial until a full read is applied.
        for _ in 0..<3 {
            let revision = scheduleRevision
            guard let list = try? await service.schedule(), mac == pairing else { return }
            guard revision == scheduleRevision else {
                if scheduleLoaded { return }
                continue
            }
            scheduled = Self.ordered(list)
            scheduleLoaded = true
            return
        }
    }

    /// Cancel, on a card or in Settings. It shows as cancelled at once, and comes back if your
    /// Mac says no.
    public func cancel(_ item: ScheduledItem) async {
        guard let service else { return }
        let mac = pairing
        let previous = scheduled.first { $0.id == item.id }
        let changes = itemChanges[item.id] ?? 0
        if let i = scheduled.firstIndex(where: { $0.id == item.id }) {
            scheduled[i].state = .cancelled
            scheduled[i].next = nil
            scheduled[i].upcoming = []
            scheduled = Self.ordered(scheduled)
            scheduleRevision += 1
        }
        do {
            try await service.cancelScheduled(item.id)
            // Read it back: an item that had already finished stays as it ended, not Cancelled.
            if mac == pairing { await refreshSchedule() }
        } catch {
            guard mac == pairing else { return }
            alert = message(for: error)
            // Undo only this item, and only if nothing else changed it meanwhile; then read
            // the list again in case your Mac did cancel it after all.
            if (itemChanges[item.id] ?? 0) == changes,
               let previous, let i = scheduled.firstIndex(where: { $0.id == item.id }),
               scheduled[i].state == .cancelled {
                scheduled[i] = previous
                scheduled = Self.ordered(scheduled)
                scheduleRevision += 1
            }
            await refreshSchedule()
        }
    }

    /// Whether this Mac takes Done and In 10 Minutes for a reminder that went off.
    public var canAnswerReminders: Bool {
        agent?.capabilities.contains("schedule_later") == true
    }

    /// Done, for a reminder that went off. False when your Mac couldn't be told.
    @discardableResult
    public func finish(reminder id: String) async -> Bool {
        await answer(reminder: id) { try await $0.finishReminder(id) }
    }

    /// The same reminder again in a while. False when your Mac couldn't be told.
    @discardableResult
    public func remindAgain(_ id: String, in minutes: Int = 10) async -> Bool {
        await answer(reminder: id) { try await $0.moveReminder(id, minutes: minutes) }
    }

    private func answer(reminder id: String, _ tell: (any AgentService) async throws -> Void) async -> Bool {
        guard let service else { return false }
        let mac = pairing
        do {
            try await tell(service)
        } catch AgentError.server(409, _) {
            // Answered on another device first: the list says how.
        } catch AgentError.server(404, _) {
            // Gone since.
        } catch {
            if mac == pairing { alert = message(for: error) }
            return false
        }
        if mac == pairing { await refreshSchedule() }
        return true
    }

    /// Waiting ones first, soonest first; then the rest, as they were.
    static func ordered(_ items: [ScheduledItem]) -> [ScheduledItem] {
        let waiting = items.filter(\.isActive).sorted { ($0.next ?? .distantFuture) < ($1.next ?? .distantFuture) }
        return waiting + items.filter { !$0.isActive }
    }

    private func upsert(_ item: ScheduledItem) {
        scheduleRevision += 1
        itemChanges[item.id, default: 0] += 1
        var list = scheduled
        if let i = list.firstIndex(where: { $0.id == item.id }) {
            list[i] = item
        } else {
            list.append(item)
        }
        scheduled = Self.ordered(list)
    }

    // MARK: Conversations

    public func title(of conv: String) -> String {
        guard let title = conversations.first(where: { $0.id == conv })?.title, !title.isEmpty else {
            return String(localized: "New Conversation")
        }
        return PlainText.title(title)
    }

    /// Loads a conversation's messages the first time you open it.
    public func open(_ conv: String) async {
        let conv = resolvedConversationID(conv)
        guard !isLocalConversation(conv), !opened.contains(conv) else { return }
        opened.insert(conv)
        await load(conv)
    }

    private func load(_ conv: String) async {
        guard let service, !isLocalConversation(conv) else { return }
        do {
            // Queued messages already here before asking: history is the source of truth for these.
            let queuedBefore = Set((messages[conv] ?? []).filter { $0.status == .queued }.map(\.id))
            let history = try await service.history(conv)
            queuedRuns.formUnion(history.queued.compactMap(\.run))
            // Snapshot live messages and steer states after `await` so events arriving while
            // history was loading are preserved.
            let currentMessages = messages[conv] ?? []
            var liveSteerByClientID: [String: SteerState] = [:]
            var liveSteerBySteerID: [String: SteerState] = [:]
            for m in currentMessages {
                if let state = m.steerState {
                    if let cid = m.clientMessageID { liveSteerByClientID[cid] = state }
                    if let sid = m.steerID { liveSteerBySteerID[sid] = state }
                }
            }
            // Keep reminder lines, schedule cards, non-sent messages, and live/rejected steers.
            let local = currentMessages.filter { m in
                if m.status != .sent || m.isReminder || m.isScheduleCard { return true }
                if let state = m.steerState {
                    switch state {
                    case .rejected: return true
                    case .pending, .applied:
                        if let active = history.activeRun, m.run == active { return true }
                    }
                }
                return false
            }
            let saved = history.messages.map { m in
                var m = m
                let live = m.clientMessageID.flatMap { liveSteerByClientID[$0] }
                    ?? m.steerID.flatMap { liveSteerBySteerID[$0] }
                if let sid = m.steerID, let at = appliedSteers[sid] {
                    m.steerState = .applied(at: at)
                } else if let sid = m.steerID, let reason = rejectedSteers[sid] {
                    if m.steerState == nil {
                        m.steerState = .rejected(reason: reason)
                    }
                } else if let live {
                    switch live {
                    case .applied:
                        m.steerState = live
                    case .pending:
                        if let active = history.activeRun, m.run == active {
                            m.steerState = live
                        }
                    case .rejected:
                        if m.steerState == nil {
                            m.steerState = live
                        }
                    }
                }
                if m.disposition == .steered, m.steerState == nil {
                    m.steerState = .applied(at: nil)
                }
                if let active = history.activeRun, m.run == active, ReplyTurn.isWords(m), let said = m.date {
                    m.stepsAfter = history.work.filter { step in
                        step.run == active && step.role != .note && step.role != .thought && step.date.map { $0 >= said } == true
                    }.count
                }
                return m
            }
            let savedUserRuns = Set(saved.filter { $0.role == .user && $0.disposition?.startsNothing != true }.compactMap(\.run))
            let queuedFromHistory = history.queued.filter { q in
                guard let run = q.run else { return true }
                return !savedUserRuns.contains(run)
            }
            let allFromHistory = saved + queuedFromHistory
            // Keep what's still on its way (a reply streaming in, a message being sent or queued).
            // A message of yours that your Mac already saved or queued, while this device was still
            // waiting to hear its run, is the same message: matched by clientMessageID, steerID,
            // or run/words and time, it shows once.
            var remainingLocal = local.filter { m in
                !allFromHistory.contains { s in
                    if m.isReminder || m.isScheduleCard {
                        // A repeating reminder goes off again with the same id: only the same
                        // occurrence, at about the same time, is the same line.
                        guard (s.isReminder || s.isScheduleCard), s.isReminder == m.isReminder, s.about == m.about else { return false }
                        if m.isScheduleCard { return true }
                        guard let saved = s.date, let live = m.date else { return true }
                        return abs(saved.timeIntervalSince(live)) < 120
                    }
                    guard s.role == m.role else { return false }
                    if let mCID = m.clientMessageID, let sCID = s.clientMessageID {
                        return mCID == sCID
                    }
                    if let mSID = m.steerID, let sSID = s.steerID {
                        return mSID == sSID
                    }
                    if let mRun = m.run, let sRun = s.run, mRun == sRun {
                        if m.role == .user && m.kind == .message && s.kind == .message {
                            let mSteerOrStop = m.disposition?.startsNothing == true
                            let sSteerOrStop = s.disposition?.startsNothing == true
                            if mSteerOrStop != sSteerOrStop {
                                return false
                            }
                            if mSteerOrStop && sSteerOrStop {
                                return m.text == s.text
                            }
                            return true
                        }
                        if s.text == m.text { return true }
                    }
                    guard s.text == m.text else { return false }
                    if s.run == m.run { return true }
                    guard m.run == nil, m.role == .user, let sent = s.date, let mine = m.date else { return false }
                    return abs(sent.timeIntervalSince(mine)) < 120
                }
            }
            // A queued message that was already here and that history no longer lists, neither
            // as queued nor as saved, was cancelled elsewhere or lost while this device missed it.
            // One that became queued while history was loading may be missing from it, so it stays.
            remainingLocal.removeAll { m in
                m.status == .queued && m.run != nil && queuedBefore.contains(m.id)
            }
            let remainingLocalIDs = Set(remainingLocal.map(\.id))
            for m in local where !remainingLocalIDs.contains(m.id) {
                clearSlowSending(for: m.id)
            }
            // Keep active streaming replies and live cards ahead of queued/sending follow-up messages.
            // Steered messages stay chronological ahead of trailing queued follow-ups.
            let waiting: (ChatMessage) -> Bool = { $0.status == .queued || ($0.role == .user && $0.status == .sending && $0.sentWhileBusy) }
            let liveNonQueued = remainingLocal.filter { !waiting($0) }
            let liveQueued = remainingLocal.filter(waiting)
            var merged = saved
            var trailingLocal: [ChatMessage] = []
            for item in liveNonQueued {
                if item.steerState != nil || item.disposition == .steered,
                   let run = item.targetRun ?? item.run,
                   let lastForRun = merged.lastIndex(where: { $0.run == run || $0.targetRun == run }) {
                    merged.insert(item, at: lastForRun + 1)
                } else {
                    trailingLocal.append(item)
                }
            }
            messages[conv] = merged + trailingLocal + queuedFromHistory + liveQueued
            if let run = history.activeRun {
                activeRuns[conv] = run
                optimisticWorkingConversations.remove(conv)
                let finishedInterrupts = (messages[conv] ?? []).compactMap { m -> String? in
                    guard m.disposition == .interrupted, m.run != run, m.targetRun != run else { return nil }
                    return m.run
                }
                pendingInterruptRuns.subtract(finishedInterrupts)
            } else {
                if let previousActive = activeRuns.removeValue(forKey: conv) {
                    cancellingRuns.remove(previousActive)
                    serverCancellingRuns.remove(previousActive)
                    pendingInterruptRuns.remove(previousActive)
                }
                let convRuns = Set((messages[conv] ?? []).compactMap(\.run))
                cancellingRuns.subtract(convRuns)
                serverCancellingRuns.subtract(convRuns)
                pendingInterruptRuns.subtract(convRuns)
                clearOptimisticWorkingIfIdle(in: conv)
            }
            if let plan = history.plan { plans[conv] = plan }
            if history.commandsAllowed { commandsAllowed.insert(conv) } else { commandsAllowed.remove(conv) }
            let shown = history.previews
            previews[conv] = shown + (previews[conv] ?? []).filter { p in !shown.contains { $0.id == p.id } }
            let filled = history.carts
            carts[conv] = filled + (carts[conv] ?? []).filter { c in !filled.contains { $0.id == c.id } }
            let done = history.work.filter { !Self.isQuiet($0.tool) }
            if !done.isEmpty || work[conv] == nil {
                // Keep steps of a run that's still going which the history doesn't have yet.
                work[conv] = done + (work[conv] ?? []).filter { step in !done.contains { $0.id == step.id } }
            }
            for time in history.runTimes { runTimes[time.run] = time }
            // The latest request failed while this device wasn't watching: say so, the way the
            // live event would have, rather than show nothing under it (kip#218).
            if history.activeRun == nil, runErrors[conv] == nil, let last = history.runTimes.last,
               last.state == "error", let error = last.error, last.earlyStop == nil, last.limit == nil,
               !history.messages.contains(where: { $0.role == .assistant && $0.run == last.run }) {
                runErrors[conv] = AgentWords.error(error)
            }
            // A suggestion belongs to the last answer: gone once it's put away anywhere.
            modelOffers[conv]?.removeAll { $0.suggestion != nil && $0.id != history.modelOffer?.id }
            if let offer = history.modelOffer { apply(.modelOffer(offer)) }
            for limit in history.planLimits { planLimits[limit.run] = limit }
            show(history.ticks, in: conv)
            historyLoads[conv, default: 0] += 1
        } catch {
            note(error)
        }
    }

    /// Gets the words behind a reply's steps, for when you open them. Quiet when your Mac can't
    /// be reached: the steps still show, and this is asked again once it can.
    public func loadStepTexts(run: String) async {
        guard let service, let texts = try? await service.stepTexts(run: run) else { return }
        stepTexts[run] = texts
    }

    /// Puts your message in the chat straight away, before anything is sent to your Mac, and
    /// returns its local id to pass to send(_:attachments:in:staged:). Returns nil when there's
    /// nothing to send or no Mac is paired.
    public func stage(_ text: String, attachments: [OutgoingAttachment] = [], in conv: String) -> String? {
        let conv = resolvedConversationID(conv)
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty, service != nil else { return nil }
        let title = text.isEmpty ? attachments.first?.name ?? "" : text
        for a in attachments {
            outgoing[a.id] = a
            if let thumbnail = a.thumbnail { thumbnails[a.id] = thumbnail }
        }
        let clientMessageID = UUID().uuidString.lowercased()
        var local = ChatMessage(
            id: "local-\(clientMessageID)",
            role: .user,
            text: text,
            date: Date(),
            status: .sending,
            attachments: attachments.map(\.attachment),
            clientMessageID: clientMessageID
        )
        // Sent while Kip was still working (or another send is already in flight): it waits behind
        // the active run until your Mac says otherwise.
        let busy = activeRuns[conv] != nil || (messages[conv] ?? []).contains { $0.status == .queued || $0.status == .sending }
        local.sentWhileBusy = busy
        messages[conv, default: []].append(local)
        if !busy {
            stopsWanted.remove(conv)
            optimisticWorkingConversations.insert(conv)
        }
        scheduleSlowSending(for: local.id, in: conv)
        runErrors[conv] = nil
        limitHits[conv] = nil
        reauthNeeded[conv] = nil
        timedOut.removeAll { $0.conv == conv }
        bump(conv, title: title)
        return local.id
    }

    /// Synchronously creates a local conversation row and stages its first message so the UI
    /// transitions into the conversation immediately without waiting for network round-trips.
    public func startConversation(_ text: String, attachments: [OutgoingAttachment] = []) -> (convID: String, stagedID: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty, service != nil else { return nil }
        let localConvID = "local-conv-\(UUID().uuidString.lowercased())"
        let pickedAlias = newMessageModel
        newMessageModel = nil
        pendingCreationAliases[localConvID] = pickedAlias
        let title = trimmed.isEmpty ? attachments.first?.name ?? "" : trimmed
        conversations.insert(ConversationSummary(id: localConvID, title: String(title.prefix(60)), updated: Date(), alias: pickedAlias), at: 0)
        opened.insert(localConvID)
        messages[localConvID] = []
        viewIdentities[localConvID] = localConvID
        ComposerDrafts.shared.inheritSendCount(for: localConvID)
        guard let stagedID = stage(trimmed, attachments: attachments, in: localConvID) else {
            forget(localConvID)
            return nil
        }
        return (localConvID, stagedID)
    }

    /// Completes server-side creation and delivery for a conversation started with `startConversation`.
    @discardableResult
    public func finishStartingConversation(_ localConvID: String, stagedMessageID: String) async -> String? {
        guard let service else { return nil }
        if let existing = pendingCreations[localConvID] {
            return await existing.value
        }
        let task = Task<String?, Never> { @MainActor [weak self] in
            guard let self else { return nil }
            defer { self.pendingCreations.removeValue(forKey: localConvID) }
            guard let local = self.messages[localConvID]?.first(where: { $0.id == stagedMessageID }) else { return nil }
            let pickedAlias = self.pendingCreationAliases[localConvID] ?? nil
            do {
                if self.supportsCreateAndSend && local.attachments.isEmpty {
                    let created = try await service.createConversation(
                        title: nil,
                        alias: pickedAlias,
                        message: CreateConversationMessage(
                            content: local.text,
                            clientMessageID: local.clientMessageID,
                            mode: .auto
                        )
                    )
                    if Task.isCancelled { return nil }
                    self.promoteLocalConversation(localConvID, to: created.id, serverAlias: created.alias ?? pickedAlias)
                    if let receipt = created.effectiveReceipt {
                        self.applyReceipt(receipt, to: stagedMessageID, in: created.id, clientMessageID: local.clientMessageID)
                    } else {
                        self.clearSlowSending(for: stagedMessageID)
                        self.update(stagedMessageID, in: created.id) {
                            $0.status = .sent
                            $0.sentWhileBusy = false
                        }
                        self.clearOptimisticWorkingIfIdle(in: created.id)
                    }
                    return created.id
                } else {
                    let realID = try await service.createConversation()
                    if Task.isCancelled { return nil }
                    self.promoteLocalConversation(localConvID, to: realID, serverAlias: pickedAlias)
                    await self.deliver(stagedMessageID, in: realID, mode: .auto, pendingModelAlias: pickedAlias)
                    return realID
                }
            } catch {
                if Task.isCancelled { return nil }
                self.optimisticWorkingConversations.remove(localConvID)
                let errorText = self.message(for: error)
                let isConflict = (error as? AgentError) == .clientMessageIDConflict
                if var list = self.messages[localConvID] {
                    for i in list.indices where list[i].id == stagedMessageID || list[i].status == .sending {
                        self.clearSlowSending(for: list[i].id)
                        if isConflict && list[i].id == stagedMessageID {
                            list[i].clientMessageID = nil
                        }
                        list[i].status = .failed(errorText)
                    }
                    self.messages[localConvID] = list
                }
                return nil
            }
        }
        pendingCreations[localConvID] = task
        return await task.value
    }

    private func promoteLocalConversation(_ localID: String, to realID: String, serverAlias: String?) {
        viewIdentities[realID] = viewIdentities[localID] ?? localID
        promotedConversations[localID] = realID

        let localSummary = conversations.first(where: { $0.id == localID })
        conversations.removeAll { $0.id == localID }
        if let existingIndex = conversations.firstIndex(where: { $0.id == realID }) {
            if conversations[existingIndex].alias == nil {
                conversations[existingIndex].alias = serverAlias ?? localSummary?.alias
            }
            if conversations[existingIndex].title == nil {
                conversations[existingIndex].title = localSummary?.title
            }
        } else if var summary = localSummary {
            summary.id = realID
            summary.alias = serverAlias ?? summary.alias
            conversations.insert(summary, at: 0)
        }

        let localMsgs = messages.removeValue(forKey: localID) ?? []
        var existingReal = messages[realID] ?? []
        var preRunLocal: [ChatMessage] = []
        var busyLocal: [ChatMessage] = []
        var matchedRealIndices: Set<Int> = []
        for m in localMsgs {
            let matchIndex: Int? = {
                if let cid = m.clientMessageID,
                   let idx = existingReal.indices.first(where: { !matchedRealIndices.contains($0) && existingReal[$0].clientMessageID == cid }) {
                    return idx
                }
                if m.role == .user && !m.sentWhileBusy,
                   let idx = existingReal.indices.first(where: {
                       !matchedRealIndices.contains($0) && existingReal[$0].role == .user
                           && existingReal[$0].clientMessageID == nil && existingReal[$0].text == m.text
                   }) {
                    return idx
                }
                return nil
            }()
            if let matchIndex {
                matchedRealIndices.insert(matchIndex)
                clearSlowSending(for: m.id)
                existingReal[matchIndex].id = m.id
                if existingReal[matchIndex].clientMessageID == nil {
                    existingReal[matchIndex].clientMessageID = m.clientMessageID
                }
                if existingReal[matchIndex].attachments.isEmpty && !m.attachments.isEmpty {
                    existingReal[matchIndex].attachments = m.attachments
                }
            } else if m.sentWhileBusy {
                busyLocal.append(m)
            } else {
                preRunLocal.append(m)
            }
        }
        messages[realID] = preRunLocal + existingReal + busyLocal

        if opened.remove(localID) != nil { opened.insert(realID) }
        if let boat = boats.removeValue(forKey: localID) { boats[realID] = boat }
        defer { keepBoats([realID]) }
        if stopsWanted.remove(localID) != nil { stopsWanted.insert(realID) }
        if let run = activeRuns.removeValue(forKey: localID), activeRuns[realID] == nil {
            activeRuns[realID] = run
        }
        if optimisticWorkingConversations.remove(localID) != nil, activeRuns[realID] == nil {
            let hasIdleSending = (messages[realID] ?? []).contains {
                $0.role == .user && $0.status == .sending && !$0.sentWhileBusy
            }
            if hasIdleSending { optimisticWorkingConversations.insert(realID) }
        }
        if let localWork = work.removeValue(forKey: localID) {
            work[realID] = localWork + (work[realID] ?? [])
        }
        if let localPlan = plans.removeValue(forKey: localID), plans[realID] == nil {
            plans[realID] = localPlan
        }
        if let localCarts = carts.removeValue(forKey: localID) {
            let existingIDs = Set((carts[realID] ?? []).map(\.id))
            carts[realID] = localCarts + (carts[realID] ?? []).filter { !existingIDs.contains($0.id) }
        }
        if let localPreviews = previews.removeValue(forKey: localID) {
            let existingIDs = Set((previews[realID] ?? []).map(\.id))
            previews[realID] = localPreviews + (previews[realID] ?? []).filter { !existingIDs.contains($0.id) }
        }
        if let act = activity.removeValue(forKey: localID), activity[realID] == nil { activity[realID] = act }
        if let agentName = activityAgent.removeValue(forKey: localID), activityAgent[realID] == nil { activityAgent[realID] = agentName }
        if let err = runErrors.removeValue(forKey: localID), runErrors[realID] == nil { runErrors[realID] = err }
        if let hit = limitHits.removeValue(forKey: localID), limitHits[realID] == nil { limitHits[realID] = hit }
        ComposerDrafts.shared.migrate(from: localID, to: realID)
        pendingCreationAliases.removeValue(forKey: localID)
    }

    /// Sends a message, with any photos and files, starting a conversation first when conv
    /// is nil. Returns the conversation it went to. Pass staged from stage when the message
    /// is already in the chat, so it isn't added twice.
    @discardableResult
    public func send(_ text: String, attachments: [OutgoingAttachment] = [], in conv: String?, staged: String? = nil) async -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty, service != nil else {
            if let staged, let conv {
                clearSlowSending(for: staged)
                messages[conv]?.removeAll { $0.id == staged }
                clearOptimisticWorkingIfIdle(in: conv)
            }
            return conv
        }
        if let conv, isLocalConversation(conv) {
            let resolvedConv: String?
            if let creation = pendingCreations[conv] {
                resolvedConv = await creation.value
            } else if let promoted = promotedConversations[conv] {
                resolvedConv = promoted
            } else {
                guard let messageID = staged ?? stage(text, attachments: attachments, in: conv) else { return nil }
                return await finishStartingConversation(conv, stagedMessageID: messageID)
            }
            guard let realID = resolvedConv else {
                if let staged,
                   messages[conv]?.first(where: { $0.id == staged })?.status == .sending {
                    clearSlowSending(for: staged)
                    update(staged, in: conv) { $0.status = .failed(String(localized: "Couldn\u{2019}t start conversation.")) }
                    clearOptimisticWorkingIfIdle(in: conv)
                }
                return nil
            }
            if let staged, messages[realID]?.contains(where: { $0.id == staged }) == true {
                await deliver(staged, in: realID, mode: .auto)
                return realID
            }
            guard let id = stage(text, attachments: attachments, in: realID) else { return realID }
            await deliver(id, in: realID, mode: .auto)
            return realID
        }
        if let staged, let conv {
            let resolvedConv = promotedConversations[conv] ?? conv
            if messages[resolvedConv]?.contains(where: { $0.id == staged }) == true {
                await deliver(staged, in: resolvedConv, mode: .auto)
                return resolvedConv
            }
        }
        guard let target = conv else {
            guard let started = startConversation(text, attachments: attachments) else { return nil }
            return await finishStartingConversation(started.convID, stagedMessageID: started.stagedID)
        }
        guard let id = stage(text, attachments: attachments, in: target) else { return target }
        await deliver(id, in: target, mode: .auto)
        return target
    }

    /// Uploads what's still only on this device in parallel, then posts the message. A failure
    /// leaves the message to try again, keeping what already reached your Mac.
    private func deliver(
        _ id: String,
        in conv: String,
        mode: SendMode = .auto,
        pendingModelAlias: String? = nil
    ) async {
        guard let service, let local = messages[conv]?.first(where: { $0.id == id }) else { return }
        do {
            var uploadedIDs: [String?] = local.attachments.map { $0.isLocal ? nil : $0.id }
            var localItems: [(index: Int, localID: String, pending: OutgoingAttachment)] = []
            for (index, attachment) in local.attachments.enumerated() where attachment.isLocal {
                guard let pending = outgoing[attachment.id] else { throw AttachmentProblem.unreadable(attachment.name) }
                localItems.append((index, attachment.id, pending))
            }
            if let pendingModelAlias {
                async let modelSet: Void = { _ = try? await service.setModel(pendingModelAlias, for: conv) }()
                if !localItems.isEmpty {
                    try await uploadAttachments(localItems, for: id, in: conv, into: &uploadedIDs, using: service)
                }
                await modelSet
            } else if !localItems.isEmpty {
                try await uploadAttachments(localItems, for: id, in: conv, into: &uploadedIDs, using: service)
            }
            let ids = uploadedIDs.compactMap { $0 }
            var clientMessageID = local.clientMessageID
            var receipt = try await service.sendMessage(
                local.text,
                attachments: ids,
                clientMessageID: clientMessageID,
                mode: mode,
                to: conv
            )
            if refusedRuns.contains(receipt.run) {
                // Your Mac answered with the run it stopped at the sign-in, so nothing is
                // running and no reply would come. A new id makes it a new message.
                clientMessageID = UUID().uuidString.lowercased()
                update(id, in: conv) { $0.clientMessageID = clientMessageID }
                receipt = try await service.sendMessage(
                    local.text,
                    attachments: ids,
                    clientMessageID: clientMessageID,
                    mode: mode,
                    to: conv
                )
            }
            applyReceipt(receipt, to: id, in: conv, clientMessageID: clientMessageID)
        } catch {
            clearSlowSending(for: id)
            if case AgentError.subscriptionSignInRequired(let agent, let raw) = error {
                reauthNeeded[conv] = SubscriptionSignInRequirement(
                    agent: agent,
                    message: raw,
                    run: nil,
                    messageID: id
                )
            }
            let isConflict = (error as? AgentError) == .clientMessageIDConflict
            update(id, in: conv) {
                // SSE (or a history reload) may already have confirmed this message while the
                // POST was still on its way; a later timeout or dropped connection mustn't
                // turn a delivered message into a failed one.
                guard $0.status == .sending else { return }
                if isConflict { $0.clientMessageID = nil }
                $0.status = .failed(self.message(for: error))
            }
            clearOptimisticWorkingIfIdle(in: conv)
        }
    }

    private func uploadAttachments(
        _ items: [(index: Int, localID: String, pending: OutgoingAttachment)],
        for messageID: String,
        in conv: String,
        into uploadedIDs: inout [String?],
        using service: any AgentService
    ) async throws {
        // Collect every upload's outcome instead of using a throwing group: when one upload
        // fails, a throwing group stops iterating and cancels its siblings, which dropped
        // attachments that had already reached your Mac (or were about to) and made the retry
        // upload them again.
        var firstFailure: (index: Int, error: any Error)?
        await withTaskGroup(of: (Int, String, Result<Attachment, any Error>).self) { group in
            for item in items {
                group.addTask {
                    do {
                        let uploaded = try await service.upload(item.pending, to: conv)
                        return (item.index, item.localID, .success(uploaded))
                    } catch {
                        return (item.index, item.localID, .failure(error))
                    }
                }
            }
            for await (index, localID, result) in group {
                let uploaded: Attachment
                switch result {
                case .success(let attachment):
                    uploaded = attachment
                case .failure(let error):
                    if firstFailure == nil || index < firstFailure!.index { firstFailure = (index, error) }
                    continue
                }
                uploadedIDs[index] = uploaded.id
                if let preview = thumbnails[localID] { thumbnails[uploaded.id] = preview }
                outgoing[localID] = nil
                update(messageID, in: conv) { message in
                    if let i = message.attachments.firstIndex(where: { $0.id == localID }) {
                        message.attachments[i] = uploaded
                    }
                }
            }
        }
        if let firstFailure { throw firstFailure.error }
    }

    private func applyReceipt(_ receipt: SendReceipt, to id: String, in conv: String, clientMessageID: String? = nil) {
        clearSlowSending(for: id)
        let targetID: String = {
            let list = messages[conv] ?? []
            if list.contains(where: { $0.id == id }) { return id }
            if let cid = receipt.clientMessageID ?? clientMessageID,
               let match = list.first(where: { $0.clientMessageID == cid }) {
                return match.id
            }
            if let sid = receipt.steerID,
               let match = list.first(where: { $0.steerID == sid }) {
                return match.id
            }
            return id
        }()
        if targetID != id { clearSlowSending(for: targetID) }
        if let sid = receipt.steerID, let promotedRun = promotedSteers[sid] {
            if var list = messages[conv], let idx = list.firstIndex(where: { $0.id == targetID }) {
                applyPromotedSteer(promotedRun, steerID: sid, to: idx, in: &list, conv: conv)
                messages[conv] = list
            }
            clearOptimisticWorkingIfIdle(in: conv)
            return
        }
        let effective = receipt.effectiveDisposition
        var shouldReposition = false
        update(targetID, in: conv) {
            $0.sentWhileBusy = false
            $0.disposition = effective
            $0.targetRun = receipt.targetRun ?? $0.targetRun
            $0.steerID = receipt.steerID ?? $0.steerID
            switch effective {
            case .started:
                $0.run = receipt.run
                $0.status = .sent
            case .steered:
                $0.run = receipt.run
                $0.status = .sent
                if let sid = receipt.steerID, let at = appliedSteers[sid] {
                    $0.steerState = .applied(at: at)
                } else if let sid = receipt.steerID, let reason = rejectedSteers[sid] {
                    $0.steerState = .rejected(reason: reason)
                } else if $0.steerState == nil {
                    $0.steerState = .pending
                }
                shouldReposition = true
            case .interrupted:
                $0.run = receipt.run
                $0.status = .sent
            case .stopped, .allowed:
                $0.run = receipt.run
                $0.status = .sent
                shouldReposition = true
            case .queued:
                $0.run = receipt.run
                if endedRuns.contains(receipt.run) || startedRuns.contains(receipt.run)
                    || activeRuns[conv] == receipt.run || $0.status == .sent {
                    if $0.status == .sending || $0.status == .queued { $0.status = .sent }
                    if startedRuns.contains(receipt.run) || activeRuns[conv] == receipt.run {
                        $0.disposition = .started
                    }
                } else if $0.status == .sending {
                    $0.status = .queued
                    queuedRuns.insert(receipt.run)
                }
            case .unknown:
                $0.run = receipt.run
                if receipt.queued {
                    if endedRuns.contains(receipt.run) || startedRuns.contains(receipt.run)
                        || activeRuns[conv] == receipt.run || $0.status == .sent {
                        if $0.status == .sending || $0.status == .queued { $0.status = .sent }
                    } else if $0.status == .sending {
                        $0.status = .queued
                        queuedRuns.insert(receipt.run)
                    }
                } else {
                    $0.status = .sent
                }
            }
        }
        switch effective {
        case .started:
            queuedRuns.remove(receipt.run)
            if activeRuns[conv] == nil, !endedRuns.contains(receipt.run) {
                activeRuns[conv] = receipt.run
            }
        case .interrupted:
            queuedRuns.remove(receipt.run)
            if let target = receipt.targetRun, !endedRuns.contains(target) {
                cancellingRuns.insert(target)
            }
            if !endedRuns.contains(receipt.run) {
                pendingInterruptRuns.insert(receipt.run)
            }
            if activeRuns[conv] == nil, !endedRuns.contains(receipt.run) {
                activeRuns[conv] = receipt.run
            }
        case .stopped:
            if !endedRuns.contains(receipt.run) {
                cancellingRuns.insert(receipt.run)
            }
        case .unknown where !receipt.queued:
            if activeRuns[conv] == nil, !endedRuns.contains(receipt.run) {
                activeRuns[conv] = receipt.run
            }
        case .steered, .queued, .allowed, .unknown:
            break
        }
        if shouldReposition {
            repositionInRun(targetID, run: receipt.run, in: conv)
        }
        clearOptimisticWorkingIfIdle(in: conv)
    }

    private func repositionInRun(_ id: String, run: String, in conv: String) {
        guard let list = messages[conv], let idx = list.firstIndex(where: { $0.id == id }) else { return }
        var without = list
        let msg = without.remove(at: idx)
        let target = insertionIndex(for: run, in: without)
        guard target < idx else { return }
        without.insert(msg, at: target)
        messages[conv] = without
    }

    /// The request an error in `conv` is about: your newest message that started something.
    public func lastRequestRun(in conv: String) -> String? {
        guard let message = messages[conv]?.last(where: {
            $0.role == .user && $0.kind == .message && $0.run != nil && $0.status != .queued
                && $0.disposition?.startsNothing != true
        }),
              let run = message.run, request(for: run, in: conv) != nil else { return nil }
        return run
    }

    /// Asks again for what started `run`, as a new message with the same words, for when a
    /// reply missed the mark. Photos and files aren't sent twice.
    public func tryAgain(run: String, in conv: String) async {
        guard let request = request(for: run, in: conv) else { return }
        await send(request.text, in: conv)
    }

    /// The message of yours that started a run, if it had words.
    public func request(for run: String, in conv: String) -> ChatMessage? {
        messages[conv]?.first { $0.run == run && $0.role == .user && $0.kind == .message && $0.disposition?.startsNothing != true && !$0.text.isEmpty }
    }

    /// The conversation's newest request, when it ended before its work was done. Nothing once
    /// you've sent something after it.
    public func earlyStop(in conv: String) -> (run: String, stop: EarlyStop, limit: UsageLimitHit?)? {
        guard activeRuns[conv] == nil, limitHits[conv] == nil,
              let newest = messages[conv]?.last(where: { $0.role == .user && $0.kind == .message }),
              newest.status == .sent, let run = newest.run,
              let time = runTimes[run], let stop = time.earlyStop else { return nil }
        return (run, stop, time.limit)
    }

    /// What Kip answered in a run, if it did.
    public func answer(of run: String, in conv: String) -> String? {
        messages[conv]?.last { $0.run == run && $0.role == .assistant && $0.kind == .message && !$0.isOpening && !$0.text.isEmpty }?.text
    }

    /// Sends a message that failed again, reusing its `clientMessageID` for idempotency.
    public func retry(_ message: ChatMessage, in conv: String) async {
        let conv = resolvedConversationID(conv)
        guard let i = messages[conv]?.firstIndex(where: { $0.id == message.id }) else { return }
        // Only a failed message can be retried: a double tap (or a second Retry racing the
        // first) finds it already sending, sent, or queued and must not deliver it again.
        guard case .failed = messages[conv]![i].status else { return }
        var again = messages[conv]!.remove(at: i)
        if again.clientMessageID == nil {
            again.clientMessageID = UUID().uuidString.lowercased()
        }
        again.status = .sending
        again.date = Date()
        again.run = nil
        again.disposition = nil
        again.steerID = nil
        again.targetRun = nil
        again.steerState = nil
        let busy = activeRuns[conv] != nil || (messages[conv] ?? []).contains { $0.status == .queued || $0.status == .sending }
        again.sentWhileBusy = busy
        messages[conv, default: []].append(again)
        if !busy {
            stopsWanted.remove(conv)
            optimisticWorkingConversations.insert(conv)
        }
        scheduleSlowSending(for: again.id, in: conv)
        runErrors[conv] = nil
        limitHits[conv] = nil
        reauthNeeded[conv] = nil
        if isLocalConversation(conv) {
            if let existing = pendingCreations[conv] {
                if let realID = await existing.value {
                    if messages[realID]?.contains(where: { $0.id == again.id && $0.status == .sending }) == true {
                        await deliver(again.id, in: realID, mode: .auto)
                    }
                } else if messages[conv]?.first(where: { $0.id == again.id })?.status == .sending {
                    clearSlowSending(for: again.id)
                    update(again.id, in: conv) {
                        $0.status = .failed(String(localized: "Couldn\u{2019}t start conversation."))
                    }
                    clearOptimisticWorkingIfIdle(in: conv)
                }
            } else {
                _ = await finishStartingConversation(conv, stagedMessageID: again.id)
            }
        } else {
            await deliver(again.id, in: conv, mode: .auto)
        }
    }

    // MARK: Photos and files

    /// A small preview of a photo, or a video's first frame, fetched from your Mac the first
    /// time. A big video waits until you open it.
    public func loadPreview(of attachment: Attachment, in conv: String) async {
        guard attachment.isImage || attachment.isVideo, thumbnails[attachment.id] == nil, !attachment.isLocal,
              !loadingPreviews.contains(attachment.id), let service else { return }
        loadingPreviews.insert(attachment.id)
        defer { loadingPreviews.remove(attachment.id) }
        if attachment.isVideo {
            guard attachment.size <= AttachmentLimits.videoPreviewBytes else { return }
            await loadPoster(of: attachment, in: conv)
            return
        }
        guard let data = try? await service.attachmentData(attachment.id, in: conv) else { return }
        #if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
        thumbnails[attachment.id] = AttachmentPreparer.thumbnail(of: data) ?? data
        #else
        thumbnails[attachment.id] = data
        #endif
    }

    /// A video's first frame, from a copy on this device. Also called once a big video has
    /// been opened, so its bubble shows a frame from then on.
    public func loadPoster(of attachment: Attachment, in conv: String) async {
        #if canImport(AVFoundation) && canImport(ImageIO) && canImport(UniformTypeIdentifiers)
        guard attachment.isVideo, thumbnails[attachment.id] == nil,
              let url = try? await file(for: attachment, in: conv) else { return }
        if let poster = await VideoPreparer.poster(of: url) { thumbnails[attachment.id] = poster }
        #endif
    }

    /// The raw bytes of a photo or file from a conversation, reusing a local copy when present.
    public func attachmentData(_ id: String, in conv: String) async throws -> Data {
        if let pending = outgoing[id] { return pending.data }
        if let url = files[id], let cached = try? Data(contentsOf: url) { return cached }
        guard let service else { throw AgentError.notConnected }
        return try await service.attachmentData(id, in: conv)
    }

    /// A copy of a photo or file on this device, named as it was sent, for Quick Look and
    /// Share. Throws when your Mac can't be reached.
    public func file(for attachment: Attachment, in conv: String) async throws -> URL {
        if let url = files[attachment.id], FileManager.default.fileExists(atPath: url.path) { return url }
        let data: Data
        if let pending = outgoing[attachment.id] {
            data = pending.data
        } else {
            guard let service else { throw AgentError.notConnected }
            data = try await service.attachmentData(attachment.id, in: conv)
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Attachments", isDirectory: true)
            .appendingPathComponent(attachment.id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(AttachmentNames.clean(attachment.name, fallback: attachment.displayName))
        try data.write(to: url, options: .atomic)
        files[attachment.id] = url
        return url
    }

    /// Asks the agent to stop the run in this conversation.
    public func stopRun(in conv: String) async {
        let conv = resolvedConversationID(conv)
        guard let service else { return }
        guard let run = activeRuns[conv] else {
            // Still on its way to your Mac: it stops once it starts.
            if (messages[conv] ?? []).contains(where: { $0.role == .user && $0.status == .sending }) {
                stopsWanted.insert(conv)
                return
            }
            // This device missed how it began or ended. What your Mac says now takes the old
            // status away, or names what to stop.
            await load(conv)
            guard activeRuns[conv] != nil else {
                optimisticWorkingConversations.remove(conv)
                return
            }
            return await stopRun(in: conv)
        }
        let alreadyCancelling = cancellingRuns.contains(run)
        cancellingRuns.insert(run)
        do {
            try await service.cancel(run: run)
        } catch {
            if !alreadyCancelling && !serverCancellingRuns.contains(run) && !endedRuns.contains(run) {
                cancellingRuns.remove(run)
            }
            if case AgentError.server(let code, _) = error, code == 404 || code == 409 {
                // It had ended already, and this device hadn't heard.
                await load(conv)
                if activeRuns[conv] != run { return }
            }
            alert = message(for: error)
            return
        }
        // Your Mac says when it has stopped. If that got lost on the way, it's asked.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, self.activeRuns[conv] == run else { return }
            await self.load(conv)
        }
    }

    /// Kip came back to the front, where the line to your Mac may have been cut without a word:
    /// asks what is running and what waits for you, and puts an old status right (kip#239).
    public func catchUp() async {
        guard let service, isConnected else { return }
        let before = activeRuns
        async let list = service.conversations()
        async let waiting = service.approvals()
        guard let (convs, pending) = try? await (list, waiting) else { return }
        take(pending: pending)
        for conv in convs where conv.activeRun != before[conv.id] && activeRuns[conv.id] == before[conv.id] {
            if opened.contains(conv.id) {
                await load(conv.id)
            } else if conv.activeRun.map({ !endedRuns.contains($0) }) ?? true {
                activeRuns[conv.id] = conv.activeRun
            }
        }
    }

    /// The cards that are up, as your Mac lists them.
    private func take(pending: [Approval]) {
        // An older agent doesn't say which conversation some are for; keep what the event said.
        let known = Dictionary(approvals.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        approvals = pending.filter(\.isPending).map { a in
            var a = a
            if a.conv == nil { a.conv = known[a.id]?.conv }
            if a.run == nil { a.run = known[a.id]?.run }
            return a
        }.sorted { ($0.created ?? .distantPast) < ($1.created ?? .distantPast) }
    }

    /// Cancels a queued message before it starts running, without disturbing the active run.
    public func cancelQueued(run: String, in conv: String) async {
        let conv = resolvedConversationID(conv)
        guard let service else { return }
        // It may have started since the menu opened; don't stop the run that's now working.
        guard activeRuns[conv] != run,
              !cancellingQueuedRuns.contains(run),
              !promotingQueuedRuns.contains(run),
              messages[conv]?.contains(where: { $0.run == run && $0.role == .user && $0.status == .queued }) == true
        else { return }
        cancellingQueuedRuns.insert(run)
        defer { cancellingQueuedRuns.remove(run) }
        do {
            try await service.cancel(run: run)
            queuedRuns.remove(run)
            if var list = messages[conv] {
                let removedIDs = list.filter { $0.run == run && $0.status == .queued }.map(\.id)
                for id in removedIDs { clearSlowSending(for: id) }
                list.removeAll { $0.run == run && $0.status == .queued }
                if !removedIDs.isEmpty { messages[conv] = list }
            }
        } catch {
            alert = message(for: error)
        }
    }

    /// Cancels a queued message and re-submits it immediately with `mode: .interrupt`,
    /// reusing the same bubble and already-uploaded attachments without duplication.
    public func sendQueuedNow(_ message: ChatMessage, in conv: String) async {
        let conv = resolvedConversationID(conv)
        guard let service, let queuedRun = message.run else { return }
        guard activeRuns[conv] != queuedRun,
              !promotingQueuedRuns.contains(queuedRun),
              !cancellingQueuedRuns.contains(queuedRun)
        else { return }
        guard let idx = messages[conv]?.firstIndex(where: { $0.id == message.id && $0.status == .queued }) else { return }

        promotingQueuedRuns.insert(queuedRun)
        defer { promotingQueuedRuns.remove(queuedRun) }

        let oldRun = queuedRun
        let oldClientMessageID = messages[conv]![idx].clientMessageID
        let oldDisposition = messages[conv]![idx].disposition
        let oldTargetRun = messages[conv]![idx].targetRun

        // Keep old run and clientMessageID while cancel is in flight so an echo or
        // history reload reconciles the existing row instead of duplicating it.
        messages[conv]![idx].status = .sending
        messages[conv]![idx].sentWhileBusy = false

        func findMessageIndex() -> Int? {
            guard let list = messages[conv] else { return nil }
            if let i = list.firstIndex(where: { $0.id == message.id }) { return i }
            if let cid = oldClientMessageID, let i = list.firstIndex(where: { $0.clientMessageID == cid }) { return i }
            return list.firstIndex(where: { $0.run == oldRun && $0.role == .user && $0.kind == .message })
        }

        var cancelReturned404 = false
        do {
            try await service.cancel(run: queuedRun)
        } catch AgentError.server(404, _) {
            cancelReturned404 = true
        } catch {
            let alreadyStarted = activeRuns[conv] == oldRun || startedRuns.contains(oldRun) || endedRuns.contains(oldRun)
            if let currentIdx = findMessageIndex() {
                messages[conv]![currentIdx].run = oldRun
                messages[conv]![currentIdx].clientMessageID = oldClientMessageID
                messages[conv]![currentIdx].disposition = alreadyStarted ? .started : oldDisposition
                messages[conv]![currentIdx].targetRun = oldTargetRun
                messages[conv]![currentIdx].status = alreadyStarted ? .sent : .queued
            }
            if !alreadyStarted {
                queuedRuns.insert(oldRun)
            }
            alert = self.message(for: error)
            return
        }

        guard let currentIdx = findMessageIndex() else { return }
        // The queued run started while the cancel was in flight, whether
        // the cancel returned 404 or 200: it is being answered, so don't send it again.
        if startedRuns.contains(oldRun) || activeRuns[conv] == oldRun {
            if messages[conv]![currentIdx].status == .sending {
                messages[conv]![currentIdx].status = .sent
                messages[conv]![currentIdx].run = oldRun
                messages[conv]![currentIdx].clientMessageID = oldClientMessageID
                messages[conv]![currentIdx].disposition = oldDisposition ?? .started
                messages[conv]![currentIdx].targetRun = oldTargetRun
            }
            clearSlowSending(for: messages[conv]![currentIdx].id)
            queuedRuns.remove(oldRun)
            return
        }
        if cancelReturned404 && messages[conv]![currentIdx].status == .sent {
            return
        }

        let currentID = messages[conv]![currentIdx].id
        let newClientMessageID = UUID().uuidString.lowercased()
        let activeBefore = activeRuns[conv]
        messages[conv]![currentIdx].run = nil
        messages[conv]![currentIdx].clientMessageID = newClientMessageID
        messages[conv]![currentIdx].status = .sending
        messages[conv]![currentIdx].disposition = .interrupted
        messages[conv]![currentIdx].targetRun = activeBefore
        messages[conv]![currentIdx].sentWhileBusy = false
        queuedRuns.remove(queuedRun)

        let active = activeRuns[conv]
        let optimisticallyMarkedCancelling: Bool
        if let active {
            let wasAlreadyCancelling = cancellingRuns.contains(active)
            cancellingRuns.insert(active)
            if !supportsMidRunSteer {
                do {
                    try await service.cancel(run: active)
                    optimisticallyMarkedCancelling = false
                } catch {
                    if !wasAlreadyCancelling && !serverCancellingRuns.contains(active) && !endedRuns.contains(active) {
                        cancellingRuns.remove(active)
                    }
                    optimisticallyMarkedCancelling = false
                }
            } else {
                optimisticallyMarkedCancelling = !wasAlreadyCancelling
            }
        } else {
            optimisticallyMarkedCancelling = false
            optimisticWorkingConversations.insert(conv)
        }
        scheduleSlowSending(for: currentID, in: conv)
        await deliver(currentID, in: conv, mode: .interrupt)
        if optimisticallyMarkedCancelling, let active,
           !serverCancellingRuns.contains(active), !endedRuns.contains(active),
           case .failed = messages[conv]?.first(where: { $0.id == currentID })?.status {
            cancellingRuns.remove(active)
        }
    }

    public func isWorking(in conv: String) -> Bool {
        activeRuns[conv] != nil || optimisticWorkingConversations.contains(conv)
    }

    public func isCancelling(in conv: String) -> Bool {
        activeRuns[conv].map { cancellingRuns.contains($0) } ?? stopsWanted.contains(conv)
    }

    public func isInterruptInProgress(for message: ChatMessage, in conv: String) -> Bool {
        let conv = resolvedConversationID(conv)
        guard message.role == .user, message.status == .sent, message.disposition == .interrupted else {
            return false
        }
        if let target = message.targetRun, cancellingRuns.contains(target) || activeRuns[conv] == target {
            return true
        }
        if let run = message.run {
            if activeRuns[conv] == run || pendingInterruptRuns.contains(run) {
                return true
            }
        }
        return false
    }

    public func isSlowSending(_ messageID: String) -> Bool {
        slowSendingIDs.contains(messageID)
    }

    public func viewIdentity(for conv: String) -> String {
        viewIdentities[conv] ?? conv
    }

    public func isLocalConversation(_ conv: String) -> Bool {
        conv.hasPrefix("local-conv-")
    }

    private func resolvedConversationID(_ conv: String) -> String {
        promotedConversations[conv] ?? conv
    }

    /// The steps to show above a conversation right now, if any: while the agent works on a
    /// request it broke into steps, and afterwards while some are left undone.
    public func visiblePlan(in conv: String) -> AgentPlan? {
        guard let plan = plans[conv], plan.isShown(whileWorking: isWorking(in: conv)) else { return nil }
        return plan
    }

    /// What the line at the end of a conversation says while Kip works or waits for you.
    public func liveLine(in conv: String) -> LiveLine? {
        let run = activeRuns[conv]
        let live = isWorking(in: conv) ? WorkSummary.liveStatus(
            isCancelling: isCancelling(in: conv),
            currentStep: currentStep(in: conv),
            activity: run != nil ? activity[conv] : nil,
            activityAgent: run != nil ? activityAgent[conv] : nil
        ) : nil
        let asks = approvals(in: conv)
        return LiveLine.reading(
            live: live,
            said: isCancelling(in: conv) ? nil : run.flatMap { ReplyTurn.line(messages[conv] ?? [], live: $0) },
            plan: visiblePlan(in: conv),
            steps: run.map { work(in: conv, run: $0) } ?? [],
            asks: asks.isEmpty ? nil : asks.allSatisfy { $0.kind == .question } ? .question : .approval
        )
    }

    /// The boat rocks while Kip works, and not while it waits for your OK or your answer.
    private func keepBoats(_ changed: Set<String>) {
        let now = Date()
        for conv in changed {
            if isWorking(in: conv), approvals(in: conv).isEmpty {
                if boats[conv] == nil { boats[conv] = BoatClock(workingSince: now) } else { boats[conv]?.work(at: now) }
            } else if boats[conv]?.isWorking == true {
                boats[conv]?.pause(at: now)
            }
        }
    }

    /// What the agent did for one reply, oldest first.
    public func work(in conv: String, run: String) -> [WorkStep] {
        (work[conv] ?? []).filter { $0.run == run }
    }

    /// What the agent is doing right now, if it's in the middle of a step.
    public func currentStep(in conv: String) -> WorkStep? {
        guard let run = activeRuns[conv] else { return nil }
        let open = (work[conv] ?? []).filter { $0.run == run && !$0.finished }
        // In a coding job, the stage says it better than each file it touches.
        return open.last { if case .stage = $0.role { return true } else { return false } } ?? open.last
    }

    /// True while the agent is working but hasn't started writing its reply.
    public func isThinking(in conv: String) -> Bool {
        if let run = activeRuns[conv] {
            return !(messages[conv] ?? []).contains { $0.run == run && $0.role == .assistant && $0.status == .streaming }
        }
        return optimisticWorkingConversations.contains(conv)
    }

    // MARK: Renaming, deleting and arranging

    /// Names a conversation on every device. A blank name goes back to the agent's name for it.
    public func rename(_ conv: String, to name: String) async {
        let conv = resolvedConversationID(conv)
        guard let service, let i = conversations.firstIndex(where: { $0.id == conv }) else { return }
        let name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let before = conversations[i]
        let unchanged = name.isEmpty ? !before.renamed : (before.renamed && before.title == name)
        if unchanged { return }
        if !name.isEmpty {
            conversations[i].title = name
            conversations[i].renamed = true
        }
        do {
            let now = try await service.renameConversation(conv, to: name.isEmpty ? nil : name)
            if let j = conversations.firstIndex(where: { $0.id == conv }) {
                conversations[j].title = now.title
                conversations[j].renamed = now.renamed
            }
        } catch {
            if let j = conversations.firstIndex(where: { $0.id == conv }) {
                conversations[j].title = before.title
                conversations[j].renamed = before.renamed
            }
            alert = message(for: error)
        }
    }

    /// Deletes a conversation from your Mac and every device, stopping anything running in it
    /// first. It leaves the list at once and comes back if your Mac says no.
    public func delete(_ conv: String) async {
        let conv = resolvedConversationID(conv)
        if isLocalConversation(conv) {
            pendingCreations.removeValue(forKey: conv)?.cancel()
            forget(conv)
            return
        }
        guard let service, let i = conversations.firstIndex(where: { $0.id == conv }) else { return }
        let row = conversations[i]
        forget(conv)
        do {
            try await service.deleteConversation(conv)
        } catch AgentError.server(404, _) {
            // Already gone: deleted on another device.
        } catch {
            if !conversations.contains(where: { $0.id == conv }) {
                conversations.insert(row, at: min(i, conversations.count))
            }
            alert = message(for: error)
        }
    }

    /// Moves conversations in the list (SwiftUI's `onMove`) and saves the order for every device.
    public func move(fromOffsets source: IndexSet, toOffset destination: Int) async {
        guard let service else { return }
        let before = conversations
        conversations = Self.moving(conversations, fromOffsets: source, toOffset: destination)
        guard conversations.map(\.id) != before.map(\.id) else { return }
        do {
            let saved = try await service.reorderConversations(conversations.map(\.id))
            arrange(saved.map(\.id))
        } catch {
            conversations = before
            alert = message(for: error)
        }
    }

    /// SwiftUI's `move(fromOffsets:toOffset:)`, which KipKit can't import: the rows at `source`
    /// go, in order, before the row that was at `destination` (the end when it's the count).
    static func moving<T>(_ list: [T], fromOffsets source: IndexSet, toOffset destination: Int) -> [T] {
        let moved = source.filter { $0 < list.count }.map { list[$0] }
        var rest: [T] = []
        var insertAt = 0
        for (i, item) in list.enumerated() where !source.contains(i) {
            if i < destination { insertAt += 1 }
            rest.append(item)
        }
        rest.insert(contentsOf: moved, at: min(insertAt, rest.count))
        return rest
    }

    /// Puts the list in this order; conversations it doesn't name stay on top.
    private func arrange(_ order: [String]) {
        let placed = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let unplaced = conversations.filter { placed[$0.id] == nil }
        let ordered = conversations.filter { placed[$0.id] != nil }.sorted { placed[$0.id]! < placed[$1.id]! }
        conversations = unplaced + ordered
    }

    /// Drops everything kept about a conversation that no longer exists.
    private func forget(_ conv: String) {
        conversations.removeAll { $0.id == conv }
        if let ids = messages[conv]?.map(\.id) {
            for id in ids { clearSlowSending(for: id) }
            toolClosedMessages.subtract(ids)
            agentStreamedMessages.subtract(ids)
        }
        if let runs = messages[conv]?.compactMap(\.run) {
            subscriptionAgentRuns.subtract(runs)
            cancellingRuns.subtract(runs)
            serverCancellingRuns.subtract(runs)
            promotingQueuedRuns.subtract(runs)
            cancellingQueuedRuns.subtract(runs)
            pendingInterruptRuns.subtract(runs)
        }
        if let active = activeRuns.removeValue(forKey: conv) {
            cancellingRuns.remove(active)
            serverCancellingRuns.remove(active)
            pendingInterruptRuns.remove(active)
        }
        pendingCreations.removeValue(forKey: conv)?.cancel()
        pendingCreationAliases.removeValue(forKey: conv)
        promotedConversations.removeValue(forKey: conv)
        viewIdentities.removeValue(forKey: conv)
        optimisticWorkingConversations.remove(conv)
        boats[conv] = nil
        messages[conv] = nil
        opened.remove(conv)
        activity[conv] = nil
        runErrors[conv] = nil
        limitHits[conv] = nil
        reauthNeeded[conv] = nil
        approvals.removeAll { $0.conv == conv }
        activityAgent[conv] = nil
        timedOut.removeAll { $0.conv == conv }
        plans[conv] = nil
        previews[conv] = nil
        carts[conv] = nil
        ticked[conv] = nil
        unsentTicks.forget(conv)
        made.removeAll { $0.conv == conv }
        modelOffers[conv] = nil
        codingToolOffers.remove(conv)
        planOffers[conv] = nil
        planSignInsEnded[conv] = nil
        settingsOffers[conv] = nil
        work[conv] = nil
        assets[conv] = nil
        derivedAssets.remove(conv)
        loadingAssets.remove(conv)
        assetsDuringLoad[conv] = nil
    }

    private func resetTransientState() {
        for task in slowSendingTasks.values { task.cancel() }
        slowSendingTasks = [:]
        slowSendingIDs = []
        for task in pendingCreations.values { task.cancel() }
        pendingCreations = [:]
        pendingCreationAliases = [:]
        cancellingRuns = []
        serverCancellingRuns = []
        optimisticWorkingConversations = []
        boats = [:]
        promotedConversations = [:]
        viewIdentities = [:]
        appliedSteers = [:]
        rejectedSteers = [:]
        promotedSteers = [:]
        promotingQueuedRuns = []
        cancellingQueuedRuns = []
        pendingInterruptRuns = []
        doctorReport = nil
    }

    private func scheduleSlowSending(for id: String, in conv: String) {
        clearSlowSending(for: id)
        let threshold = slowSendThreshold
        slowSendingTasks[id] = Task { [weak self] in
            try? await Task.sleep(for: threshold)
            guard !Task.isCancelled, let self else { return }
            self.slowSendingTasks.removeValue(forKey: id)
            let currentConv = self.promotedConversations[conv] ?? conv
            if self.messages[currentConv]?.first(where: { $0.id == id })?.status == .sending {
                self.slowSendingIDs.insert(id)
            }
        }
    }

    private func clearSlowSending(for id: String) {
        slowSendingTasks.removeValue(forKey: id)?.cancel()
        slowSendingIDs.remove(id)
    }

    private func clearOptimisticWorkingIfIdle(in conv: String) {
        let hasIdleSending = (messages[conv] ?? []).contains {
            $0.role == .user && $0.status == .sending && !$0.sentWhileBusy
        }
        if !hasIdleSending {
            optimisticWorkingConversations.remove(conv)
        }
    }

    // MARK: Approvals

    public func approvals(in conv: String) -> [Approval] {
        pendingApprovals.filter { $0.conv == conv }
    }

    /// What ran out of time in a conversation before you answered.
    public func timedOut(in conv: String) -> [Approval] {
        timedOut.filter { $0.conv == conv }
    }

    /// Whether Try Again can go now. The step that timed out may still be finishing in the
    /// same run, and the agent takes no new message until that run ends.
    public func canTryAgain(_ approval: Approval) -> Bool {
        guard let conv = approval.conv else { return false }
        return !isWorking(in: conv)
    }

    /// Asks the agent to try a step that timed out again, which asks for your OK again.
    /// Does nothing while the run is still going; the card stays until it can go.
    public func tryAgain(_ approval: Approval) async {
        guard let conv = approval.conv, canTryAgain(approval) else { return }
        timedOut.removeAll { $0.id == approval.id }
        await send(String(localized: "Try that again."), in: conv)
    }

    /// What you allowed on this device's own screen, by the ask's id, as the card showed it: the
    /// Mac that runs a command checks it against what it's asked to run (kip#226). In memory
    /// only, and taken once.
    @ObservationIgnored private var commandsAllowedHere: [String: CommandAsk] = [:]

    public func takeCommandAllowedHere(_ id: String) -> CommandAsk? {
        commandsAllowedHere.removeValue(forKey: id)
    }

    /// Set by Kip on the Mac: keeps an Allow All in This Chat that was pressed on this Mac's own
    /// screen, where the program that runs commands looks for it (`MacAnswers`).
    @ObservationIgnored public var keepsChatOk: (@MainActor (ChatOk) throws -> Void)?

    /// Allow, on a command for a Mac. `way` is how this device can (`CommandAsk.way`).
    /// `wholeChat`: also every ordinary command in this conversation from now on (kip#238).
    public func allow(_ ask: CommandAsk, of approval: Approval, way: CommandAsk.Way, wholeChat: Bool = false) async {
        let chat = wholeChat && ask.wholeChat ? approval.conv.map { ChatOk(chat: $0, mac: ask.mac.id) } : nil
        switch way {
        case .here:
            // First, because the agent hands the command over as soon as it hears.
            commandsAllowedHere[ask.id] = ask
            if let chat {
                do { try keepsChatOk?(chat) } catch {
                    alert = message(for: error)
                    commandsAllowedHere[ask.id] = nil
                    return
                }
            }
            await approve(approval, proof: nil, chat: chat.map { ChatGrant($0) })
            // It didn't go through, and the card is back.
            if approvals.contains(where: { $0.id == approval.id }) { commandsAllowedHere[ask.id] = nil }
        case .agent:
            await approve(approval, proof: nil, chat: chat.map { ChatGrant($0) })
        case .linked(let key):
            guard let proof = ask.proof(key: key) else { return }
            await approve(approval, proof: proof, chat: chat.map { ChatGrant($0, proof: $0.proof(key: key)) })
        case .notFromHere:
            break
        }
    }

    private func approve(_ approval: Approval, proof: String?, chat: ChatGrant?) async {
        await decide(approval, keeping: .allowed) { service in
            if let chat {
                try await service.approve(approval.id, proof: proof, chat: chat)
            } else if let proof {
                try await service.approve(approval.id, proof: proof)
            } else {
                try await service.approve(approval.id)
            }
        }
    }

    /// Kip asks before each command in this conversation again.
    public func askAboutCommands(in conv: String) async {
        let conv = resolvedConversationID(conv)
        guard let service else { return }
        do {
            try await service.askAboutCommands(in: conv)
            commandsAllowed.remove(conv)
        } catch {
            alert = message(for: error)
        }
    }

    /// Install for Every Chat: this one now, and in every chat's workspace from now on (exeat#85).
    public func installForEveryChat(_ approval: Approval) async {
        await decide(approval, keeping: .allowed) { try await $0.approveForEveryChat(approval.id) }
    }

    /// For Kip on the Mac: the next thing asked of it, and what came of one.
    public func nextMacJob(_ hello: MacHello) async throws -> MacJob? {
        guard let service else { throw AgentError.notConnected }
        return try await service.nextMacJob(hello)
    }

    public func reportMacJob(_ id: String, result: Data) async throws {
        guard let service else { throw AgentError.notConnected }
        try await service.reportMacJob(id, result: result)
    }

    public func approve(_ approval: Approval) async {
        await decide(approval, keeping: .allowed) { try await $0.approve(approval.id) }
    }

    /// "Always Allow" on a website ask: the agent can open that site from now on without
    /// asking, until it's removed in Settings. On an install ask: that kind of software.
    public func alwaysAllow(_ approval: Approval) async {
        await decide(approval, keeping: .allowed) { try await $0.approve(approval.id, always: true) }
    }

    /// Don't Allow, or Decline to Answer for a question.
    public func deny(_ approval: Approval) async {
        let outcome: Record.Outcome = approval.kind == .question ? .declined : .denied
        await decide(approval, keeping: outcome) { try await $0.deny(approval.id) }
    }

    public func answer(_ approval: Approval, with text: String) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        await decide(approval, keeping: nil, answer: text) { try await $0.answer(approval.id, with: text) }
    }

    /// Takes the card down, sends your decision, and keeps it in the conversation right away
    /// (the agent's history has it too, and replaces this copy the next time it loads).
    private func decide(_ approval: Approval, keeping outcome: Record.Outcome?, answer: String? = nil,
                        _ call: (any AgentService) async throws -> Void) async {
        guard let service else { return }
        let before = approvals
        approvals.removeAll { $0.id == approval.id }
        do {
            try await call(service)
            keep(approval, outcome: outcome, answer: answer)
        } catch {
            approvals = before
            alert = message(for: error)
            if case AgentError.server(404, _) = error {
                approvals.removeAll { $0.id == approval.id }
            }
        }
    }

    // MARK: What the agent made

    /// The cards for one run, in the order the agent showed them.
    public func previews(in conv: String, run: String?) -> [AgentPreview] {
        (previews[conv] ?? []).filter { $0.run == run }
    }

    /// Cards whose run has no reply in the conversation (yet), so they still get a place.
    public func previewsWithoutReply(in conv: String) -> [AgentPreview] {
        // What Kip said on the way isn't in the chat, so a card can't stand under it.
        let runs = Set(ReplyTurn.shown(messages[conv] ?? [], live: activeRuns[conv]).filter { $0.role == .assistant }.compactMap(\.run))
        return (previews[conv] ?? []).filter { $0.run == nil || !runs.contains($0.run!) }
    }

    /// The carts for one run, in the order the agent showed them.
    public func carts(in conv: String, run: String?) -> [AgentCart] {
        (carts[conv] ?? []).filter { $0.run == run }
    }

    /// Carts whose run has no reply in the conversation (yet), so they still get a place.
    public func cartsWithoutReply(in conv: String) -> [AgentCart] {
        let runs = Set((messages[conv] ?? []).filter { $0.role == .assistant }.compactMap(\.run))
        return (carts[conv] ?? []).filter { $0.run == nil || !runs.contains($0.run!) }
    }

    /// What Kip needs to open a cart for you: its page and the store's cookies, from your Mac.
    public func cartHandoff(for cart: AgentCart, in conv: String) async throws -> CartHandoff {
        guard let service else { throw AgentError.notConnected }
        return try await service.cartHandoff(cart.id, in: conv)
    }

    /// A file from a conversation's folder, or from the shared one when `conv` is nil.
    public func projectFile(_ path: String, in conv: String?, range: String? = nil) async throws -> ProjectFile {
        guard let service else { throw AgentError.notConnected }
        return try await service.projectFile(path, in: conv, range: range)
    }

    /// The HTML document bytes for sharing or saving a standalone copy.
    public func htmlBytes(for preview: AgentPreview) async throws -> Data {
        switch preview.source {
        case .project:
            let file = try await projectFile(preview.path, in: preview.conv)
            if let problem = file.problem { throw PreviewProblemError(message: problem) }
            return file.data
        case .attachment(let conv, let attID, _, let projectPath):
            if let projectPath,
               let file = try? await projectFile(projectPath, in: conv),
               file.problem == nil {
                return file.data
            }
            return try await attachmentData(attID, in: conv)
        }
    }

    /// Writes a standalone `.html` copy in a temp folder for Share or Save.
    public func localHTMLCopy(for preview: AgentPreview) async throws -> URL {
        let data = try await htmlBytes(for: preview)
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Previews", isDirectory: true)
            .appendingPathComponent(Self.safePreviewID(preview.cacheKey), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(preview.exportFileName, isDirectory: false)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Reads `<title>` from the page's head (first 16 KB for project files), cached by preview.
    public func htmlTitle(for preview: AgentPreview) async -> String? {
        if let cached = htmlTitles[preview.cacheKey] { return cached }
        let data: Data?
        switch preview.source {
        case .project:
            guard let file = try? await projectFile(preview.path, in: preview.conv, range: "bytes=0-16383"),
                  file.problem == nil else { return nil }
            data = file.data
        case .attachment(let conv, let attID, _, let projectPath):
            if let projectPath,
               let file = try? await projectFile(projectPath, in: conv, range: "bytes=0-16383"),
               file.problem == nil {
                data = file.data
            } else {
                data = try? await attachmentData(attID, in: conv)
            }
        }
        guard let data else { return nil }
        let title = HTMLContent.extractTitle(from: data)
        htmlTitles[preview.cacheKey] = .some(title)
        return title
    }

    /// Checks whether a relative HTML path mentioned in a reply in `conv` exists and is HTML,
    /// returning a preview card model on 200/206 HTML responses (cached by conversation and path).
    public func verifyHTMLPath(_ path: String, in conv: String) async -> AgentPreview? {
        let conv = resolvedConversationID(conv)
        let key = "\(conv)/\(path)"
        if let cached = verifiedHTMLPaths[key] { return cached }
        let file: ProjectFile
        do {
            file = try await projectFile(path, in: conv, range: "bytes=0-16383")
        } catch {
            return nil
        }
        guard file.status == 200 || file.status == 206, file.problem == nil else {
            if file.status == 404 || file.status == 403 {
                verifiedHTMLPaths[key] = .some(nil)
            }
            return nil
        }
        let contentType = file.headers.first {
            $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame
        }?.value
        let isHTML: Bool
        if let contentType, !contentType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let mediaType = HTMLContent.mediaType(of: contentType)
            if HTMLContent.isHTMLMIME(mediaType) {
                isHTML = true
            } else if mediaType == "application/octet-stream" || mediaType == "text/plain" {
                isHTML = HTMLContent.looksLikeHTML(file.data)
            } else {
                isHTML = false
            }
        } else {
            isHTML = HTMLContent.looksLikeHTML(file.data)
        }
        guard isHTML else {
            verifiedHTMLPaths[key] = .some(nil)
            return nil
        }
        let fileName = path.split(separator: "/").last.map(String.init) ?? path
        let extracted = HTMLContent.extractTitle(from: file.data)
        let title = extracted ?? fileName
        let id = Self.pathPreviewID(for: path)
        let preview = AgentPreview(id: id, run: nil, path: path, conv: conv, title: title, kind: .page)
        verifiedHTMLPaths[key] = .some(preview)
        htmlTitles[preview.cacheKey] = .some(extracted)
        return preview
    }

    /// A share URL on the paired agent address when the system browser can reach it directly.
    /// Returns nil for attachment-only pages or when iOS reaches the Mac via Kip's private network.
    public func safariShareURL(for preview: AgentPreview) async throws -> URL? {
        let sharePath: String
        let folder: String?
        switch preview.source {
        case .project:
            sharePath = preview.path
            folder = preview.conv
        case .attachment(let conv, _, _, let projectPath):
            guard let projectPath else { return nil }
            sharePath = projectPath
            folder = conv
        }
        guard let service, let base = address?.url else { return nil }
        #if os(iOS)
        if PrivateNetworkAddress.contains(base) || PrivateNetworkAddress.isLoopback(base) {
            return nil
        }
        #endif
        let link = try await service.share(sharePath, in: folder)
        return link.url(on: base)
    }

    private static func safePreviewID(_ id: String) -> String {
        let cleaned = id.map { char -> Character in
            if char == "/" || char == "\\" || char == ":" || char == "\0" { return "-" }
            return char
        }
        let result = String(cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
        return (result.isEmpty || result == "." || result == "..") ? "preview" : result
    }

    private static func pathPreviewID(for path: String) -> String {
        let sanitized = String(path.map { char -> Character in
            let ok = char.isASCII && (char.isLetter || char.isNumber || char == "." || char == "_" || char == "-")
            return ok ? char : "_"
        })
        let base = "path-" + sanitized
        if base.count <= 120 { return base }
        let hash = path.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        return String(base.prefix(100)) + "-\(String(hash, radix: 16))"
    }

    private struct PreviewProblemError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// What a preview card shows, kept once loaded: the picture your Mac took of a page it
    /// checked, or for a picture the agent made, like a page screenshot, the picture itself.
    public func picture(for preview: AgentPreview) async -> Data? {
        guard preview.hasPicture || preview.kind == .image, let service else { return nil }
        if let data = pictures[preview.cacheKey] { return data }
        var found: Data?
        if preview.hasPicture {
            found = try? await service.previewPicture(preview.id)
        }
        if found == nil, preview.kind == .image,
           let file = try? await service.projectFile(preview.path, in: preview.conv, range: nil),
           file.problem == nil, !file.data.isEmpty {
            found = Self.cardPicture(of: file.data)
        }
        guard let data = found else { return nil }
        pictures[preview.cacheKey] = data
        return data
    }

    /// A picture file made small enough for a card: sharp on a 280-point card at 3x without
    /// holding a full-size photo in memory for every card in the conversation.
    static func cardPicture(of data: Data) -> Data {
        #if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
        return AttachmentPreparer.thumbnail(of: data, edge: AttachmentLimits.cardPictureEdge) ?? data
        #else
        return data
        #endif
    }

    /// Whether this device can make share links: the Mac that runs the agent, once it has an
    /// address other devices can reach.
    public var canShareLinks: Bool { shareBase?() != nil }

    /// A 24-hour link to the page's folder for a browser on your other devices.
    public func shareLink(for preview: AgentPreview) async throws -> (link: SharedLink, url: URL) {
        guard let service else { throw AgentError.notConnected }
        guard let base = shareBase?() else { throw AgentError.privateNetworkOff }
        let folder: String?
        if case .attachment(let conv, _, _, _) = preview.source { folder = conv } else { folder = preview.conv }
        let link = try await service.share(preview.path, in: folder)
        guard let url = link.url(on: base) else { throw AgentError.badResponse }
        return (link, url)
    }

    public func stopSharing(_ link: SharedLink) async throws {
        guard let service else { throw AgentError.notConnected }
        try await service.stopSharing(link.id)
    }

    /// For Kip on the Mac's page checker: the next page to open, or nil when none came.
    public func nextPageCheck() async throws -> PageCheckRequest? {
        guard let service else { throw AgentError.notConnected }
        return try await service.nextPageCheck()
    }

    public func reportPageCheck(_ id: String, result: PageCheckResult, picture: Data?) async throws {
        guard let service else { throw AgentError.notConnected }
        try await service.reportPageCheck(id, result: result, picture: picture)
    }

    // MARK: Media, files and links (the inspector)

    /// What the inspector shows for a conversation, newest first: what your Mac listed, or,
    /// from a Mac too old to list them, what's in the conversation on this device, kept up to
    /// date as messages, photos and cards arrive.
    public func assets(in conv: String) -> ConversationAssets {
        let conv = resolvedConversationID(conv)
        if derivedAssets.contains(conv) {
            return AssetExtractor.assets(in: conv, messages: messages[conv] ?? [], previews: previews[conv] ?? [])
        }
        return assets[conv] ?? ConversationAssets(conversationID: conv)
    }

    /// Whether the inspector knows what's in a conversation yet.
    public func hasLoadedAssets(_ conv: String) -> Bool {
        let conv = resolvedConversationID(conv)
        return assets[conv] != nil || derivedAssets.contains(conv)
    }

    /// Reads a conversation's media, files and links from your Mac, for the inspector. A Mac
    /// too old to list them (404 or 405) has Kip find them in the conversation instead; so does
    /// one that can't be reached, while nothing better is known.
    public func loadAssets(_ conv: String) async {
        let conv = resolvedConversationID(conv)
        guard !isLocalConversation(conv), !loadingAssets.contains(conv) else { return }
        guard let service else {
            derivedAssets.insert(conv)
            return
        }
        let mac = pairing
        loadingAssets.insert(conv)
        assetsDuringLoad[conv] = ConversationAssets(conversationID: conv)
        let result: Result<ConversationAssets, Error>
        do {
            result = .success(try await service.assets(conv))
        } catch {
            result = .failure(error)
        }
        // Another Mac since, or the conversation was deleted while this was on its way.
        guard mac == pairing, let live = assetsDuringLoad.removeValue(forKey: conv) else { return }
        loadingAssets.remove(conv)
        switch result {
        case .success(var fresh):
            fresh.conversationID = conv
            fresh.merge(live)
            assets[conv] = fresh
            derivedAssets.remove(conv)
        case .failure(let error):
            if Self.cannotListAssets(error) || assets[conv] == nil {
                assets[conv] = nil
                derivedAssets.insert(conv)
            }
        }
    }

    /// A Mac whose agent doesn't have `GET /v1/conversations/{id}/assets`.
    nonisolated static func cannotListAssets(_ error: Error) -> Bool {
        switch error as? AgentError {
        case .server(404, _)?, .server(405, _)?, .needsUpdate?: return true
        default: return false
        }
    }

    private func clearAssets() {
        assets = [:]
        derivedAssets = []
        loadingAssets = []
        assetsDuringLoad = [:]
    }

    /// A copy on this device of a file from the inspector, named as it was shared, for Quick
    /// Look and Share: a photo or file sent in the conversation, or one in the project folder.
    public func file(for asset: ConversationAsset, in conv: String) async throws -> URL {
        if let attachment = asset.attachment { return try await file(for: attachment, in: conv) }
        guard let path = asset.projectPath else {
            throw PreviewProblemError(message: String(localized: "Kip can't open this file from here."))
        }
        let owner = asset.folder(in: resolvedConversationID(conv))
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Assets", isDirectory: true)
            .appendingPathComponent(Self.safePreviewID("\(owner ?? "shared")-\(asset.id)"), isDirectory: true)
        let url = folder.appendingPathComponent(AttachmentNames.clean(asset.name, fallback: asset.displayName))
        // Read every time: the agent may have changed it since, and it keeps its id when it does.
        // The copy from last time only stands in while the Mac can't be reached.
        let file: ProjectFile
        do {
            file = try await projectFile(path, in: owner)
        } catch {
            if FileManager.default.fileExists(atPath: url.path) { return url }
            throw error
        }
        if let problem = file.problem { throw PreviewProblemError(message: problem) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try file.data.write(to: url, options: .atomic)
        return url
    }

    /// A file's small picture in the inspector, once loaded.
    public func thumbnail(for asset: ConversationAsset, in conv: String) -> Data? {
        thumbnails[asset.thumbnailKey(in: resolvedConversationID(conv))]
    }

    /// Fetches a small picture for a photo, a video's first frame, or a card's picture, the
    /// first time. A big video waits until you open it, as in the conversation.
    public func loadThumbnail(of asset: ConversationAsset, in conv: String) async {
        let conv = resolvedConversationID(conv)
        let key = asset.thumbnailKey(in: conv)
        guard thumbnails[key] == nil else { return }
        if let attachment = asset.attachment {
            await loadPreview(of: attachment, in: conv)
            return
        }
        if let preview = asset.preview {
            if let data = await picture(for: preview) { thumbnails[key] = data }
            return
        }
        guard asset.isImage, let path = asset.projectPath, let service, !loadingPreviews.contains(key) else { return }
        loadingPreviews.insert(key)
        defer { loadingPreviews.remove(key) }
        guard let file = try? await service.projectFile(path, in: asset.folder(in: conv), range: nil), file.problem == nil, !file.data.isEmpty else { return }
        #if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
        thumbnails[key] = AttachmentPreparer.thumbnail(of: file.data) ?? file.data
        #else
        thumbnails[key] = file.data
        #endif
    }

    // MARK: Events

    func handle(_ update: AgentStreamUpdate) {
        switch update {
        case .connected:
            let wasOffline = connection != .connected
            connection = .connected
            if wasOffline {
                clearNegativeVerifiedHTMLPaths()
                Task { await refresh() }
            }
        case .disconnected(let why):
            connection = .offline(why)
        case .event(let event):
            apply(event)
            onEvent?(event)
        }
    }

    /// Applies one event from planloopd. Internal so tests can drive it.
    func apply(_ event: AgentEvent) {
        switch event {
        case .run(let run):
            if run.isQueued {
                // A queued event after the run started or ended is stale.
                guard !startedRuns.contains(run.id), !endedRuns.contains(run.id),
                      !promotingQueuedRuns.contains(run.id) else { return }
                // Do not overwrite activeRuns[run.conv]: keep the currently running run active.
                var hasNonQueuedDisposition = false
                if activeRuns[run.conv] != run.id, var list = messages[run.conv] {
                    var changed = false
                    for i in list.indices where list[i].run == run.id && list[i].role == .user && list[i].kind == .message {
                        if list[i].disposition == .interrupted
                            || list[i].disposition == .steered
                            || list[i].disposition == .stopped
                            || list[i].disposition == .allowed
                            || list[i].disposition == .started {
                            hasNonQueuedDisposition = true
                            continue
                        }
                        if list[i].status != .queued {
                            list[i].status = .queued
                            changed = true
                        }
                    }
                    if changed { messages[run.conv] = list }
                }
                if !hasNonQueuedDisposition {
                    queuedRuns.insert(run.id)
                }
                bump(run.conv, title: nil)
            } else if run.isCancelling {
                guard !endedRuns.contains(run.id) else { return }
                startedRuns.insert(run.id)
                cancellingRuns.insert(run.id)
                serverCancellingRuns.insert(run.id)
                optimisticWorkingConversations.remove(run.conv)
                if activeRuns[run.conv] == nil || activeRuns[run.conv] == run.id {
                    activeRuns[run.conv] = run.id
                }
                bump(run.conv, title: nil)
            } else if run.isRunning {
                startedRuns.insert(run.id)
                activeRuns[run.conv] = run.id
                optimisticWorkingConversations.remove(run.conv)
                // You wrote on without switching: the suggestion was about the answer before.
                modelOffers[run.conv]?.removeAll { $0.suggestion != nil && $0.run != run.id }
                // A queued follow-up that your Mac starts right after the previous run ended
                // shouldn't hide that run's error or usage-limit card. A new send clears them itself.
                let promoted = queuedRuns.contains(run.id)
                    || (messages[run.conv] ?? []).contains { $0.run == run.id && $0.role == .user && $0.status == .queued }
                    || ((messages[run.conv] ?? []).contains { $0.role == .user && $0.status == .sending && $0.sentWhileBusy && $0.run == nil }
                        && !(messages[run.conv] ?? []).contains { $0.role == .user && $0.kind == .message && $0.run == run.id })
                if !promoted {
                    runErrors[run.conv] = nil
                    limitHits[run.conv] = nil
                    reauthNeeded[run.conv] = nil
                }
                queuedRuns.remove(run.id)
                if var list = messages[run.conv] {
                    var changed = false
                    for i in list.indices where list[i].run == run.id && list[i].status == .queued {
                        list[i].status = .sent
                        if list[i].disposition == .queued { list[i].disposition = .started }
                        changed = true
                    }
                    if changed { messages[run.conv] = list }
                }
                bump(run.conv, title: nil)
            } else {
                endedRuns.insert(run.id)
                cancellingRuns.remove(run.id)
                serverCancellingRuns.remove(run.id)
                pendingInterruptRuns.remove(run.id)
                let wasActive = activeRuns[run.conv] == run.id
                if wasActive {
                    boats[run.conv]?.finish(well: run.endedWell, at: Date())
                    activeRuns[run.conv] = nil
                }
                // A message of yours still shown as waiting for this run isn't waiting any more.
                if var list = messages[run.conv] {
                    var changed = false
                    for i in list.indices where list[i].run == run.id && list[i].role == .user
                        && (list[i].status == .queued || list[i].status == .sending) {
                        if run.state == "cancelled", (list[i].status == .queued || promotingQueuedRuns.contains(run.id)) { continue }
                        clearSlowSending(for: list[i].id)
                        list[i].status = .sent
                        changed = true
                    }
                    if changed { messages[run.conv] = list }
                }
                clearOptimisticWorkingIfIdle(in: run.conv)
                if wasActive || activeRuns[run.conv] == nil {
                    activity[run.conv] = nil
                    activityAgent[run.conv] = nil
                }
                if var steps = work[run.conv] {
                    for i in steps.indices where steps[i].run == run.id { steps[i].finished = true }
                    work[run.conv] = steps
                }
                finish(run: run.id, in: run.conv)
                if run.state == "cancelled", !promotingQueuedRuns.contains(run.id), var list = messages[run.conv] {
                    let removedIDs = list.filter { $0.run == run.id && $0.status == .queued }.map(\.id)
                    for id in removedIDs { clearSlowSending(for: id) }
                    list.removeAll { $0.run == run.id && $0.status == .queued }
                    if !removedIDs.isEmpty { messages[run.conv] = list }
                    markStopped(run: run.id, in: run.conv)
                }
                if run.state == "error" || run.state == "limit" {
                    if let stop = run.earlyStop {
                        // Its card comes from `runTimes`, as it does when the chat is opened
                        // later. This event can come first.
                        var time = runTimes[run.id] ?? RunTime(run: run.id, state: run.state)
                        time.earlyStop = stop
                        time.limit = run.limit
                        runTimes[run.id] = time
                        if run.limit != nil { Task { await refreshUsage() } }
                    } else if let hit = run.limit {
                        limitHits[run.conv] = hit
                        Task { await refreshUsage() }
                    } else if let req = run.subscriptionSignInRequirement {
                        refusedRuns.insert(run.id)
                        reauthNeeded[run.conv] = req
                    } else if run.state == "error" {
                        runErrors[run.conv] = AgentWords.error(run.error ?? "")
                    }
                }
                bump(run.conv, title: nil)
            }
        case .message(let conv, let run, let delta, let content, let segment, let opening):
            receive(conv: conv, run: run, delta: delta, content: content, segment: segment)
            if opening, let content,
               let i = messages[conv]?.lastIndex(where: {
                   $0.run == run && ReplySegments.isReplyText($0) && Self.matchesNormalizedReply($0.text, content)
               }) {
                messages[conv]?[i].isOpening = true
            }
        case .userMessage(let conv, let run, let content, let attachments, let scheduled, let clientMessageID, let disposition, let steered, let steerID, let targetRun):
            receiveUserMessage(
                conv: conv,
                run: run,
                content: content,
                attachments: attachments,
                scheduled: scheduled,
                clientMessageID: clientMessageID,
                disposition: disposition,
                steered: steered,
                steerID: steerID,
                targetRun: targetRun
            )
        case .steerAccepted(let conv, let run, let targetRun, let steerID, let clientMessageID, let content):
            applySteerAccepted(
                conv: conv,
                run: run,
                targetRun: targetRun,
                steerID: steerID,
                clientMessageID: clientMessageID,
                content: content
            )
        case .steerApplied(let conv, let run, let targetRun, let steerID, let clientMessageID, let at, _):
            applySteerApplied(
                conv: conv,
                run: run,
                targetRun: targetRun,
                steerID: steerID,
                clientMessageID: clientMessageID,
                at: at
            )
        case .steerRejected(let conv, let run, let targetRun, let steerID, let clientMessageID, let reason, let promotedRun):
            applySteerRejected(
                conv: conv,
                run: run,
                targetRun: targetRun,
                steerID: steerID,
                clientMessageID: clientMessageID,
                reason: reason,
                promotedRun: promotedRun
            )
        case .tool(let conv, let run, let tc, let tool, let target, let state, let ok, _, let agent):
            guard let conv else { return }
            let isTerminal = state == "finished" || state == "done"
            if isTerminal {
                activity[conv] = nil
                activityAgent[conv] = nil
            } else {
                if activity[conv] != tool { activityAgent[conv] = nil }
                activity[conv] = tool
                if let agent { activityAgent[conv] = agent }
            }
            // Text closed by this event streamed before this tool, so it belongs to the agent
            // only if an `agent.*` tool was already running for the run.
            let agentWasRunning = run.map { subscriptionAgentRuns.contains($0) } ?? false
            if let run, tool.hasPrefix("agent.") {
                subscriptionAgentRuns.insert(run)
            }
            // Close any streaming segment before noting a tool event, which is the fallback
            // for planloop versions that don't send segment or intermediate content.
            if let run {
                closeSegment(run: run, in: conv, byTool: true, duringAgent: agentWasRunning)
            }
            note(step: tool, tc: tc, run: run, target: target, finished: isTerminal, ok: ok, agent: agent, in: conv)
        case .step(let conv, let step):
            receive(step, in: conv)
        case .runTime(_, let time):
            runTimes[time.run] = time
        case .tick(let conv, let tick):
            // One of yours that's still on its way is newer.
            let waits = unsentTicks.ticks[conv]?.contains { $0.run == tick.run && $0.item == tick.item } == true
            if !waits { ticked[conv, default: [:]][tick.run, default: [:]][tick.item] = tick.done }
        case .approval(let approval):
            let known = approvals.first { $0.id == approval.id }
            approvals.removeAll { $0.id == approval.id }
            if approval.isPending {
                approvals.append(approval)
            } else {
                // A held request nobody answered has its own card, under its answer.
                // One that went away with its step was never yours to answer, so it just goes
                // (kip#233).
                if approval.isExpired, !approval.ended, var ended = known, ended.spend == nil,
                   !timedOut.contains(where: { $0.id == approval.id }) {
                    // The end event may carry only the id and state; keep what the card said.
                    ended.state = approval.state
                    if ended.conv == nil { ended.conv = approval.conv }
                    if ended.conv != nil { timedOut.append(ended) }
                }
                if let conv = approval.conv ?? known?.conv, opened.contains(conv) {
                    // Answered here or on another device, or ran out of time: the agent's history
                    // now says so, and the conversation shows it where the card was.
                    Task { await load(conv) }
                }
            }
        case .file(let conv, let run, let tc, let text, let attachments):
            receiveFile(conv: conv, run: run, tc: tc, text: text, attachments: attachments)
            Task { await refreshMade() }
        case .notify(let conv, let run, let text, let opening):
            guard let conv else { return }
            var list = messages[conv] ?? []
            var note = ChatMessage(id: "note-\(UUID().uuidString)", role: .assistant, text: text, run: run, date: Date(), kind: .note)
            note.isOpening = opening
            list.insert(note, at: insertionIndex(for: run, in: list))
            messages[conv] = list
        case .preview(let conv, let preview):
            var list = previews[conv] ?? []
            if let i = list.firstIndex(where: { $0.id == preview.id }) {
                list[i] = preview
            } else {
                list.append(preview)
            }
            previews[conv] = list
            Task { await refreshMade() }
        case .cart(let conv, let cart):
            var list = carts[conv] ?? []
            if let i = list.firstIndex(where: { $0.id == cart.id }) {
                list[i] = cart
            } else {
                list.append(cart)
            }
            carts[conv] = list
        case .lagged:
            Task { await refresh() }
        case .plan(let conv, _, let plan):
            plans[conv] = plan
        case .conversationRenamed(let conv, let title, let renamed):
            if let i = conversations.firstIndex(where: { $0.id == conv }) {
                conversations[i].title = title
                conversations[i].renamed = renamed
            }
        case .conversationSymbol(let conv, let symbol):
            if let i = conversations.firstIndex(where: { $0.id == conv }) {
                conversations[i].symbol = symbol
            }
        case .conversationDeleted(let conv):
            forget(conv)
        case .conversationsReordered(let order):
            arrange(order)
        case .modelDismissed(let conv, let id):
            putAwayOffers.insert(id)
            modelOffers[conv]?.removeAll { $0.id == id }
        case .modelOffer(let offer):
            guard modelList.model(offer.alias) != nil || modelList.models.isEmpty,
                  !putAwayOffers.contains(offer.id) else { return }
            var list = modelOffers[offer.conv] ?? []
            list.removeAll { $0.id == offer.id || $0.alias == offer.alias }
            list.append(offer)
            modelOffers[offer.conv] = list
        case .codingToolOffer(let conv):
            codingToolOffers.insert(conv)
        case .planOffer(let conv, let run):
            // Once: a second job doesn't add a second card.
            if planOffers.isEmpty { planOffers[conv] = run }
        case .planOfferAnswered:
            planOffers = [:]
        case .planSignInEnded(let conv, let run, let plan):
            planSignInsEnded[conv] = (run, plan)
            Task { await loadOwnPlans() }
        case .planLimit(_, let limit):
            planLimits[limit.run] = limit
        case .settingsOffer(let offer):
            var list = settingsOffers[offer.conv] ?? []
            guard !list.contains(where: { $0.id == offer.id }) else { return }
            list.append(offer)
            settingsOffers[offer.conv] = list
        case .settingsApplied(let conv, let id, let result):
            settled(conv, id, result)
        case .settingsDismissed(let conv, let id):
            // A card that finished, or is being changed here, stays to show how it ended.
            settingsOffers[conv]?.removeAll { $0.id == id && !$0.isSettled && $0.state != .changing }
        case .conversationModel(let conv, let alias):
            if let i = conversations.firstIndex(where: { $0.id == conv }) { conversations[i].alias = alias }
            modelOffers[conv]?.removeAll { $0.alias == alias }
        case .conversationCommands(let conv, let allowed):
            if allowed { commandsAllowed.insert(conv) } else { commandsAllowed.remove(conv) }
        case .defaultModel(let alias):
            modelList.defaultAlias = alias
        case .profile(var updated):
            updated.deviceName = profile?.deviceName
            profileRevision += 1
            profile = updated
        case .usage(let summary):
            usage = summary
        case .schedule(let change, let item, let run):
            upsert(item)
            if change == "added", opened.contains(item.conv),
               !(messages[item.conv] ?? []).contains(where: { $0.about == item.id && $0.isScheduleCard }) {
                // The card goes where the agent set it; your Mac's history has it there too.
                var list = messages[item.conv] ?? []
                let card = ChatMessage(id: "schedule-\(item.id)", role: .assistant, text: item.text, run: run, date: Date(),
                                       kind: .schedule(item), about: item.id)
                list.insert(card, at: insertionIndex(for: run, in: list))
                messages[item.conv] = list
            }
            if item.kind == .task, change == "fired" || change == "done", opened.contains(item.conv) {
                // The request it posted, and its reply as it comes.
                Task { await load(item.conv) }
            }
        case .assetsUpdated(let conv, let files, let links):
            if loadingAssets.contains(conv) {
                assetsDuringLoad[conv]?.merge(files: files, links: links)
            }
            // Only onto a list already read: one never read is read whole when it's shown.
            if var known = assets[conv] {
                known.merge(files: files, links: links)
                assets[conv] = known
            }
        case .doctor(let report):
            doctorReport = report
        case .doctorFix(let id, let fix):
            onDoctorFixRequested?(id, fix)
        case .seen:
            // For the notices that go to closed devices (`onEvent`).
            break
        case .reminder(let conv, let run, let id, let text, let late):
            guard opened.contains(conv) else { return }
            messages[conv, default: []].append(
                ChatMessage(id: "reminder-\(id)-\(UUID().uuidString)", role: .assistant, text: text, run: run,
                            date: Date(), kind: .reminder(late: late), about: id)
            )
            bump(conv, title: nil)
        }
    }

    private func messageID(run: String, segment: Int?, in list: [ChatMessage]) -> String {
        if let segment {
            let candidate = "\(run)-s\(segment)"
            if !list.contains(where: { $0.id == candidate }) { return candidate }
        }
        return "\(run)-\(UUID().uuidString)"
    }

    /// Where a new message for `run` belongs: at the end of `list`, or just before any trailing
    /// queued (or in-flight) user messages waiting behind `run`.
    private func insertionIndex(for run: String?, in list: [ChatMessage]) -> Int {
        guard let run else { return list.endIndex }
        var idx = list.endIndex
        while idx > list.startIndex, isWaitingFollowUp(list[idx - 1], behind: run, in: list) {
            idx -= 1
        }
        return idx
    }

    /// True when `m`, at the end of `list`, is a follow-up of yours waiting behind `run`.
    /// A message still being sent counts only if it was sent while Kip was busy: on a normal
    /// send, your Mac can start the run and stream its reply before the send response returns,
    /// and that reply belongs below your message, not above it.
    public func isWaitingFollowUp(_ m: ChatMessage, behind run: String, in list: [ChatMessage]) -> Bool {
        guard m.role == .user, m.kind == .message, m.run != run else { return false }
        if m.disposition?.startsNothing == true { return false }
        if m.status == .queued { return true }
        guard m.status == .sending, m.run == nil, m.sentWhileBusy else { return false }
        // If this follow-up's own run already started, its message of yours carries that run
        // once your Mac confirms it. Until then, a run that none of your messages started yet
        // may be this one's, so don't put its reply above it.
        return list.contains { $0.role == .user && $0.kind == .message && $0.run == run }
    }

    private func receiveUserMessage(
        conv: String,
        run: String,
        content: String,
        attachments: [Attachment],
        scheduled: String?,
        clientMessageID: String?,
        disposition: SendDisposition?,
        steered: Bool,
        steerID: String?,
        targetRun: String?
    ) {
        var list = messages[conv] ?? []
        let resolvedDisposition = disposition ?? (steered ? .steered : nil)
        let isSteerOrStop = steered || resolvedDisposition?.startsNothing == true

        let matchedIndex: Int? = {
            if let cid = clientMessageID,
               let i = list.firstIndex(where: { $0.clientMessageID == cid }) {
                return i
            }
            if let sid = steerID,
               let i = list.firstIndex(where: { $0.steerID == sid }) {
                return i
            }
            if !isSteerOrStop,
               let i = list.firstIndex(where: {
                   $0.run == run && $0.role == .user && $0.kind == .message
                       && $0.disposition?.startsNothing != true
               }) {
                return i
            }
            return list.firstIndex {
                $0.run == nil && $0.role == .user && $0.kind == .message && $0.status == .sending
                    && $0.text == content
                    && (clientMessageID == nil || $0.clientMessageID == nil || $0.clientMessageID == clientMessageID)
            }
        }()

        if let i = matchedIndex {
            clearSlowSending(for: list[i].id)
            if let sid = steerID ?? list[i].steerID, let promotedRun = promotedSteers[sid], run != promotedRun {
                if list[i].steerID == nil { list[i].steerID = sid }
                applyPromotedSteer(promotedRun, steerID: sid, to: i, in: &list, conv: conv)
                messages[conv] = list
                clearOptimisticWorkingIfIdle(in: conv)
                return
            }
            let wasSentWhileBusy = list[i].sentWhileBusy
            let alreadyQueued = list[i].status == .queued
            list[i].run = run
            list[i].sentWhileBusy = false
            if list[i].text.isEmpty && !content.isEmpty {
                list[i].text = content
            }
            if list[i].attachments.isEmpty && !attachments.isEmpty {
                list[i].attachments = attachments
            }
            if list[i].scheduled == nil {
                list[i].scheduled = scheduled
            }
            if list[i].clientMessageID == nil {
                list[i].clientMessageID = clientMessageID
            }
            if let resolvedDisposition {
                list[i].disposition = resolvedDisposition
            }
            if let steerID {
                list[i].steerID = steerID
            }
            if let targetRun {
                list[i].targetRun = targetRun
            }
            if list[i].disposition == .queued && !startedRuns.contains(run) && !endedRuns.contains(run) && activeRuns[conv] != run {
                list[i].status = .queued
                queuedRuns.insert(run)
            } else {
                if alreadyQueued && list[i].disposition == nil {
                    queuedRuns.insert(run)
                }
                if list[i].status == .queued || list[i].status == .sending {
                    list[i].status = .sent
                }
                if wasSentWhileBusy && !isSteerOrStop && list[i].disposition != .interrupted
                    && !startedRuns.contains(run) && !endedRuns.contains(run) {
                    queuedRuns.insert(run)
                }
            }
            if steered || list[i].disposition == .steered {
                if let sid = list[i].steerID, let at = appliedSteers[sid] {
                    list[i].steerState = .applied(at: at)
                } else if let sid = list[i].steerID, let reason = rejectedSteers[sid] {
                    list[i].steerState = .rejected(reason: reason)
                } else if list[i].steerState == nil {
                    list[i].steerState = .pending
                }
            }
            let messageID = list[i].id
            let shouldReposition = isSteerOrStop || list[i].disposition?.startsNothing == true
            if list[i].disposition == .interrupted && !endedRuns.contains(run) {
                pendingInterruptRuns.insert(run)
            }
            messages[conv] = list
            if shouldReposition {
                repositionInRun(messageID, run: run, in: conv)
            }
            clearOptimisticWorkingIfIdle(in: conv)
            return
        }

        let initialSteerState: SteerState?
        if steered || resolvedDisposition == .steered {
            if let sid = steerID, let at = appliedSteers[sid] {
                initialSteerState = .applied(at: at)
            } else if let sid = steerID, let reason = rejectedSteers[sid] {
                initialSteerState = .rejected(reason: reason)
            } else {
                initialSteerState = .pending
            }
        } else {
            initialSteerState = nil
        }

        let newID = steerID.map { "user-steer-\($0)" }
            ?? clientMessageID.map { "user-\($0)" }
            ?? (resolvedDisposition?.startsNothing == true ? "user-stop-\(run)-\(UUID().uuidString)" : "user-\(run)")
        guard !list.contains(where: { $0.id == newID }) else { return }
        let initialStatus: ChatMessage.Status = (resolvedDisposition == .queued
            && !startedRuns.contains(run) && !endedRuns.contains(run) && activeRuns[conv] != run) ? .queued : .sent
        if initialStatus == .queued { queuedRuns.insert(run) }
        if resolvedDisposition == .interrupted && !endedRuns.contains(run) {
            pendingInterruptRuns.insert(run)
        }
        let message = ChatMessage(
            id: newID,
            role: .user,
            text: content,
            run: run,
            date: Date(),
            status: initialStatus,
            attachments: attachments,
            scheduled: scheduled,
            clientMessageID: clientMessageID,
            disposition: resolvedDisposition,
            steerID: steerID,
            targetRun: targetRun,
            steerState: initialSteerState
        )
        list.insert(message, at: insertionIndex(for: run, in: list))
        messages[conv] = list
    }

    private func applySteerAccepted(
        conv: String,
        run: String,
        targetRun: String,
        steerID: String,
        clientMessageID: String?,
        content: String
    ) {
        var list = messages[conv] ?? []
        let matchedIndex: Int? = {
            if let cid = clientMessageID, let i = list.firstIndex(where: { $0.clientMessageID == cid }) {
                return i
            }
            if let i = list.firstIndex(where: { $0.steerID == steerID }) {
                return i
            }
            return list.firstIndex {
                $0.run == nil && $0.role == .user && $0.kind == .message && $0.status == .sending
                    && $0.text == content
                    && (clientMessageID == nil || $0.clientMessageID == nil || $0.clientMessageID == clientMessageID)
            }
        }()

        if let i = matchedIndex {
            clearSlowSending(for: list[i].id)
            if list[i].clientMessageID == nil { list[i].clientMessageID = clientMessageID }
            if let promotedRun = promotedSteers[steerID] {
                applyPromotedSteer(promotedRun, steerID: steerID, to: i, in: &list, conv: conv)
                messages[conv] = list
                clearOptimisticWorkingIfIdle(in: conv)
                return
            }
            list[i].run = targetRun
            list[i].targetRun = targetRun
            list[i].steerID = steerID
            list[i].disposition = .steered
            list[i].status = .sent
            list[i].sentWhileBusy = false
            if let at = appliedSteers[steerID] {
                list[i].steerState = .applied(at: at)
            } else if let reason = rejectedSteers[steerID] {
                list[i].steerState = .rejected(reason: reason)
            } else if list[i].steerState == nil {
                list[i].steerState = .pending
            }
            let messageID = list[i].id
            messages[conv] = list
            repositionInRun(messageID, run: targetRun, in: conv)
            clearOptimisticWorkingIfIdle(in: conv)
            return
        }

        let newID = "user-steer-\(steerID)"
        guard !list.contains(where: { $0.id == newID }) else { return }
        if let promotedRun = promotedSteers[steerID] {
            let started = startedRuns.contains(promotedRun) || endedRuns.contains(promotedRun) || activeRuns[conv] == promotedRun
            if !started { queuedRuns.insert(promotedRun) }
            let message = ChatMessage(
                id: newID,
                role: .user,
                text: content,
                run: promotedRun,
                date: Date(),
                status: started ? .sent : .queued,
                clientMessageID: clientMessageID,
                disposition: started ? .started : .queued,
                steerID: steerID
            )
            if started {
                let target = list.firstIndex(where: { $0.run == promotedRun }) ?? insertionIndex(for: promotedRun, in: list)
                list.insert(message, at: target)
            } else {
                list.append(message)
            }
            messages[conv] = list
            return
        }
        let state: SteerState
        if let at = appliedSteers[steerID] {
            state = .applied(at: at)
        } else if let reason = rejectedSteers[steerID] {
            state = .rejected(reason: reason)
        } else {
            state = .pending
        }
        let message = ChatMessage(
            id: newID,
            role: .user,
            text: content,
            run: targetRun,
            date: Date(),
            status: .sent,
            clientMessageID: clientMessageID,
            disposition: .steered,
            steerID: steerID,
            targetRun: targetRun,
            steerState: state
        )
        list.insert(message, at: insertionIndex(for: targetRun, in: list))
        messages[conv] = list
    }

    private func applySteerApplied(
        conv: String,
        run: String,
        targetRun: String,
        steerID: String,
        clientMessageID: String?,
        at: String?
    ) {
        appliedSteers[steerID] = at
        var list = messages[conv] ?? []
        guard let i = list.firstIndex(where: { $0.steerID == steerID })
            ?? clientMessageID.flatMap({ cid in list.firstIndex(where: { $0.clientMessageID == cid }) }) else { return }
        clearSlowSending(for: list[i].id)
        list[i].status = .sent
        list[i].disposition = .steered
        list[i].steerID = steerID
        list[i].targetRun = targetRun
        if list[i].run == nil { list[i].run = targetRun }
        list[i].sentWhileBusy = false
        list[i].steerState = .applied(at: at)
        let messageID = list[i].id
        messages[conv] = list
        repositionInRun(messageID, run: targetRun, in: conv)
        clearOptimisticWorkingIfIdle(in: conv)
    }

    private func applyPromotedSteer(
        _ promotedRun: String,
        steerID: String,
        to index: Int,
        in list: inout [ChatMessage],
        conv: String
    ) {
        clearSlowSending(for: list[index].id)
        list[index].run = promotedRun
        list[index].steerID = steerID
        list[index].steerState = nil
        list[index].targetRun = nil
        list[index].sentWhileBusy = false
        if startedRuns.contains(promotedRun) || endedRuns.contains(promotedRun) || activeRuns[conv] == promotedRun {
            list[index].status = .sent
            list[index].disposition = .started
            let movedID = list[index].id
            let target = list.firstIndex(where: { $0.id != movedID && $0.run == promotedRun })
                ?? insertionIndex(for: promotedRun, in: list)
            let adjusted = target > index ? target - 1 : target
            if adjusted != index {
                let moved = list.remove(at: index)
                list.insert(moved, at: adjusted)
            }
        } else {
            list[index].status = .queued
            list[index].disposition = .queued
            queuedRuns.insert(promotedRun)
            if index != list.count - 1 {
                let moved = list.remove(at: index)
                list.append(moved)
            }
        }
    }

    private func applySteerRejected(
        conv: String,
        run: String,
        targetRun: String,
        steerID: String,
        clientMessageID: String?,
        reason: String,
        promotedRun: String?
    ) {
        var list = messages[conv] ?? []
        let matchedIndex = list.firstIndex(where: { $0.steerID == steerID })
            ?? clientMessageID.flatMap { cid in list.firstIndex(where: { $0.clientMessageID == cid }) }

        if let promotedRun {
            promotedSteers[steerID] = promotedRun
            guard let i = matchedIndex else { return }
            applyPromotedSteer(promotedRun, steerID: steerID, to: i, in: &list, conv: conv)
            messages[conv] = list
            clearOptimisticWorkingIfIdle(in: conv)
        } else {
            rejectedSteers[steerID] = reason
            guard let i = matchedIndex else { return }
            clearSlowSending(for: list[i].id)
            list[i].status = .sent
            list[i].disposition = .steered
            list[i].steerID = steerID
            list[i].targetRun = targetRun
            if list[i].run == nil { list[i].run = targetRun }
            list[i].sentWhileBusy = false
            list[i].steerState = .rejected(reason: reason)
            let messageID = list[i].id
            messages[conv] = list
            repositionInRun(messageID, run: targetRun, in: conv)
            clearOptimisticWorkingIfIdle(in: conv)
        }
    }

    private func receive(conv: String, run: String, delta: String?, content: String?, segment: Int?) {
        var list = messages[conv] ?? []
        var streaming = list.lastIndex { $0.run == run && ReplySegments.isReplyText($0) && $0.status == .streaming }

        // If a delta arrives for a different segment, close the current streaming message first.
        // Scoped to delta events so a late content for an earlier segment can't split a newer one.
        if content == nil,
           let streamingIndex = streaming,
           let existingSegment = list[streamingIndex].segment,
           let newSegment = segment,
           existingSegment != newSegment {
            closeSegment(run: run, in: &list)
            streaming = list.lastIndex { $0.run == run && ReplySegments.isReplyText($0) && $0.status == .streaming }
        }

        if let content {
            // Content event closes one segment.
            if var i = streaming,
               segment == nil || list[i].segment == nil || list[i].segment == segment {
                // A step can start in the middle of a sentence that's still on its way, which
                // closed the first half of it. The two halves are one message (kip#215).
                if segment == nil, let half = list[..<i].lastIndex(where: { $0.run == run && ReplySegments.isReplyText($0) }),
                   toolClosedMessages.contains(list[half].id),
                   Self.matchesNormalizedReply(list[half].text + list[i].text, content) {
                    toolClosedMessages.remove(list[half].id)
                    agentStreamedMessages.remove(list[half].id)
                    list[i].stepsAfter += list[half].stepsAfter
                    list.remove(at: half)
                    i -= 1
                }
                settleReplyRow(at: i, in: &list, content: content, segment: segment)
            } else if let segment {
                // For an intermediate or final content with a segment, look for an existing
                // message with that segment to replace (idempotent for duplicates).
                if let existingIdx = list.firstIndex(where: {
                    $0.run == run && ReplySegments.isReplyText($0) && $0.segment == segment
                }) {
                    settleReplyRow(at: existingIdx, in: &list, content: content, segment: segment)
                } else if let lastIdx = lastReplyIndex(of: run, in: list),
                          list[lastIdx].segment == nil,
                          reconciles(list, lastIdx, with: content) {
                    // The streamed text of this segment, closed by a tool event (for example
                    // `agent.agy` done) before its final content arrived.
                    settleReplyRow(at: lastIdx, in: &list, content: content, segment: segment)
                } else if !list.contains(where: {
                    $0.run == run && ReplySegments.isReplyText($0) && $0.text == content && $0.segment == nil
                }) {
                    // Only append if no matching history/unsegmented row already holds this text.
                    let message = ChatMessage(id: messageID(run: run, segment: segment, in: list), role: .assistant, text: content, run: run, date: Date(), segment: segment)
                    list.insert(message, at: insertionIndex(for: run, in: list))
                }
            } else {
                // No segment: when the run's last reply text is the streamed text this content
                // finishes (closed early by a tool event such as `agent.agy` done), settle that
                // row in place. Otherwise dedupe by exact text, like before.
                if let lastIdx = lastReplyIndex(of: run, in: list),
                   reconciles(list, lastIdx, with: content) {
                    settleReplyRow(at: lastIdx, in: &list, content: content, segment: nil)
                } else if !list.contains(where: { $0.run == run && ReplySegments.isReplyText($0) && $0.text == content }) {
                    let message = ChatMessage(id: messageID(run: run, segment: nil, in: list), role: .assistant, text: content, run: run, date: Date())
                    list.insert(message, at: insertionIndex(for: run, in: list))
                }
            }
        } else if let delta {
            if let i = streaming {
                list[i].text += delta
                list[i].segment = segment ?? list[i].segment
            } else {
                let message = ChatMessage(id: messageID(run: run, segment: segment, in: list), role: .assistant, text: delta, run: run, date: Date(), status: .streaming, segment: segment)
                list.insert(message, at: insertionIndex(for: run, in: list))
            }
        }
        messages[conv] = list
    }

    /// Index of the run's last assistant reply-text row. Cards, files, or notes placed after it
    /// (for example a schedule card) don't change which row a final content finishes.
    private func lastReplyIndex(of run: String, in list: [ChatMessage]) -> Int? {
        list.lastIndex(where: { $0.run == run && ReplySegments.isReplyText($0) })
    }

    /// Whether final `content` finishes the reply row at `index` instead of adding a new one:
    /// the row was closed by a tool event, and the content is the same text apart from
    /// surrounding whitespace/line endings, or (when the text streamed while a subscription-agent tool ran) the streamed text
    /// followed by appended lines. A row settled by its own intermediate content reconciles only
    /// when the content repeats it apart from surrounding whitespace.
    private func reconciles(_ list: [ChatMessage], _ index: Int, with content: String) -> Bool {
        let row = list[index]
        guard row.status == .sent else { return false }
        if toolClosedMessages.contains(row.id) {
            if Self.matchesNormalizedReply(row.text, content) { return true }
            return agentStreamedMessages.contains(row.id)
                && Self.isPrefixWithNewlineAppend(prefix: row.text, full: content)
        }
        return row.text != content && Self.matchesNormalizedReply(row.text, content)
    }

    private func settleReplyRow(at index: Int, in list: inout [ChatMessage], content: String, segment: Int?) {
        list[index].text = content
        list[index].status = .sent
        list[index].segment = segment ?? list[index].segment
        toolClosedMessages.remove(list[index].id)
        agentStreamedMessages.remove(list[index].id)
    }

    private static func normalizedReplyText(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func matchesNormalizedReply(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs { return true }
        let a = normalizedReplyText(lhs)
        let b = normalizedReplyText(rhs)
        return !a.isEmpty && a == b
    }

    private static func isPrefixWithNewlineAppend(prefix existing: String, full content: String) -> Bool {
        let trimmedExisting = normalizedReplyText(existing)
        let trimmedContent = normalizedReplyText(content)
        guard !trimmedExisting.isEmpty,
              trimmedContent.count > trimmedExisting.count,
              trimmedContent.hasPrefix(trimmedExisting) else { return false }
        let remainder = trimmedContent.dropFirst(trimmedExisting.count)
        let afterSpaces = remainder.drop { $0 == " " || $0 == "\t" }
        return afterSpaces.first?.isNewline == true
    }

    /// Something the agent sent you. It goes before the reply it's still writing, which is
    /// where your Mac's history puts it too.
    private func receiveFile(conv: String, run: String?, tc: String?, text: String, attachments: [Attachment]) {
        var list = messages[conv] ?? []
        let id = "file-\(tc ?? UUID().uuidString)"
        guard !list.contains(where: { $0.id == id }) else { return }
        let message = ChatMessage(id: id, role: .assistant, text: text, run: run, date: Date(), attachments: attachments)
        if let run, let i = list.lastIndex(where: { $0.run == run && $0.role == .assistant && $0.status == .streaming }) {
            list.insert(message, at: i)
        } else {
            list.insert(message, at: insertionIndex(for: run, in: list))
        }
        messages[conv] = list
    }

    /// Closes the current streaming message for a run in `list`: marks it sent if non-empty,
    /// removes it if whitespace-only. Returns true when `list` changed.
    @discardableResult
    private func closeSegment(run: String, in list: inout [ChatMessage], byTool: Bool = false, duringAgent: Bool = false) -> Bool {
        guard let i = list.lastIndex(where: { $0.run == run && ReplySegments.isReplyText($0) && $0.status == .streaming }) else { return false }
        if list[i].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            list.remove(at: i)
        } else {
            list[i].status = .sent
            if byTool {
                toolClosedMessages.insert(list[i].id)
                if duringAgent { agentStreamedMessages.insert(list[i].id) }
            }
        }
        return true
    }

    /// Closes the current streaming message for a run in `conv`.
    private func closeSegment(run: String, in conv: String, byTool: Bool = false, duringAgent: Bool = false) {
        guard var list = messages[conv] else { return }
        guard closeSegment(run: run, in: &list, byTool: byTool, duringAgent: duringAgent) else { return }
        messages[conv] = list
    }

    private func clearNegativeVerifiedHTMLPaths() {
        verifiedHTMLPaths = verifiedHTMLPaths.filter { $0.value != nil }
        htmlPathRevision += 1
    }

    /// A request you stopped says so where its reply ended (kip#149), unless nothing showed
    /// for it, a "stop" message of yours already marks it, or the line is there already.
    private func markStopped(run: String, in conv: String) {
        guard var list = messages[conv] else { return }
        let inRun = list.filter { $0.run == run }
        guard inRun.contains(where: { $0.role == .assistant }) || !work(in: conv, run: run).isEmpty,
              !inRun.contains(where: { $0.kind == .stopped || $0.disposition == .stopped }),
              !list.contains(where: { $0.targetRun == run && $0.disposition == .stopped })
        else { return }
        let at = (list.lastIndex { $0.run == run } ?? list.count - 1) + 1
        list.insert(ChatMessage(id: "stopped-\(run)", role: .assistant, text: "", run: run, date: Date(), kind: .stopped), at: at)
        messages[conv] = list
    }

    private func finish(run: String, in conv: String) {
        clearNegativeVerifiedHTMLPaths()
        guard var list = messages[conv] else { return }
        for i in list.indices.reversed() where list[i].run == run && list[i].status == .streaming {
            if ReplySegments.isReplyText(list[i]) && list[i].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                list.remove(at: i)
            } else {
                list[i].status = .sent
            }
        }
        messages[conv] = list
    }

    /// What you decided, as the conversation keeps it: the question and your answer as
    /// messages, or one line ("Allowed", "Declined to answer"). Skips what's already there.
    private func keep(_ approval: Approval, outcome: Record.Outcome?, answer: String?) {
        guard let conv = approval.conv else { return }
        var rows: [ChatMessage] = []
        let now = Date()
        if approval.kind == .question {
            rows.append(ChatMessage(id: "asked-\(approval.id)", role: .assistant, text: approval.title, run: approval.run,
                                    date: approval.created ?? now, kind: .question, about: approval.id))
        }
        if let answer {
            rows.append(ChatMessage(id: "answer-\(approval.id)", role: .user, text: answer, run: approval.run,
                                    date: now, kind: .answer, about: approval.id))
        } else if let outcome {
            let record: Record
            switch approval.kind {
            case .question:
                record = Record(outcome: outcome)
            case .site:
                // The card's own question ("Allow Kip to open …?") reads oddly after the fact;
                // keep it the way the agent's history words it.
                record = Record(outcome: outcome, title: approval.pageSites.isEmpty
                                    ? String(localized: "Opening a website") : ToolLabel.pageFiles,
                                target: approval.site ?? approval.target)
            case .install:
                // Worded the way the agent's history words it: "Installing Node packages".
                let plain = ToolLabel.installing(approval.install)
                record = Record(outcome: outcome, title: plain.title, target: plain.target)
            default:
                record = Record(outcome: outcome, title: approval.title, target: approval.target, deed: approval.deed)
            }
            rows.append(ChatMessage(id: "record-\(approval.id)", role: .user, text: "", run: approval.run,
                                    date: now, kind: .record(record), about: approval.id))
        }
        var list = messages[conv] ?? []
        for row in rows where !list.contains(where: { $0.about == row.about && $0.role == row.role }) {
            list.insert(row, at: insertionIndex(for: approval.run, in: list))
        }
        messages[conv] = list
    }

    // MARK: Helpers

    /// The checklist and talking to you show up in their own ways, not as steps.
    static func isQuiet(_ tool: String) -> Bool {
        // A reminder shows as its own card instead.
        tool.hasPrefix("plan.") || tool.hasPrefix("schedule.") || WorkKind(tool: tool) == .ask
    }

    /// Takes a step as the agent tells it. A `tool` event may have told part of it already.
    private func receive(_ step: WorkStep, in conv: String) {
        guard step.role != .tool || !Self.isQuiet(step.tool) else { return }
        var steps = work[conv] ?? []
        if let i = steps.lastIndex(where: { $0.id == step.id }) {
            var step = step
            step.agent = step.agent ?? steps[i].agent
            step.finished = step.finished || steps[i].finished
            step.ok = step.ok ?? steps[i].ok
            steps[i] = step
        } else {
            steps.append(step)
            if !step.finished, step.role != .note, step.role != .thought { noteWork(in: conv, run: step.run) }
        }
        work[conv] = steps
    }

    /// Kip went on working after what it said last, so that wasn't its answer.
    private func noteWork(in conv: String, run: String?) {
        guard let run, let i = messages[conv]?.lastIndex(where: { $0.run == run && ReplyTurn.isWords($0) }) else { return }
        messages[conv]?[i].stepsAfter += 1
    }

    /// Adds a step as it starts, and marks it done when it finishes.
    private func note(step tool: String, tc: String?, run: String?, target: String?, finished: Bool, ok: Bool?, agent: String? = nil, in conv: String) {
        guard !Self.isQuiet(tool) else { return }
        var steps = work[conv] ?? []
        let index: Int?
        if let tc {
            index = steps.lastIndex { $0.id == tc }
        } else {
            index = steps.lastIndex { $0.run == run && $0.tool == tool && !$0.finished }
        }
        if let index {
            if let target, steps[index].target == nil { steps[index].target = target }
            if let agent { steps[index].agent = agent }
            if finished {
                steps[index].finished = true
                steps[index].ok = ok
            }
        } else {
            steps.append(WorkStep(id: tc ?? "step-\(UUID().uuidString)", run: run, tool: tool, target: target,
                                  ok: finished ? ok : nil, finished: finished, agent: agent))
            if !finished { noteWork(in: conv, run: run) }
        }
        work[conv] = steps
    }

    private func update(_ id: String, in conv: String, _ change: (inout ChatMessage) -> Void) {
        guard let i = messages[conv]?.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[conv]![i])
    }

    /// Notes new activity in a conversation. It keeps its place in the list, which is yours to
    /// arrange; one the list doesn't have yet goes on top.
    private func bump(_ conv: String, title: String?) {
        if let i = conversations.firstIndex(where: { $0.id == conv }) {
            conversations[i].updated = Date()
            if conversations[i].title == nil, let title { conversations[i].title = String(title.prefix(60)) }
        } else {
            conversations.insert(ConversationSummary(id: conv, title: title.map { String($0.prefix(60)) }, updated: Date()), at: 0)
            if title == nil { loadName(of: conv) }
        }
    }

    /// A conversation that started somewhere else may have its name and symbol already, and no
    /// event says so (kip#235).
    private func loadName(of conv: String) {
        guard let service, !isLocalConversation(conv) else { return }
        let paired = pairing
        Task {
            guard let known = try? await service.conversations().first(where: { $0.id == conv }), paired == pairing,
                  let i = conversations.firstIndex(where: { $0.id == conv }) else { return }
            if conversations[i].title == nil {
                conversations[i].title = known.title
                conversations[i].renamed = known.renamed
            }
            if conversations[i].symbol == nil { conversations[i].symbol = known.symbol }
        }
    }

    private func note(_ error: Error) {
        if case AgentError.unauthorized = error {
            connection = .offline(message(for: error))
        } else if connection != .connected {
            connection = .offline(message(for: error))
        }
    }

    private nonisolated func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

// MARK: What a plan's sign-in sheet asks of the Mac

extension ChatStore: PlanSigning {
    public func readPlans() async throws -> [OwnPlan] {
        let fresh = try await planService().ownPlans()
        take(ownPlans: fresh)
        return fresh
    }

    public func addPlanTool(_ id: String) async throws { try await planService().addPlanTool(id) }
    public func startPlanSignIn(_ id: String) async throws -> PlanSignIn { try await planService().startPlanSignIn(id) }
    public func planSignIn(_ id: String) async throws -> PlanSignIn { try await planService().planSignIn(id) }
    public func finishPlanSignIn(_ id: String, code: String) async throws -> PlanSignIn {
        try await planService().finishPlanSignIn(id, code: code)
    }
    public func cancelPlanSignIn(_ id: String) async throws { try await planService().cancelPlanSignIn(id) }
}

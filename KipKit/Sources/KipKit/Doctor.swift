import Foundation

// MARK: - Doctor
//
// Kip's Doctor: one plain-word health check of everything Kip runs on your Mac, with a fix for
// each problem where there is one. People never see the names of Kip's helpers or their raw
// errors here; those go only into the diagnostics text that people can copy for a bug report.
//
// The Mac works out a `DoctorReport` from what it sees (`DoctorInputs`), shows it in Settings,
// and hands it to your agent, so iPhone and iPad show the same report and can ask the Mac to
// run the fixes marked `remote`.

/// One thing the Doctor can do about a problem.
public struct DoctorFix: Codable, Equatable, Hashable, Sendable {
    /// What the fix does. Unknown actions (from a newer Mac) decode as `.unknown` and are shown
    /// without a button.
    public enum Action: String, Codable, Sendable, CaseIterable {
        /// Restart Kip's background services.
        case restartServices = "restart_services"
        /// Connect Kip on the Mac to its own assistant again.
        case connectThisMac = "connect_this_mac"
        /// Start Apple's container tool.
        case startEngine = "start_engine"
        /// Open the page to download Apple's container tool.
        case getEngine = "get_engine"
        /// Turn on the firewall rule that keeps the workspace in, with the Mac's password.
        case protectWorkspace = "protect_workspace"
        /// Download and set up the workspace Kip runs code in.
        case buildWorkspace = "build_workspace"
        /// Sign a coding agent in again (on the Mac).
        case signInAgent = "sign_in_agent"
        /// Download a coding agent again after its set-up failed.
        case reinstallAgent = "reinstall_agent"
        /// Join Kip's private network again.
        case reconnectNetwork = "reconnect_network"
        /// Sign in to Kip's private network.
        case signInNetwork = "sign_in_network"
        /// Bring Kip's own settings on an older Mac up to date (more of what the assistant
        /// may reach, like GitHub, web search and connectors).
        case updateSettings = "update_settings"
        case unknown

        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Action(rawValue: raw) ?? .unknown
        }
    }

    public var action: Action
    /// The button's words, like "Restart" or "Turn On".
    public var label: String
    /// The coding agent a sign-in or reinstall is for.
    public var target: String?
    /// The fix installs software or changes something on the Mac, so Kip asks first.
    public var needsApproval: Bool
    /// What Kip asks before an approved fix, in plain words.
    public var approvalMessage: String?
    /// iPhone and iPad may ask the Mac to run it.
    public var remote: Bool

    public init(
        action: Action,
        label: String,
        target: String? = nil,
        needsApproval: Bool = false,
        approvalMessage: String? = nil,
        remote: Bool = false
    ) {
        self.action = action
        self.label = label
        self.target = target
        self.needsApproval = needsApproval
        self.approvalMessage = approvalMessage
        self.remote = remote
    }

    /// Names a fix in a request from another device: `sign_in_agent:claude`.
    public var id: String {
        if let target, !target.isEmpty { return "\(action.rawValue):\(target)" }
        return action.rawValue
    }

    enum CodingKeys: String, CodingKey {
        case action, label, target, remote
        case needsApproval = "needs_approval"
        case approvalMessage = "approval_message"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        action = try c.decodeIfPresent(Action.self, forKey: .action) ?? .unknown
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        target = try c.decodeIfPresent(String.self, forKey: .target)
        needsApproval = try c.decodeIfPresent(Bool.self, forKey: .needsApproval) ?? false
        approvalMessage = try c.decodeIfPresent(String.self, forKey: .approvalMessage)
        remote = try c.decodeIfPresent(Bool.self, forKey: .remote) ?? false
    }
}

/// One line of the Doctor's report.
public struct DoctorCheck: Codable, Equatable, Identifiable, Sendable {
    public enum Status: String, Codable, Sendable {
        /// Working.
        case ok
        /// Not in use, and that's fine (like the private network before you sign in).
        case off
        /// Kip is starting or fixing it by itself.
        case working
        /// Works, but something could be better (an agent that isn't signed in).
        case notice
        /// Needs a hand.
        case problem

        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Status(rawValue: raw) ?? .notice
        }

        var rank: Int {
            switch self {
            case .ok, .off: return 0
            case .working: return 1
            case .notice: return 2
            case .problem: return 3
            }
        }
    }

    /// Stable: `assistant`, `memory`, `workspace`, `engine`, `image`, `parts`, `network`,
    /// `protection`, `mac`, `agent.<id>`.
    public var id: String
    /// What people call it: "Assistant", "Memory", "Workspace", "Claude".
    public var title: String
    public var status: Status
    /// A few words: "Running", "Isn't running", "Needs you to sign in".
    public var summary: String
    /// One or two plain sentences: what it means and what the fix does.
    public var explanation: String?
    public var fix: DoctorFix?

    public init(
        id: String,
        title: String,
        status: Status,
        summary: String,
        explanation: String? = nil,
        fix: DoctorFix? = nil
    ) {
        self.id = id
        self.title = title
        self.status = status
        self.summary = summary
        self.explanation = explanation
        self.fix = fix
    }
}

/// Everything the Doctor found, newest first in importance.
public struct DoctorReport: Codable, Equatable, Sendable {
    public var checks: [DoctorCheck]
    public var checkedAt: Date

    public init(checks: [DoctorCheck], checkedAt: Date = Date()) {
        self.checks = checks
        self.checkedAt = checkedAt
    }

    enum CodingKeys: String, CodingKey {
        case checks
        case checkedAt = "checked_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        checks = (try c.decodeIfPresent([Lenient<DoctorCheck>].self, forKey: .checks))?.compactMap(\.value) ?? []
        if let text = try? c.decode(String.self, forKey: .checkedAt),
           let date = ISO8601DateFormatter().date(from: text) {
            checkedAt = date
        } else if let seconds = try? c.decode(Double.self, forKey: .checkedAt) {
            checkedAt = Date(timeIntervalSince1970: seconds)
        } else {
            checkedAt = Date()
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(checks, forKey: .checks)
        try c.encode(ISO8601DateFormatter().string(from: checkedAt), forKey: .checkedAt)
    }

    public var hasProblem: Bool { checks.contains { $0.status == .problem } }
    public var isWorking: Bool { checks.contains { $0.status == .working } }

    /// The worst status in the report.
    public var overall: DoctorCheck.Status {
        checks.map(\.status).max { $0.rank < $1.rank } ?? .ok
    }

    /// One line for the top of the Doctor and for Settings.
    public var headline: String {
        if hasProblem { return "Kip needs a hand" }
        if isWorking { return "Kip is fixing things\u{2026}" }
        let notes = checks.filter { $0.status == .notice }.count
        if notes == 1 { return "Kip is working, with 1 thing to look at" }
        if notes > 1 { return "Kip is working, with \(notes) things to look at" }
        return "Everything\u{2019}s working"
    }

    /// The problems first, then what's being fixed, then notices, then the rest, each group in
    /// the order the checks were made.
    public var sorted: [DoctorCheck] {
        checks.enumerated()
            .sorted { a, b in
                if a.element.status.rank != b.element.status.rank {
                    return a.element.status.rank > b.element.status.rank
                }
                return a.offset < b.offset
            }
            .map(\.element)
    }

    /// The fix the report offers for `id`, if any.
    public func fix(id: String) -> DoctorFix? {
        checks.lazy.compactMap(\.fix).first { $0.id == id }
    }

    /// The report as plain text, for sharing from iPhone or iPad.
    public var plainText: String {
        var lines = ["Kip Doctor: \(headline)"]
        for check in sorted {
            var line = "\u{2022} \(check.title): \(check.summary)"
            if let explanation = check.explanation, !explanation.isEmpty {
                line += ". \(explanation)"
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }
}

/// What your Mac's agent returns for `GET /v1/doctor`: the Mac's latest report, and fixes that
/// other devices asked for and the Mac hasn't run yet.
public struct DoctorSnapshot: Decodable, Equatable, Sendable {
    public struct Request: Decodable, Equatable, Sendable, Identifiable {
        public var id: String
        public var fix: String
    }

    public var report: DoctorReport?
    public var pending: [Request]

    public init(report: DoctorReport?, pending: [Request] = []) {
        self.report = report
        self.pending = pending
    }

    enum CodingKeys: String, CodingKey { case report, pending }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        report = try? c.decodeIfPresent(DoctorReport.self, forKey: .report)
        pending = (try? c.decodeIfPresent([Lenient<Request>].self, forKey: .pending))?.compactMap(\.value) ?? []
    }
}

// MARK: - Inputs

/// What the Mac sees, gathered by Kip on the Mac and turned into a report by `KipDoctor`.
public struct DoctorInputs: Equatable, Sendable {
    /// Apple's container tool, which the workspace runs on.
    public enum Engine: Equatable, Sendable {
        /// Couldn't be checked.
        case unknown
        /// This Mac can't run it: it isn't Apple silicon, or its macOS is older than 26.
        case unsupported
        case notInstalled
        case notRunning
        /// It runs, but the firewall rule that keeps the workspace in is off.
        case unprotected
        case running

        /// Something here has to be put right before the workspace can start.
        public var isBlocking: Bool {
            switch self {
            case .unknown, .running: return false
            case .unsupported, .notInstalled, .notRunning, .unprotected: return true
            }
        }
    }

    public enum WorkspaceImage: Equatable, Sendable {
        case unknown
        case present
        /// Missing. `canBuild` is false when this copy of Kip can't set it up itself.
        case missing(canBuild: Bool)
        case building
    }

    public enum Network: Equatable, Sendable {
        /// Never signed in on this Mac: fine, it's only for reaching the Mac away from home.
        case notUsed
        case starting
        case connected(devicesCanReach: Bool)
        case needsSignIn
        case needsApproval
        case failed
    }

    public struct Agent: Equatable, Sendable {
        public enum State: Equatable, Sendable {
            case ready
            /// An API key is saved, and the subscription isn't signed in.
            case apiKeyOnly
            case needsSignIn
            case settingUp
            case setUpFailed
        }

        public var id: String
        public var name: String
        public var state: State
        public var isDefault: Bool

        public init(id: String, name: String, state: State, isDefault: Bool = false) {
            self.id = id
            self.name = name
            self.state = state
            self.isDefault = isDefault
        }

        /// The agents a person chose to add, as their Mac lists them.
        public static func from(_ agents: [CodingAgent]) -> [Agent] {
            agents.compactMap { agent in
                let state: State
                switch agent.state {
                case .notAdded:
                    return nil
                case .adding:
                    state = .settingUp
                case .failed:
                    state = .setUpFailed
                case .added:
                    state = agent.hasAPIKeyOnly ? .apiKeyOnly : (agent.hasAnyAuth ? .ready : .needsSignIn)
                }
                return Agent(id: agent.id, name: agent.name, state: state, isDefault: agent.isDefault)
            }
        }
    }

    public var services: LocalServicesStatus
    /// Helpers that aren't inside the app or anywhere Kip looks.
    public var missingParts: Set<DaemonKind>
    /// Another app answers on the address Kip's assistant needs.
    public var addressInUse: Bool
    public var engine: Engine
    /// Kip on this Mac uses another Mac's agent.
    public var usesAnotherMac: Bool
    public var workspaceImage: WorkspaceImage
    public var network: Network
    public var agents: [Agent]
    /// Services Kip is restarting by itself right now.
    public var autoRepairing: Bool
    /// What Kip's assistant on this Mac could be allowed to use, as the sandbox names it
    /// (`github`, `tavily`, `mcp`…). Empty when it's up to date.
    public var settingsUpdate: [String]
    /// Services with a saved key that a settings file on this Mac keeps off. Kip never changes
    /// that file.
    public var settingsBlocked: [String]
    /// That file also blocks every website it doesn't list, and no choice in Kip says otherwise.
    public var newSitesBlocked: Bool
    /// The workspace is too old for Kip to let its assistant use anything new.
    public var workspaceOutdated: Bool
    /// Kip on the Mac is connected to the assistant on this Mac: nil when that doesn't apply
    /// (it isn't running, or Kip is paired with another Mac).
    public var thisMacConnected: Bool?
    /// Why Kip couldn't connect to this Mac's assistant, already in plain words.
    public var connectionProblem: String?
    /// Coding agents the workspace started without, because their settings disagree with
    /// Kip's (by name: "agy", "Codex").
    public var agentsLeftOut: [String]
    /// The agent whose subscription the default model runs on, when it isn't signed in.
    public var defaultModelNeedsSignIn: String?
    /// No model can answer, and nobody has chosen one yet.
    public var nothingAnswers: Bool

    public init(
        services: LocalServicesStatus,
        missingParts: Set<DaemonKind> = [],
        addressInUse: Bool = false,
        engine: Engine = .unknown,
        usesAnotherMac: Bool = false,
        workspaceImage: WorkspaceImage = .unknown,
        network: Network = .notUsed,
        agents: [Agent] = [],
        autoRepairing: Bool = false,
        settingsUpdate: [String] = [],
        settingsBlocked: [String] = [],
        newSitesBlocked: Bool = false,
        workspaceOutdated: Bool = false,
        thisMacConnected: Bool? = nil,
        connectionProblem: String? = nil,
        agentsLeftOut: [String] = [],
        defaultModelNeedsSignIn: String? = nil,
        nothingAnswers: Bool = false
    ) {
        self.services = services
        self.missingParts = missingParts
        self.addressInUse = addressInUse
        self.engine = engine
        self.usesAnotherMac = usesAnotherMac
        self.workspaceImage = workspaceImage
        self.network = network
        self.agents = agents
        self.autoRepairing = autoRepairing
        self.settingsUpdate = settingsUpdate
        self.settingsBlocked = settingsBlocked
        self.newSitesBlocked = newSitesBlocked
        self.workspaceOutdated = workspaceOutdated
        self.thisMacConnected = thisMacConnected
        self.connectionProblem = connectionProblem
        self.agentsLeftOut = agentsLeftOut
        self.defaultModelNeedsSignIn = defaultModelNeedsSignIn
        self.nothingAnswers = nothingAnswers
    }
}

// MARK: - Evaluation

public enum KipDoctor {
    /// What people call each helper. Never its program name.
    public static func title(for kind: DaemonKind) -> String {
        switch kind {
        case .planloopd: return "Assistant"
        case .musterbook: return "Memory"
        case .exeat: return "Workspace"
        }
    }

    static func checkID(for kind: DaemonKind) -> String {
        switch kind {
        case .planloopd: return "assistant"
        case .musterbook: return "memory"
        case .exeat: return "workspace"
        }
    }

    private static func purpose(of kind: DaemonKind) -> String {
        switch kind {
        case .planloopd: return "Kip can\u{2019}t answer messages until it\u{2019}s running."
        case .musterbook: return "Kip can still chat, but it won\u{2019}t remember new notes until it\u{2019}s running."
        case .exeat: return "Kip can still chat, but it can\u{2019}t run code, browse or use tools until it\u{2019}s running."
        }
    }

    static let restart = DoctorFix(action: .restartServices, label: "Restart", remote: true)

    /// Turns what the Mac sees into the report people read.
    public static func evaluate(_ inputs: DoctorInputs, at date: Date = Date()) -> DoctorReport {
        // Kip starts none of its services on a Mac that can't run them, so there's one thing to say.
        if inputs.engine == .unsupported {
            return DoctorReport(checks: [macCheck(inputs), networkCheck(inputs.network)], checkedAt: date)
        }
        var checks: [DoctorCheck] = []

        if !inputs.missingParts.isEmpty {
            let names = DaemonKind.allCases
                .filter { inputs.missingParts.contains($0) }
                .map { title(for: $0) }
            checks.append(DoctorCheck(
                id: "parts",
                title: "Kip\u{2019}s files",
                status: .problem,
                summary: "Part of Kip is missing",
                explanation: "This copy of Kip is missing what it needs for \(listed(names)). Install Kip again to put it back."
            ))
        }

        // The order things depend on: the assistant first, then the workspace, then memory.
        for kind in [DaemonKind.planloopd, .exeat, .musterbook] {
            checks.append(serviceCheck(kind, inputs: inputs))
            if kind == .planloopd, inputs.thisMacConnected == false {
                checks.append(DoctorCheck(
                    id: "connection", title: "This Mac", status: .problem, summary: "Not connected",
                    explanation: inputs.connectionProblem
                        ?? "Kip on this Mac isn\u{2019}t connected to its own assistant, so it can\u{2019}t send messages.",
                    fix: DoctorFix(action: .connectThisMac, label: "Connect")
                ))
            }
            if kind == .exeat {
                checks.append(contentsOf: workspaceChecks(inputs))
            }
        }

        if !inputs.agentsLeftOut.isEmpty, inputs.services.state(for: .exeat).isRunning {
            let names = joined(inputs.agentsLeftOut)
            let one = inputs.agentsLeftOut.count == 1
            checks.append(DoctorCheck(
                id: "agents-left-out", title: "Coding agents", status: .notice,
                summary: "\(names) \(one ? "is" : "are") off",
                explanation: "\(one ? "Its" : "Their") settings on this Mac disagree with the workspace\u{2019}s, so Kip started the workspace without \(one ? "it" : "them"). This can happen after an update. Try Again checks once more.",
                fix: DoctorFix(action: .restartServices, label: "Try Again", remote: true)
            ))
        }
        if let settings = settingsCheck(inputs.settingsUpdate) {
            checks.append(settings)
        }
        if inputs.nothingAnswers {
            checks.append(DoctorCheck(
                id: "model", title: "Model", status: .problem, summary: "Nothing to answer with",
                explanation: "Kip needs a plan you already pay for, such as Claude, or an API key. A model that runs on this Mac works too, while the app that runs it is open.",
                fix: DoctorFix(action: .signInAgent, label: "Choose\u{2026}")
            ))
        }
        checks.append(contentsOf: keptOffChecks(inputs))
        checks.append(contentsOf: agentChecks(inputs.agents, defaultModelNeeds: inputs.defaultModelNeedsSignIn))
        checks.append(networkCheck(inputs.network))
        return DoctorReport(checks: checks, checkedAt: date)
    }

    private static func macCheck(_ inputs: DoctorInputs) -> DoctorCheck {
        if inputs.usesAnotherMac {
            return DoctorCheck(id: "mac", title: "This Mac", status: .ok, summary: "Uses another Mac")
        }
        return DoctorCheck(
            id: "mac", title: "This Mac", status: .problem, summary: "Needs another Mac",
            explanation: AgentMac.cannotRunAgent
        )
    }

    private static func serviceCheck(_ kind: DaemonKind, inputs: DoctorInputs) -> DoctorCheck {
        let id = checkID(for: kind)
        let name = title(for: kind)
        let gaveUpOrOff: Bool
        switch inputs.services.state(for: kind) {
        case .failed, .stopped: gaveUpOrOff = true
        default: gaveUpOrOff = false
        }
        if kind == .exeat, inputs.engine.isBlocking, !inputs.services.state(for: kind).isRunning {
            // Restarting can't help until what's under it is ready, so point there instead.
            return DoctorCheck(
                id: id, title: name, status: .notice, summary: "Waiting",
                explanation: inputs.engine == .unprotected
                    ? "It starts once its protection is on. " + purpose(of: kind)
                    : "It starts once Apple\u{2019}s container tool is ready. " + purpose(of: kind)
            )
        }
        if kind == .planloopd, inputs.addressInUse, gaveUpOrOff, !inputs.autoRepairing {
            return DoctorCheck(
                id: id, title: name, status: .problem,
                summary: "Another app is in the way",
                explanation: "Another app on this Mac is using the address Kip\u{2019}s assistant needs. Quit any other copy of Kip or test app, then restart.",
                fix: restart
            )
        }
        switch inputs.services.state(for: kind) {
        case .running:
            return DoctorCheck(id: id, title: name, status: .ok, summary: "Running")
        case .starting:
            return DoctorCheck(id: id, title: name, status: .working, summary: "Starting\u{2026}")
        case .restarting:
            return DoctorCheck(
                id: id, title: name, status: .working, summary: "Restarting\u{2026}",
                explanation: "It stopped, so Kip is starting it again."
            )
        case .unavailable:
            return DoctorCheck(
                id: id, title: name, status: .problem, summary: "Missing",
                explanation: "This copy of Kip doesn\u{2019}t have it. Install Kip again to put it back. " + purpose(of: kind)
            )
        case .failed:
            if inputs.autoRepairing {
                return DoctorCheck(
                    id: id, title: name, status: .working, summary: "Restarting\u{2026}",
                    explanation: "It stopped, so Kip is starting it again."
                )
            }
            return DoctorCheck(
                id: id, title: name, status: .problem, summary: "Isn\u{2019}t running",
                explanation: "It kept stopping, so Kip paused it. " + purpose(of: kind),
                fix: restart
            )
        case .stopped:
            return DoctorCheck(
                id: id, title: name, status: .problem, summary: "Off",
                explanation: purpose(of: kind),
                fix: DoctorFix(action: .restartServices, label: "Start", remote: true)
            )
        }
    }

    private static func workspaceChecks(_ inputs: DoctorInputs) -> [DoctorCheck] {
        var checks: [DoctorCheck] = []
        let tool = "Apple\u{2019}s container tool"
        switch inputs.engine {
        case .unknown, .unsupported:
            return checks
        case .notInstalled:
            checks.append(DoctorCheck(
                id: "engine", title: tool, status: .problem, summary: "Not installed",
                explanation: "Kip\u{2019}s workspace runs on this free tool from Apple. Download its installer package, open it and follow its steps, then check again here.",
                fix: DoctorFix(action: .getEngine, label: "Download")
            ))
            return checks
        case .notRunning:
            checks.append(DoctorCheck(
                id: "engine", title: tool, status: .problem, summary: "Isn\u{2019}t running",
                explanation: "Kip\u{2019}s workspace runs on it, so code, browsing and tools wait until it\u{2019}s running.",
                fix: DoctorFix(
                    action: .startEngine, label: "Start", needsApproval: true,
                    approvalMessage: "Kip will start Apple\u{2019}s container tool on your Mac. The first time, the tool also downloads the Linux it runs.",
                    remote: true
                )
            ))
            return checks
        case .unprotected:
            checks.append(DoctorCheck(id: "engine", title: tool, status: .ok, summary: "Running"))
            checks.append(DoctorCheck(
                id: "protection", title: "Workspace protection", status: .problem, summary: "Off",
                explanation: "A firewall rule keeps Kip\u{2019}s workspace from reaching your Mac and your network except through Kip. The workspace doesn\u{2019}t run without it.",
                fix: DoctorFix(
                    action: .protectWorkspace, label: "Turn On", needsApproval: true,
                    approvalMessage: WorkspaceSetupStep.protection.explanation
                )
            ))
            return checks
        case .running:
            checks.append(DoctorCheck(id: "engine", title: tool, status: .ok, summary: "Running"))
        }

        switch inputs.workspaceImage {
        case .unknown, .present:
            break
        case .building:
            checks.append(DoctorCheck(
                id: "image", title: "Workspace set-up", status: .working, summary: "Setting up\u{2026}",
                explanation: "Kip is downloading what its workspace needs. This takes a few minutes the first time."
            ))
        case .missing(let canBuild):
            checks.append(DoctorCheck(
                id: "image", title: "Workspace set-up", status: .problem, summary: "Not set up",
                explanation: canBuild
                    ? "Kip needs to download what its workspace runs on before it can run code or browse."
                    : "Kip needs what its workspace runs on, and this copy of Kip can\u{2019}t set it up. Install Kip again.",
                fix: canBuild
                    ? DoctorFix(
                        action: .buildWorkspace, label: "Set Up", needsApproval: true,
                        approvalMessage: "Kip will download and set up its workspace. It takes a few minutes and about 1 GB of space.",
                        remote: true
                    )
                    : nil
            ))
        }
        return checks
    }

    /// What people call the coding agent a companion policy file is for.
    public static func agentName(forPolicyFile file: String) -> String {
        let stem = (file as NSString).deletingPathExtension
        switch stem.lowercased() {
        case "agy": return "agy"
        case "codex": return "Codex"
        case "claude": return "Claude"
        case "grok": return "Grok Build"
        default: return stem
        }
    }

    /// What turning on these providers gets people, in their words.
    public static func features(for providers: [String]) -> [String] {
        var out: [String] = []
        func add(_ word: String) { if !out.contains(word) { out.append(word) } }
        for provider in providers {
            switch provider {
            case "github": add("GitHub")
            case "tavily", "exa", "brave": add("web search")
            case "mcp": add("connectors")
            case "google": add("Google")
            default: add("more models")
            }
        }
        return out
    }

    private static func settingsCheck(_ providers: [String]) -> DoctorCheck? {
        guard !providers.isEmpty else { return nil }
        let what = joined(features(for: providers))
        return DoctorCheck(
            id: "settings", title: "Kip\u{2019}s settings", status: .notice, summary: "Update available",
            explanation: "This Mac was set up before Kip\u{2019}s assistant could use \(what). Updating lets it. A settings file you wrote yourself stays as it is.",
            fix: DoctorFix(
                action: .updateSettings, label: "Update", needsApproval: true,
                approvalMessage: "Kip will let its assistant on your Mac use \(what). Your limits and any settings file you wrote yourself stay as they are.",
                remote: true
            )
        )
    }

    /// What Update can't bring, because it isn't Kip's to change, and what the person can do.
    private static func keptOffChecks(_ inputs: DoctorInputs) -> [DoctorCheck] {
        var checks: [DoctorCheck] = []
        if inputs.workspaceOutdated {
            checks.append(DoctorCheck(
                id: "workspace-old", title: "Kip\u{2019}s settings", status: .notice, summary: "Can\u{2019}t be updated",
                explanation: "The workspace running on this Mac is older than Kip, so Kip can\u{2019}t turn on newer features such as web search. Update Kip, then open it again."
            ))
        }
        if !inputs.settingsBlocked.isEmpty {
            let names = joined(inputs.settingsBlocked.map(serviceName(for:)))
            let one = inputs.settingsBlocked.count == 1
            let search = inputs.settingsBlocked.contains { ["tavily", "exa", "brave"].contains($0) }
            let instead = search ? ", or choose another service under Web Search in Settings \u{203A} Connections" : ""
            checks.append(DoctorCheck(
                id: "settings-blocked", title: "Blocked services", status: .notice,
                summary: "\(names) \(one ? "is" : "are") blocked",
                explanation: "A rule in your own settings file on this Mac blocks \(names). Kip never changes that file. Take the rule out to use \(one ? "it" : "them")\(instead)."
            ))
        }
        if inputs.newSitesBlocked {
            checks.append(DoctorCheck(
                id: "new-sites", title: "New websites", status: .notice, summary: "Blocked",
                explanation: "Your own settings file on this Mac blocks every website it doesn\u{2019}t list, so Kip can\u{2019}t open new ones or ask you about them. To change that, choose Ask About New Sites or Open Any Site in Settings \u{203A} Connections on this Mac."
            ))
        }
        return checks
    }

    /// What people call a service.
    static func serviceName(for id: String) -> String {
        switch id {
        case "tavily": return "Tavily"
        case "exa": return "Exa"
        case "brave": return "Brave Search"
        case "github": return "GitHub"
        case "google": return "Google"
        case "mcp": return "Connectors"
        case "anthropic": return "Anthropic"
        case "openai": return "OpenAI"
        case "openrouter": return "OpenRouter"
        case "xai": return "xAI"
        case "groq": return "Groq"
        case "gemini": return "Gemini"
        default: return id
        }
    }

    private static func joined(_ words: [String]) -> String {
        switch words.count {
        case 0: return "new features"
        case 1: return words[0]
        case 2: return "\(words[0]) and \(words[1])"
        default: return words.dropLast().joined(separator: ", ") + " and \(words.last!)"
        }
    }

    private static func agentChecks(_ agents: [DoctorInputs.Agent], defaultModelNeeds: String?) -> [DoctorCheck] {
        agents.map { agent in
            let id = "agent.\(agent.id)"
            if agent.id == defaultModelNeeds, agent.state == .apiKeyOnly || agent.state == .needsSignIn {
                return DoctorCheck(
                    id: id, title: agent.name, status: .problem,
                    summary: "Subscription not signed in",
                    explanation: agent.state == .apiKeyOnly
                        ? "Your default model runs on your \(agent.name) subscription. An API key is saved, but it doesn\u{2019}t cover that model."
                        : "Your default model runs on your \(agent.name) subscription.",
                    fix: DoctorFix(action: .signInAgent, label: "Sign In", target: agent.id)
                )
            }
            switch agent.state {
            case .ready:
                return DoctorCheck(id: id, title: agent.name, status: .ok, summary: "Signed in")
            case .apiKeyOnly:
                return DoctorCheck(
                    id: id, title: agent.name, status: .ok, summary: "API key saved",
                    explanation: "Its subscription isn\u{2019}t signed in, so models from the subscription can\u{2019}t answer."
                )
            case .settingUp:
                return DoctorCheck(id: id, title: agent.name, status: .working, summary: "Setting up\u{2026}")
            case .needsSignIn:
                return DoctorCheck(
                    id: id, title: agent.name,
                    status: agent.isDefault ? .problem : .notice,
                    summary: "Needs you to sign in",
                    explanation: agent.isDefault
                        ? "\(agent.name) does coding work when you don\u{2019}t name an agent, and it isn\u{2019}t signed in, or its sign-in ran out."
                        : "It isn\u{2019}t signed in, or its sign-in ran out. Kip uses your other agents until you sign in.",
                    fix: DoctorFix(action: .signInAgent, label: "Sign In", target: agent.id)
                )
            case .setUpFailed:
                return DoctorCheck(
                    id: id, title: agent.name,
                    status: agent.isDefault ? .problem : .notice,
                    summary: "Couldn\u{2019}t be set up",
                    explanation: "Kip couldn\u{2019}t download it. Try again; it may need a working internet connection.",
                    fix: DoctorFix(
                        action: .reinstallAgent, label: "Try Again", target: agent.id, needsApproval: true,
                        approvalMessage: "Kip will download \(agent.name) again on your Mac."
                    )
                )
            }
        }
    }

    private static func networkCheck(_ network: DoctorInputs.Network) -> DoctorCheck {
        let title = "Private network"
        switch network {
        case .notUsed:
            return DoctorCheck(
                id: "network", title: title, status: .off, summary: "Not set up",
                explanation: "Only needed to reach your Mac from iPhone or iPad away from home."
            )
        case .starting:
            return DoctorCheck(id: "network", title: title, status: .working, summary: "Connecting\u{2026}")
        case .connected(let devicesCanReach):
            if devicesCanReach {
                return DoctorCheck(id: "network", title: title, status: .ok, summary: "Connected")
            }
            return DoctorCheck(
                id: "network", title: title, status: .notice, summary: "Your other devices can\u{2019}t reach this Mac",
                explanation: "This Mac is on the network, but Kip couldn\u{2019}t open the way in for your iPhone and iPad. Reconnecting usually fixes it.",
                fix: DoctorFix(action: .reconnectNetwork, label: "Reconnect", remote: false)
            )
        case .needsSignIn:
            return DoctorCheck(
                id: "network", title: title, status: .notice, summary: "Needs you to sign in",
                fix: DoctorFix(action: .signInNetwork, label: "Sign In")
            )
        case .needsApproval:
            return DoctorCheck(
                id: "network", title: title, status: .notice, summary: "Waiting to be let in",
                explanation: "Whoever runs your private network needs to approve this Mac."
            )
        case .failed:
            return DoctorCheck(
                id: "network", title: title, status: .problem, summary: "Couldn\u{2019}t connect",
                explanation: "Your iPhone and iPad can\u{2019}t reach this Mac away from home until it connects.",
                fix: DoctorFix(action: .reconnectNetwork, label: "Reconnect", remote: true)
            )
        }
    }

    private static func listed(_ names: [String]) -> String {
        let lower = names.map { $0.lowercased() }
        switch lower.count {
        case 0: return "its background services"
        case 1: return "its \(lower[0])"
        case 2: return "its \(lower[0]) and \(lower[1])"
        default: return "its " + lower.dropLast().joined(separator: ", ") + " and \(lower.last!)"
        }
    }
}

// MARK: - Diagnostics

/// The text people copy or save for a bug report. This is the one place the names of Kip's
/// helpers and their raw errors appear, and it never holds a secret: home folders, tokens and
/// keys are taken out before anything leaves the app.
public enum DoctorDiagnostics {
    public struct Section: Equatable, Sendable {
        public var title: String
        public var body: String

        public init(title: String, body: String) {
            self.title = title
            self.body = body
        }
    }

    public static func render(
        report: DoctorReport,
        sections: [Section],
        homeDirectory: String = NSHomeDirectory()
    ) -> String {
        var out = "Kip diagnostics\n"
        out += "Made: \(timestamp(report.checkedAt))\n\n"
        out += report.plainText + "\n"
        for section in sections {
            out += "\n== \(section.title) ==\n"
            out += section.body.hasSuffix("\n") ? section.body : section.body + "\n"
        }
        return redact(out, homeDirectory: homeDirectory)
    }

    /// Takes out home folders, bearer tokens, API keys, pairing links and other secrets.
    public static func redact(_ text: String, homeDirectory: String = NSHomeDirectory()) -> String {
        var out = text
        let home = homeDirectory.hasSuffix("/") ? String(homeDirectory.dropLast()) : homeDirectory
        if home.count > 1 {
            out = out.replacingOccurrences(of: home, with: "~")
        }
        for (pattern, template) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(out.startIndex..., in: out)
            out = regex.stringByReplacingMatches(in: out, options: [], range: range, withTemplate: template)
        }
        return out
    }

    /// Each pattern keeps what names the secret and hides the secret itself.
    private static let patterns: [(String, String)] = [
        // Authorization: Bearer <token>
        (#"(bearer\s+)[A-Za-z0-9._~+/=-]{6,}"#, "$1[hidden]"),
        // Well-known key shapes.
        (#"\b(sk|pk|rk)-[A-Za-z0-9_-]{8,}"#, "[hidden key]"),
        (#"\b(xai|gsk|csk|AIza)[-_]?[A-Za-z0-9_-]{12,}"#, "[hidden key]"),
        (#"\b(ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{12,}"#, "[hidden token]"),
        (#"\bgithub_pat_[A-Za-z0-9_]{12,}"#, "[hidden token]"),
        (#"\btskey-[A-Za-z0-9-]{8,}"#, "[hidden key]"),
        // token=…, "api_key": "…", password: …
        (#"((?:token|secret|password|passwd|api[_-]?key|access[_-]?key|auth|code)["']?\s*[:=]\s*["']?)[^\s"',&}]{4,}"#, "$1[hidden]"),
        // Pairing links carry a one-time code.
        (#"(kip://pair[^\s]*?[?&]code=)[^\s&]+"#, "$1[hidden]"),
    ]

    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}

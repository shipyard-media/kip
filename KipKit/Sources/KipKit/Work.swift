import Foundation

/// One thing the agent did while answering: read a file, ran a command, opened a page, or got
/// through a stage of a bigger job. Kip folds a reply's steps into one line above it ("Worked
/// for 40 seconds") that opens to show them (`WorkOutline`), instead of a line per step.
public struct WorkStep: Identifiable, Hashable, Sendable {
    public enum Role: Hashable, Sendable {
        /// Something it did with a tool.
        case tool
        /// A stage of a coding job.
        case stage(WorkStage)
        /// Text it wrote on the way, such as its plan. Never part of the reply.
        case note
        /// What the model shared of its thinking.
        case thought
    }

    /// The tool call's id, or a made-up one from an agent that doesn't send it.
    public var id: String
    public var run: String?
    public var tool: String
    /// What it was about, in a few words: a file's name, a site, a search.
    public var target: String?
    /// Whether it worked, once it's done.
    public var ok: Bool?
    public var finished: Bool
    /// The coding agent doing it ("Grok Build"), when the step hands a job to one.
    public var agent: String?
    public var role: Role = .tool
    /// The stage it's part of.
    public var parent: String?
    /// There are words to show when it's opened. They load then (`ChatStore.loadStepTexts`).
    public var hasText = false
    /// When it started.
    public var date: Date?

    public init(id: String, run: String?, tool: String, target: String? = nil, ok: Bool? = nil, finished: Bool = false, agent: String? = nil,
                role: Role = .tool, parent: String? = nil, hasText: Bool = false, date: Date? = nil) {
        self.role = role
        self.parent = parent
        self.hasText = hasText
        self.date = date
        self.agent = agent
        self.id = id
        self.run = run
        self.tool = tool
        self.target = target
        self.ok = ok
        self.finished = finished
    }

    /// A row of `work` in the agent's history: `{run, tc, tool, target?, ok?, ts}`.
    struct Line: Decodable {
        var run: String?
        var tc: String?
        var tool: String
        var target: String?
        var ok: Bool?

        func step(at index: Int) -> WorkStep {
            WorkStep(id: tc ?? "work-\(index)", run: run, tool: tool, target: target, ok: ok, finished: ok != nil)
        }
    }

    /// A row of `steps` in the agent's history, a `step` event, or a row of
    /// `/v1/runs/{id}/steps`, which adds `text`.
    struct Row: Decodable {
        var id: String
        var run: String?
        var kind: String
        var state: String?
        var tool: String?
        var target: String?
        var stage: String?
        var parent: String?
        var ok: Bool?
        var has_text: Bool?
        var agent_name: String?
        var ts: String?
        var text: String?

        /// Nil for a kind of step this Kip doesn't know.
        var step: WorkStep? {
            let role: Role
            switch kind {
            case "tool":
                guard let tool, !tool.isEmpty else { return nil }
                role = .tool
            case "stage":
                guard let stage = stage.flatMap(WorkStage.init(rawValue:)) else { return nil }
                role = .stage(stage)
            case "note": role = .note
            case "thought": role = .thought
            default: return nil
            }
            return WorkStep(id: id, run: run, tool: role == .tool ? tool ?? "" : "", target: target, ok: ok,
                            finished: state == "finished", agent: agent_name, role: role, parent: parent,
                            hasText: has_text ?? false, date: Timestamp.date(ts))
        }
    }

    public var kind: WorkKind { WorkKind(tool: tool) }

    /// What it's doing, for the line you see while Kip works. A command's own words only show
    /// when you open the steps.
    public var live: String {
        kind == .command ? ToolLabel.describe(tool) : present
    }

    /// While it runs: "Reading README.md", or "Reading a file" when there's nothing to name.
    public var present: String {
        switch role {
        case .stage(let stage): return stage.present
        case .thought: return String(localized: "Thinking")
        case .note: return String(localized: "Making notes")
        case .tool: break
        }
        if let agent, !agent.isEmpty { return ToolLabel.describe(tool, agent: agent) }
        guard let target, !target.isEmpty else { return ToolLabel.describe(tool) }
        switch kind {
        case .readFile, .webPage: return String(localized: "Reading \(target)")
        case .editFile: return String(localized: "Editing \(target)")
        case .search: return String(localized: "Searching for \u{201C}\(target)\u{201D}")
        case .webSearch: return String(localized: "Searching the web for \u{201C}\(target)\u{201D}")
        case .command: return String(localized: "Running \u{201C}\(target)\u{201D}")
        case .install: return String(localized: "Installing \(target)")
        case .website: return String(localized: "Using \(target)")
        default: return ToolLabel.describe(tool)
        }
    }

    /// Once it's done: "Read README.md", or "Read a file" when there's nothing to name.
    public var past: String {
        switch role {
        case .stage(let stage): return stage.past(ok: ok)
        case .thought: return String(localized: "Thought")
        case .note: return String(localized: "Notes")
        case .tool: break
        }
        if let target, !target.isEmpty, agent == nil {
            switch kind {
            case .readFile, .webPage: return String(localized: "Read \(target)")
            case .editFile: return String(localized: "Edited \(target)")
            case .search: return String(localized: "Searched for \u{201C}\(target)\u{201D}")
            case .webSearch: return String(localized: "Searched the web for \u{201C}\(target)\u{201D}")
            case .command: return String(localized: "Ran \u{201C}\(target)\u{201D}")
            case .install: return String(localized: "Installed \(target)")
            case .website: return String(localized: "Used \(target)")
            case .other: return "\(ToolLabel.describe(tool)): \(target)"
            default: break
            }
        }
        // "Using a tool" says less than its label does ("Checking your reminders").
        guard agent == nil, kind != .other, let words = kind.past(1) else {
            return ToolLabel.describe(tool, agent: agent)
        }
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// A stage of a coding job, in the words Kip uses for it.
public enum WorkStage: String, Hashable, Sendable, CaseIterable {
    case plan, code, verify, review, revise
    case reReview = "re_review"

    public var present: String {
        switch self {
        case .plan: return String(localized: "Planning")
        case .code: return String(localized: "Making the change")
        case .verify: return String(localized: "Checking that it works")
        case .review: return String(localized: "Looking it over")
        case .revise: return String(localized: "Fixing what that found")
        case .reReview: return String(localized: "Looking it over again")
        }
    }

    public func past(ok: Bool?) -> String {
        switch self {
        case .plan: return String(localized: "Planned it")
        case .code: return String(localized: "Made the change")
        case .verify:
            return ok == false ? String(localized: "Checked it, and it needed work") : String(localized: "Checked that it works")
        case .review: return String(localized: "Looked it over")
        case .revise: return String(localized: "Fixed what that found")
        case .reReview: return String(localized: "Looked it over again")
        }
    }

    public var symbol: String {
        switch self {
        case .plan: return "list.bullet"
        case .code, .revise: return "pencil"
        case .verify: return "checkmark.circle"
        case .review, .reReview: return "eye"
        }
    }
}

/// How long the agent took over one reply, and how it ended. From `runs` in a conversation's
/// history and the `run.time` event.
public struct RunTime: Hashable, Sendable, Decodable {
    public var run: String
    /// Who answered in place of the conversation's model ("Claude Code"), when somebody did.
    public var by: String?
    /// success, error, cancelled…
    public var state: String
    /// Working time in seconds, without the time it waited for your answer.
    public var seconds: Double?
    /// Why it ended without an answer, when it failed (kip#218).
    public var error: String?
    /// It ended before its work was done, and why.
    public var earlyStop: EarlyStop?
    /// Today's usage limit, when that's why.
    public var limit: UsageLimitHit?

    public var wasStopped: Bool { state == "cancelled" }

    public init(run: String, state: String, seconds: Double? = nil, error: String? = nil,
                earlyStop: EarlyStop? = nil, limit: UsageLimitHit? = nil) {
        self.run = run
        self.state = state
        self.seconds = seconds
        self.error = error
        self.earlyStop = earlyStop
        self.limit = limit
    }

    enum CodingKeys: String, CodingKey {
        case run, state, ms, error, limit
        case waited = "waited_ms"
        case earlyStop = "early_stop"
        case by
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        run = try c.decode(String.self, forKey: .run)
        by = (try? c.decodeIfPresent(String.self, forKey: .by)).flatMap { $0.isEmpty ? nil : $0 }
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? ""
        let waited = try c.decodeIfPresent(Double.self, forKey: .waited) ?? 0
        seconds = try c.decodeIfPresent(Double.self, forKey: .ms).map { max(0, $0 - waited) / 1000 }
        error = (try? c.decodeIfPresent(String.self, forKey: .error))?.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        earlyStop = try? c.decodeIfPresent(EarlyStop.self, forKey: .earlyStop)
        limit = try? c.decodeIfPresent(UsageLimitHit.self, forKey: .limit)
    }
}

/// What kind of step it was, for counting and for its symbol.
public enum WorkKind: Hashable, Sendable, CaseIterable {
    case readFile, photo, editFile, search, webSearch, command, install, webPage, website, memoryRead, memoryWrite, project, show, skill, skillUse, skillWrite, skillDelete, ask, other

    public init(tool: String) {
        let name = tool.lowercased()
        let verb = name.components(separatedBy: ".").last?.components(separatedBy: "__").last ?? name
        // Contacts, Notes, Reminders and texts aren't files: they read as what they do (ToolLabel).
        // Neither is anything in an online service.
        if AppleConnectionAsk.isAppleTool(name) || Connector.service(ofTool: name) != nil {
            self = .other
            return
        }
        if let skill = ToolLabel.skillAction(name) {
            switch skill {
            case .save: self = .skillWrite
            case .delete: self = .skillDelete
            case .lookUp: self = .skill
            case .use: self = .skillUse
            case .page: self = .show
            }
            return
        }
        if name.hasPrefix("memory") || name.contains("musterbook") || verb.hasPrefix("memory") {
            let saves = ["write", "append", "save", "forget"].contains { verb.contains($0) }
            self = saves ? .memoryWrite : .memoryRead
            return
        }
        if ToolLabel.isPhoto(name) { self = .photo; return }
        if name == "user.show" || name == "user.send_file" || name == "preview.check"
            || name == "user.show_cart" || name == "user__show_cart" { self = .show; return }
        // Kip's own browser: a page it opens or reads, or a site it uses.
        if verb.hasPrefix("browser_") || name.hasPrefix("browser__") {
            let action = verb.hasPrefix("browser_") ? String(verb.dropFirst("browser_".count)) : verb
            self = ["click", "type", "select"].contains(action) ? .website : .webPage
            return
        }
        // A store's own catalog and cart.
        if verb.hasPrefix("shop_") || name.hasPrefix("shop__") { self = .website; return }
        if name.hasPrefix("user.") { self = .ask; return }
        if verb.contains("fetch") || verb.contains("browse") || name == "web.get" { self = .webPage; return }
        if name == "web.search" { self = .webSearch; return }
        if name.hasPrefix("web.") { self = .website; return }
        switch verb {
        case "read", "cat", "view", "open": self = .readFile
        case "write", "edit", "patch", "apply_patch", "create": self = .editFile
        case "glob", "grep", "search", "find", "ls", "list": self = .search
        case "exec", "shell", "bash", "command", "sh": self = .command
        case "install": self = .install
        case "run": self = .project
        default: self = .other
        }
    }

    /// An SF Symbol for a step of this kind.
    public var symbol: String {
        switch self {
        case .readFile: return "doc.text"
        case .photo: return "photo"
        case .editFile: return "pencil"
        case .search, .webSearch: return "magnifyingglass"
        case .command: return "apple.terminal"
        case .install: return "shippingbox"
        case .webPage, .website: return "globe"
        case .memoryRead, .memoryWrite: return "brain"
        case .project: return "hammer"
        case .show: return "eye"
        case .skill, .skillUse, .skillWrite, .skillDelete: return "book"
        case .ask: return "bubble.left"
        case .other: return "wrench.and.screwdriver"
        }
    }

    /// "read 3 files": what steps of this kind come to, in the past tense, for a summary.
    func past(_ count: Int) -> String? {
        switch self {
        case .readFile: return count == 1 ? String(localized: "read a file") : String(localized: "read \(count) files")
        case .photo: return String(localized: "looked at a photo again")
        case .editFile: return count == 1 ? String(localized: "edited a file") : String(localized: "edited \(count) files")
        case .search: return String(localized: "searched your files")
        case .webSearch: return String(localized: "searched the web")
        case .command: return count == 1 ? String(localized: "ran a command") : String(localized: "ran \(count) commands")
        case .install: return String(localized: "installed software")
        case .webPage: return count == 1 ? String(localized: "read a web page") : String(localized: "read \(count) web pages")
        case .website: return count == 1 ? String(localized: "used a website") : String(localized: "used \(count) websites")
        case .memoryRead: return String(localized: "checked its memory")
        case .memoryWrite: return String(localized: "saved to its memory")
        case .project: return String(localized: "worked on your project")
        case .skill: return String(localized: "looked up a skill")
        case .skillUse: return count == 1 ? String(localized: "used a skill") : String(localized: "used \(count) skills")
        case .skillWrite: return count == 1 ? String(localized: "saved a skill") : String(localized: "saved \(count) skills")
        case .skillDelete: return count == 1 ? String(localized: "deleted a skill") : String(localized: "deleted \(count) skills")
        case .other: return count == 1 ? String(localized: "used a tool") : String(localized: "used \(count) tools")
        // Shown on their own: what it made, and what it asked you.
        case .show, .ask: return nil
        }
    }
}

public enum WorkSummary {
    /// "Read 4 files and ran a command": the steps of one reply, by kind, in the order the
    /// agent first did each kind. Nil when there's nothing to say.
    public static func text(for steps: [WorkStep], locale: Locale = .current) -> String? {
        var order: [WorkKind] = []
        var counts: [WorkKind: Int] = [:]
        for step in steps where step.role == .tool {
            let kind = step.kind
            if counts[kind] == nil { order.append(kind) }
            counts[kind, default: 0] += 1
        }
        let parts = order.compactMap { $0.past(counts[$0] ?? 0) }
        guard !parts.isEmpty else { return nil }
        let formatter = ListFormatter()
        formatter.locale = locale
        let joined = formatter.string(from: parts) ?? parts.joined(separator: ", ")
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }

    /// "1 step didn't work", or nil when everything did.
    public static func failures(in steps: [WorkStep]) -> String? {
        let failed = steps.filter { $0.role == .tool && $0.ok == false }.count
        guard failed > 0 else { return nil }
        return failed == 1 ? String(localized: "1 step didn\u{2019}t work") : String(localized: "\(failed) steps didn\u{2019}t work")
    }

    /// Plain-English live status text for the working indicator.
    public static func liveStatus(
        isCancelling: Bool,
        currentStep: WorkStep?,
        activity: String?,
        activityAgent: String?
    ) -> String {
        if isCancelling {
            return String(localized: "Stopping\u{2026}")
        }
        if let step = currentStep {
            return step.live
        }
        if let tool = activity {
            return ToolLabel.describe(tool, agent: activityAgent)
        }
        return String(localized: "Kip is on it")
    }
}

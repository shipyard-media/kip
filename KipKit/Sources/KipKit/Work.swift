import Foundation

/// One thing the agent did while answering: read a file, ran a command, opened a page.
/// Kip folds a reply's steps into one line above it ("Read 4 files and ran a command") that
/// opens to show them, instead of a line per step.
public struct WorkStep: Identifiable, Hashable, Sendable {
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

    public init(id: String, run: String?, tool: String, target: String? = nil, ok: Bool? = nil, finished: Bool = false, agent: String? = nil) {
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

    public var kind: WorkKind { WorkKind(tool: tool) }

    /// While it runs: "Reading README.md", or "Reading a file" when there's nothing to name.
    public var present: String {
        if let agent, !agent.isEmpty { return ToolLabel.describe(tool, agent: agent) }
        guard let target, !target.isEmpty else { return ToolLabel.describe(tool) }
        switch kind {
        case .readFile, .webPage: return String(localized: "Reading \(target)")
        case .editFile: return String(localized: "Editing \(target)")
        case .search: return String(localized: "Searching for \u{201C}\(target)\u{201D}")
        case .command: return String(localized: "Running \u{201C}\(target)\u{201D}")
        case .install: return String(localized: "Installing \(target)")
        case .website: return String(localized: "Using \(target)")
        default: return ToolLabel.describe(tool)
        }
    }
}

/// What kind of step it was, for counting and for its symbol.
public enum WorkKind: Hashable, Sendable, CaseIterable {
    case readFile, editFile, search, command, install, webPage, website, memoryRead, memoryWrite, project, show, skill, skillWrite, skillDelete, ask, other

    public init(tool: String) {
        let name = tool.lowercased()
        let verb = name.components(separatedBy: ".").last?.components(separatedBy: "__").last ?? name
        // Contacts, Notes and Reminders aren't files: they read as what they do (ToolLabel).
        if AppleConnectionAsk.isAppleTool(name) {
            self = .other
            return
        }
        if let skill = ToolLabel.skillAction(name) {
            switch skill {
            case .save: self = .skillWrite
            case .delete: self = .skillDelete
            case .lookUp: self = .skill
            }
            return
        }
        if name.hasPrefix("memory") || name.contains("musterbook") || verb.hasPrefix("memory") {
            let saves = ["write", "append", "save", "forget"].contains { verb.contains($0) }
            self = saves ? .memoryWrite : .memoryRead
            return
        }
        if name == "user.show" || name == "user.send_file" || name == "preview.check"
            || name == "user.show_cart" || name == "user__show_cart" { self = .show; return }
        // Kip's own browser: a page it opens or reads, or a site it uses.
        if verb.hasPrefix("browser_") || name.hasPrefix("browser__") {
            let action = verb.hasPrefix("browser_") ? String(verb.dropFirst("browser_".count)) : verb
            self = ["click", "type", "select"].contains(action) ? .website : .webPage
            return
        }
        if name.hasPrefix("user.") { self = .ask; return }
        if verb.contains("fetch") || verb.contains("browse") || name == "web.get" { self = .webPage; return }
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
        case .editFile: return "pencil"
        case .search: return "magnifyingglass"
        case .command: return "apple.terminal"
        case .install: return "shippingbox"
        case .webPage, .website: return "globe"
        case .memoryRead, .memoryWrite: return "brain"
        case .project: return "hammer"
        case .show: return "eye"
        case .skill, .skillWrite, .skillDelete: return "book"
        case .ask: return "bubble.left"
        case .other: return "wrench.and.screwdriver"
        }
    }

    /// "read 3 files": what steps of this kind come to, in the past tense, for a summary.
    func past(_ count: Int) -> String? {
        switch self {
        case .readFile: return count == 1 ? String(localized: "read a file") : String(localized: "read \(count) files")
        case .editFile: return count == 1 ? String(localized: "edited a file") : String(localized: "edited \(count) files")
        case .search: return String(localized: "searched your files")
        case .command: return count == 1 ? String(localized: "ran a command") : String(localized: "ran \(count) commands")
        case .install: return String(localized: "installed software")
        case .webPage: return count == 1 ? String(localized: "read a web page") : String(localized: "read \(count) web pages")
        case .website: return count == 1 ? String(localized: "used a website") : String(localized: "used \(count) websites")
        case .memoryRead: return String(localized: "checked its memory")
        case .memoryWrite: return String(localized: "saved to its memory")
        case .project: return String(localized: "worked on your project")
        case .skill: return String(localized: "looked up a skill")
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
        for step in steps {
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
        let failed = steps.filter { $0.ok == false }.count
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
            return step.present
        }
        if let tool = activity {
            return ToolLabel.describe(tool, agent: activityAgent)
        }
        return String(localized: "Kip is on it")
    }
}

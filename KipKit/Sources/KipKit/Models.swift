import Foundation

/// `GET /v1/health`.
public struct AgentHealth: Decodable, Hashable, Sendable {
    public var name: String
    public var version: String?
    public var apiVersion: Int?
    public var capabilities: [String]

    enum CodingKeys: String, CodingKey {
        case name, version, capabilities
        case apiVersion = "api_version"
    }

    public init(name: String, version: String?, apiVersion: Int?, capabilities: [String]) {
        self.name = name
        self.version = version
        self.apiVersion = apiVersion
        self.capabilities = capabilities
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        version = try c.decodeIfPresent(String.self, forKey: .version)
        apiVersion = try c.decodeIfPresent(Int.self, forKey: .apiVersion)
        capabilities = try c.decodeIfPresent([String].self, forKey: .capabilities) ?? []
    }

    /// "planloop 0.1.0"
    public var displayName: String {
        [name, version].compactMap { $0 }.joined(separator: " ")
    }
}

/// One row of `GET /v1/conversations`. The title is the first thing you said, on one line.
public struct ConversationSummary: Decodable, Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String?
    public var runs: Int
    public var lastRun: String?
    public var updated: Date?
    public var activeRun: String?

    enum CodingKeys: String, CodingKey {
        case id, title, runs, updated
        case lastRun = "last_run"
        case activeRun = "active_run"
    }

    public init(id: String, title: String?, runs: Int = 0, lastRun: String? = nil, updated: Date? = nil, activeRun: String? = nil) {
        self.id = id
        self.title = title
        self.runs = runs
        self.lastRun = lastRun
        self.updated = updated
        self.activeRun = activeRun
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        runs = try c.decodeIfPresent(Int.self, forKey: .runs) ?? 0
        lastRun = try c.decodeIfPresent(String.self, forKey: .lastRun)
        updated = Timestamp.date(try c.decodeIfPresent(String.self, forKey: .updated))
        activeRun = try c.decodeIfPresent(String.self, forKey: .activeRun)
    }
}

/// A message in a conversation, as Kip shows it.
public struct ChatMessage: Identifiable, Hashable, Sendable {
    public enum Role: String, Sendable, Decodable {
        case user, assistant
    }

    public enum Status: Hashable, Sendable {
        /// Saved in the agent's trace.
        case sent
        /// Yours, posted, not yet confirmed.
        case sending
        /// Yours, and the agent refused it.
        case failed(String)
        /// The agent's reply, still arriving.
        case streaming
    }

    public var id: String
    public var role: Role
    public var text: String
    public var run: String?
    public var date: Date?
    public var status: Status

    public init(id: String, role: Role, text: String, run: String? = nil, date: Date? = nil, status: Status = .sent) {
        self.id = id
        self.role = role
        self.text = text
        self.run = run
        self.date = date
        self.status = status
    }
}

/// `GET /v1/conversations/{id}/messages`.
public struct ConversationHistory: Decodable, Sendable {
    public var id: String
    public var messages: [ChatMessage]
    public var activeRun: String?

    struct Line: Decodable {
        var seq: Int
        var ts: String?
        var run: String?
        var role: ChatMessage.Role
        var content: String
    }

    enum CodingKeys: String, CodingKey {
        case id, messages
        case activeRun = "active_run"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        let conv = id
        messages = try c.decode([Line].self, forKey: .messages).map {
            ChatMessage(id: "\(conv)#\($0.seq)", role: $0.role, text: $0.content, run: $0.run, date: Timestamp.date($0.ts))
        }
        activeRun = try c.decodeIfPresent(String.self, forKey: .activeRun)
    }
}

/// A run record (`GET /v1/runs/{id}` and the `run` event).
public struct RunInfo: Decodable, Hashable, Sendable {
    public var id: String
    public var conv: String
    public var state: String
    public var alias: String?
    public var error: String?

    public init(id: String, conv: String, state: String, alias: String? = nil, error: String? = nil) {
        self.id = id
        self.conv = conv
        self.state = state
        self.alias = alias
        self.error = error
    }

    public var isRunning: Bool { state == "running" }
}

/// Something waiting for you: a tool call planloop asks about, a question the agent put to
/// you, or a sandbox request from exeat (forwarded by planloop).
public struct Approval: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case tool, question, sandbox
    }

    public var id: String
    public var kind: Kind
    /// What it is about: the tool's own label, the question, or exeat's label.
    public var title: String
    /// The tool name (`shell.exec`), when there is one.
    public var tool: String?
    /// The arguments or exeat's detail, ready to show.
    public var detail: String?
    public var conv: String?
    public var run: String?
    public var created: Date?
    public var state: String
    public var timeoutSecs: Int?

    public init(id: String, kind: Kind, title: String, tool: String? = nil, detail: String? = nil, conv: String? = nil, run: String? = nil, created: Date? = nil, state: String = "pending", timeoutSecs: Int? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.tool = tool
        self.detail = detail
        self.conv = conv
        self.run = run
        self.created = created
        self.state = state
        self.timeoutSecs = timeoutSecs
    }

    public var isPending: Bool { state == "pending" }

    /// When planloop gives up waiting (it refuses then).
    public var expires: Date? {
        guard let created, let timeoutSecs else { return nil }
        return created.addingTimeInterval(TimeInterval(timeoutSecs))
    }
}

/// planloop's own record: `{id, kind: "tool"|"question", tool, label, args?, question?, conv,
/// run, created, state, timeout_secs}`.
struct PlanloopApproval: Decodable {
    var id: String
    var kind: String?
    var tool: String?
    var label: String?
    var question: String?
    var args: JSONValue?
    var conv: String?
    var run: String?
    var created: String?
    var state: String?
    var timeout_secs: Int?

    var approval: Approval {
        let isQuestion = kind == "question"
        var detail = args.map(\.summary)
        if detail == "" || detail == "null" { detail = nil }
        return Approval(
            id: id,
            kind: isQuestion ? .question : .tool,
            title: isQuestion ? (question ?? label ?? id) : Self.plainTitle(label: label, tool: tool) ?? id,
            tool: isQuestion ? nil : tool,
            detail: isQuestion ? nil : detail,
            conv: conv,
            run: run,
            created: Timestamp.date(created),
            state: state ?? "pending",
            timeoutSecs: timeout_secs
        )
    }
}

extension PlanloopApproval {
    /// The agent labels a tool call `exeat.read: README.md`. Kip shows what it's about
    /// ("README.md") and words the tool itself (`ToolLabel`), so a tool's own name never shows.
    static func plainTitle(label: String?, tool: String?) -> String? {
        guard let tool, !tool.isEmpty else { return label }
        guard var text = label?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return ToolLabel.describe(tool)
        }
        for prefix in ["\(tool): ", "\(tool):", "\(tool) "] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        return text.isEmpty || text == tool ? ToolLabel.describe(tool) : text
    }
}

/// exeat's record, as planloop forwards it: `{id, label, detail, state, created, host?, ...}`.
struct ExeatApproval: Decodable {
    var id: String
    var label: String?
    var detail: String?
    var state: String?
    var created: String?
    var host: String?
    var expires: String?

    var approval: Approval {
        let created = Timestamp.date(created)
        var timeout: Int?
        if let created, let end = Timestamp.date(expires) {
            timeout = max(0, Int(end.timeIntervalSince(created)))
        }
        return Approval(
            id: id,
            kind: .sandbox,
            title: label ?? host ?? id,
            detail: detail,
            created: created,
            state: state ?? "pending",
            timeoutSecs: timeout
        )
    }
}

/// An approval on `/v1/events`. planloop sends its own approvals (`tc_` ids, with `kind`)
/// and forwards exeat's (`ap_` ids, with `detail` and `host`) as exeat wrote them; for those,
/// the event's own `conv` and `run` say which conversation is waiting.
struct EventApproval: Decodable {
    var id: String
    var kind: String?
    var tool: String?
    var label: String?
    var question: String?
    var args: JSONValue?
    var conv: String?
    var run: String?
    var created: String?
    var state: String?
    var timeout_secs: Int?
    var detail: String?
    var host: String?
    var expires: String?

    var isExeat: Bool { id.hasPrefix("ap_") }

    func approval(conv eventConv: String?, run eventRun: String?) -> Approval {
        var a: Approval
        if isExeat {
            a = ExeatApproval(id: id, label: label, detail: detail, state: state, created: created, host: host, expires: expires).approval
        } else {
            a = PlanloopApproval(id: id, kind: kind, tool: tool, label: label, question: question, args: args, conv: conv, run: run, created: created, state: state, timeout_secs: timeout_secs).approval
        }
        if a.conv == nil { a.conv = eventConv }
        if a.run == nil { a.run = eventRun }
        return a
    }
}

/// `GET /v1/approvals`: `{approvals: [planloop's], exeat?: [exeat's], exeat_error?}`.
struct ApprovalList: Decodable {
    var approvals: [PlanloopApproval]
    var exeat: [ExeatApproval]?

    var all: [Approval] {
        approvals.map(\.approval) + (exeat ?? []).map(\.approval)
    }
}

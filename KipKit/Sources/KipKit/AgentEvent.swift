import Foundation

/// What planloopd's `/v1/events` stream says, the parts Kip uses.
public enum AgentEvent: Sendable, Equatable {
    /// A run started, changed state or ended.
    case run(RunInfo)
    /// Part of the agent's reply (`delta`), or the whole of it once the turn ends (`content`).
    case message(conv: String, run: String, delta: String?, content: String?)
    /// A tool started or finished.
    case tool(conv: String?, run: String?, tool: String, state: String, ok: Bool?, summary: String?)
    /// Something waiting for you, or an update to it (approved, denied, expired).
    case approval(Approval)
    /// The agent sent you a note mid-run.
    case notify(conv: String?, run: String?, message: String)
    /// The stream dropped events; reload what is on screen.
    case lagged(Int)
    /// The agent offers to move a conversation to another model; Kip shows Switch.
    case modelOffer(ModelOffer)
    /// A conversation's model changed, on this device or another. nil: it follows the default.
    case conversationModel(conv: String, alias: String?)
    /// The app-wide default model changed, on this device or another.
    case defaultModel(String)

    struct Raw: Decodable {
        var type: String
        var conv: String?
        var run: AnyRun?
        var role: String?
        var delta: String?
        var content: String?
        var tool: String?
        var state: String?
        var ok: Bool?
        var summary: String?
        var approval: EventApproval?
        var message: String?
        var missed: Int?
        var tc: String?
        var alias: String?
        var name: String?
        var `default`: String?
    }

    /// `run` is a run id string on most events and the whole run record on `run` events.
    enum AnyRun: Decodable {
        case id(String)
        case record(RunInfo)

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) {
                self = .id(s)
            } else {
                self = .record(try c.decode(RunInfo.self))
            }
        }

        var id: String? {
            switch self {
            case .id(let s): return s
            case .record(let r): return r.id
            }
        }
    }

    /// Decodes one event's JSON. Unknown event types come back nil, so a newer planloop
    /// doesn't break an older Kip.
    public static func decode(_ data: String) -> AgentEvent? {
        guard let raw = try? JSONDecoder().decode(Raw.self, from: Data(data.utf8)) else { return nil }
        switch raw.type {
        case "run":
            guard case .record(let r)? = raw.run else { return nil }
            return .run(r)
        case "message":
            guard let conv = raw.conv, let run = raw.run?.id, raw.role ?? "assistant" == "assistant" else { return nil }
            return .message(conv: conv, run: run, delta: raw.delta, content: raw.content)
        case "tool":
            guard let tool = raw.tool else { return nil }
            return .tool(conv: raw.conv, run: raw.run?.id, tool: tool, state: raw.state ?? "", ok: raw.ok, summary: raw.summary)
        case "approval":
            guard let a = raw.approval else { return nil }
            return .approval(a.approval(conv: raw.conv, run: raw.run?.id))
        case "notify":
            guard let m = raw.message else { return nil }
            return .notify(conv: raw.conv, run: raw.run?.id, message: m)
        case "lagged":
            return .lagged(raw.missed ?? 0)
        case "model.offer":
            guard let conv = raw.conv, let alias = raw.alias else { return nil }
            return .modelOffer(ModelOffer(conv: conv, run: raw.run?.id, id: raw.tc ?? "\(conv)-\(alias)",
                                          alias: alias, name: raw.name ?? alias))
        case "conversation.model":
            guard let conv = raw.conv else { return nil }
            return .conversationModel(conv: conv, alias: raw.alias)
        case "models.default":
            guard let d = raw.default else { return nil }
            return .defaultModel(d)
        default:
            return nil
        }
    }
}

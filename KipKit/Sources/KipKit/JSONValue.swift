import Foundation

/// Any JSON value, for the parts of planloop's records Kip only shows (a tool call's arguments).
public enum JSONValue: Hashable, Sendable, Decodable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? c.decode(Double.self) {
            self = .number(n)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([JSONValue].self) {
            self = .array(a)
        } else {
            self = .object(try c.decode([String: JSONValue].self))
        }
    }

    /// A short, readable rendering: strings bare, everything else as compact JSON with
    /// sorted keys.
    public var summary: String {
        switch self {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let n):
            return n.rounded() == n && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        case .string(let s): return s
        case .array(let a): return "[" + a.map(\.quoted).joined(separator: ", ") + "]"
        case .object(let o):
            return o.keys.sorted().map { "\($0): \(o[$0]!.quoted)" }.joined(separator: "\n")
        }
    }

    private var quoted: String {
        if case .string(let s) = self { return "\"\(s)\"" }
        if case .object(let o) = self {
            return "{" + o.keys.sorted().map { "\($0): \(o[$0]!.quoted)" }.joined(separator: ", ") + "}"
        }
        return summary
    }
}

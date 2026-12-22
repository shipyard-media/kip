import Foundation

/// One tool a small MCP server offers: its name, what it does in the model's words, its
/// arguments as JSON Schema, and whether it only reads.
public struct MCPTool: Hashable, Sendable {
    public var name: String
    public var description: String
    public var inputSchema: JSONValue
    public var readOnly: Bool

    public init(name: String, description: String, inputSchema: JSONValue, readOnly: Bool) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
        self.readOnly = readOnly
    }

    /// As `tools/list` sends it. A read says so (`readOnlyHint`); anything else is a change.
    var listed: JSONValue {
        .object([
            "name": .string(name),
            "description": .string(description),
            "inputSchema": inputSchema,
            "annotations": .object([
                "readOnlyHint": .bool(readOnly),
                "destructiveHint": .bool(!readOnly && name.contains("delete")),
                "openWorldHint": .bool(false),
            ]),
        ])
    }
}

/// Why a tool call didn't do anything, in words the model can pass on.
public struct MCPToolFailure: Error, Equatable, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
}

/// What a server needs to answer calls: its tools, a note for the model, and the calls.
public protocol MCPToolProvider {
    var serverName: String { get }
    var instructions: String { get }
    var tools: [MCPTool] { get }
    /// Runs one tool. The result is shown to the model as JSON text.
    func call(_ name: String, arguments: [String: JSONValue]) throws -> JSONValue
}

/// A Model Context Protocol server over stdio, one JSON-RPC message per line: `initialize`,
/// `tools/list`, `tools/call` and `ping`. It handles one line at a time and never runs a tool
/// it doesn't list.
public struct MCPLineServer {
    public static let protocolVersion = "2025-06-18"
    /// Text results longer than this are cut, so one big note can't flood a conversation.
    public static let maxResultCharacters = 60_000

    let provider: any MCPToolProvider
    let version: String

    public init(provider: any MCPToolProvider, version: String = "1") {
        self.provider = provider
        self.version = version
    }

    /// The reply to one line, or nil when there's none to send (a notification, a blank line).
    public func handle(line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let message = try? JSONDecoder().decode(JSONValue.self, from: Data(trimmed.utf8)),
              case .object(let fields) = message
        else {
            return Self.error(id: .null, code: -32700, message: "Parse error")
        }
        let id = fields["id"]
        guard let method = fields["method"]?.stringValue else {
            // A response or something else this server never asked for.
            return id == nil ? nil : Self.error(id: id ?? .null, code: -32600, message: "Invalid request")
        }
        // Notifications get no reply.
        guard let id else { return nil }
        let params = fields["params"]?.objectValue ?? [:]
        switch method {
        case "initialize":
            return Self.result(id: id, .object([
                "protocolVersion": .string(Self.protocolVersion),
                "capabilities": .object(["tools": .object([:])]),
                "serverInfo": .object(["name": .string("kip-\(provider.serverName)"), "version": .string(version)]),
                "instructions": .string(provider.instructions),
            ]))
        case "ping":
            return Self.result(id: id, .object([:]))
        case "tools/list":
            return Self.result(id: id, .object(["tools": .array(provider.tools.map(\.listed))]))
        case "tools/call":
            guard let name = params["name"]?.stringValue, provider.tools.contains(where: { $0.name == name }) else {
                return Self.error(id: id, code: -32602, message: "Unknown tool")
            }
            let arguments = params["arguments"]?.objectValue ?? [:]
            do {
                let value = try provider.call(name, arguments: arguments)
                return Self.result(id: id, Self.toolResult(text: value.jsonText, isError: false))
            } catch let failure as MCPToolFailure {
                return Self.result(id: id, Self.toolResult(text: failure.message, isError: true))
            } catch {
                return Self.result(id: id, Self.toolResult(text: "That didn't work: \(error.localizedDescription)", isError: true))
            }
        default:
            return Self.error(id: id, code: -32601, message: "Method not found")
        }
    }

    /// Reads lines from `input` and writes replies to `output` until the input ends.
    public func run(readLine: () -> String?, write: (String) -> Void) {
        while let line = readLine() {
            if let reply = handle(line: line) {
                write(reply)
            }
        }
    }

    static func toolResult(text: String, isError: Bool) -> JSONValue {
        var text = text
        if text.count > maxResultCharacters {
            text = String(text.prefix(maxResultCharacters)) + "\n[cut: the rest was too long to show]"
        }
        return .object([
            "content": .array([.object(["type": .string("text"), "text": .string(text)])]),
            "isError": .bool(isError),
        ])
    }

    static func result(id: JSONValue, _ result: JSONValue) -> String {
        JSONValue.object(["jsonrpc": .string("2.0"), "id": id, "result": result]).jsonText
    }

    static func error(id: JSONValue, code: Int, message: String) -> String {
        JSONValue.object([
            "jsonrpc": .string("2.0"),
            "id": id,
            "error": .object(["code": .number(Double(code)), "message": .string(message)]),
        ]).jsonText
    }
}

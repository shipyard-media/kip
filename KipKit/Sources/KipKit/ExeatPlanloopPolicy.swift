import Foundation

// MARK: - Sandbox policy for the local agent

/// Makes sure the sandbox (exeat) that Kip starts itself loads a policy the local agent
/// (planloopd) can use.
///
/// Without --policy, the sandbox daemon loads <state>/policies/claude.yaml, the stock policy
/// that exeat init writes. Shipped exeat policies never list clients, so every frontier model
/// call from planloopd is refused with 403 client_not_allowed. Older or hand-edited policies
/// can also lack the tools sandbox agent that planloopd's agent tools run in.
///
/// Rules:
/// - The person's own claude.yaml is never modified.
/// - When claude.yaml already covers the planloopd client (a clients.planloopd entry, or its
///   legacy alias clients.skipperd) and defines the tools agent, the daemon starts with --policy
///   pointing at claude.yaml, the same policy as before.
/// - Otherwise Kip keeps a separate <state>/policies/planloop.yaml: a copy of claude.yaml
///   (or of the stock policy when there is none) with only the missing pieces added. An existing
///   planloop.yaml is never overwritten, so edits to it are kept.
/// - A generated planloop.yaml is checked (structurally, and with the sandbox's own
///   policy check when its binary is known) before it is linked into place, so a malformed
///   file is never left where every later launch would load it.
/// - If claude.yaml exists but cannot be read as UTF-8 text, Kip fails closed: it writes nothing
///   and passes no --policy.
public enum ExeatPlanloopPolicy {
    /// Name of the policy file Kip writes beside the person's own policies.
    public static let managedPolicyFileName = "planloop.yaml"
    /// The policy the sandbox daemon loads by default.
    public static let defaultPolicyFileName = "claude.yaml"
    /// First line of a policy file written by Kip.
    public static let managedHeader = "# Written by Kip: the sandbox policy for the local agent (planloopd)."
    /// The legacy name exeat still accepts for the planloopd client.
    public static let legacyClientAlias = "skipperd"

    /// Checks a candidate policy file. Returns true when the sandbox accepts it.
    public typealias PolicyValidator = @Sendable (_ candidate: URL) -> Bool

    public static func policiesDirectory(stateDir: URL) -> URL {
        stateDir.appendingPathComponent("policies", isDirectory: true)
    }

    public static func defaultPolicyURL(stateDir: URL) -> URL {
        policiesDirectory(stateDir: stateDir).appendingPathComponent(defaultPolicyFileName, isDirectory: false)
    }

    public static func managedPolicyURL(stateDir: URL) -> URL {
        policiesDirectory(stateDir: stateDir).appendingPathComponent(managedPolicyFileName, isDirectory: false)
    }

    /// Chooses (and if needed writes) the policy file for a sandbox Kip is about to start.
    /// - Parameter validator: optional check run on a generated candidate before it is linked
    ///   into place, and on an existing planloop.yaml before it is passed. When it fails, the
    ///   candidate is discarded and nil is returned, so no --policy is passed.
    /// Returns the file to pass with --policy, or nil to keep the sandbox's own default.
    @discardableResult
    public static func preparePolicy(
        stateDir: URL,
        fileManager: FileManager = .default,
        validator: PolicyValidator? = nil
    ) -> URL? {
        let defaultURL = defaultPolicyURL(stateDir: stateDir)
        let managedURL = managedPolicyURL(stateDir: stateDir)

        var defaultText: String?
        if fileManager.fileExists(atPath: defaultURL.path) {
            guard let data = try? Data(contentsOf: defaultURL),
                  let text = String(data: data, encoding: .utf8) else {
                // Exists but unreadable or not UTF-8: never replace it with the stock policy.
                return nil
            }
            defaultText = text
        }
        if let defaultText, isPlanloopReady(defaultText) {
            return defaultURL
        }

        if fileManager.fileExists(atPath: managedURL.path) {
            // Keep whatever is there, including the person's edits, but never hand the daemon
            // a file the sandbox rejects.
            if let validator, !validator(managedURL) {
                return nil
            }
            return managedURL
        }

        let base = defaultText ?? stockClaudePolicy
        guard let ready = makePlanloopReady(base) else { return nil }
        let basis = defaultText == nil ? "the policy the sandbox ships" : "policies/\(defaultPolicyFileName)"
        let newline = ready.contains("\r\n") ? "\r\n" : "\n"
        let text = managedHeader + newline
            + "# Based on \(basis), which is left unchanged." + newline
            + Self.removingClaudeSubscription(ready)
        guard isPlanloopReady(text), structurallySound(text) else { return nil }

        let policies = policiesDirectory(stateDir: stateDir)
        do {
            try fileManager.createDirectory(
                at: policies,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            // Write to a private temp file, validate it, then link it into place only if still
            // absent, so an existing file is never overwritten.
            let temp = policies.appendingPathComponent(".planloop.yaml.\(UUID().uuidString)", isDirectory: false)
            try Data(text.utf8).write(to: temp, options: [.atomic])
            try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
            defer { try? fileManager.removeItem(at: temp) }
            if let validator, !validator(temp) {
                return nil
            }
            do {
                try fileManager.linkItem(at: temp, to: managedURL)
            } catch {
                guard fileManager.fileExists(atPath: managedURL.path) else { return nil }
            }
            return managedURL
        } catch {
            return nil
        }
    }

    #if os(macOS)
    /// Runs the sandbox's own policy check on a file: exeat policy check --policy <file>.
    public static func exeatPolicyValidator(executable: URL, timeout: TimeInterval = 10) -> PolicyValidator {
        { candidate in
            let process = Process()
            process.executableURL = executable
            process.arguments = ["policy", "check", "--policy", candidate.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                return false
            }
            let deadline = Date().addingTimeInterval(timeout)
            while process.isRunning && Date() < deadline {
                usleep(20_000)
            }
            if process.isRunning {
                process.terminate()
                return false
            }
            return process.terminationStatus == 0
        }
    }
    #endif

    // MARK: Inspection

    /// True when the policy covers the planloopd egress client and defines the tools agent.
    public static func isPlanloopReady(_ yaml: String) -> Bool {
        hasPlanloopdClient(yaml) && hasToolsAgent(yaml)
    }

    public static func hasToolsAgent(_ yaml: String) -> Bool {
        childKeys(of: "agents", in: yaml).contains("tools")
    }

    /// True when clients has a planloopd entry or its legacy alias, skipperd. exeat treats
    /// the two as one client, so a skipperd entry already sets planloopd's rules.
    public static func hasPlanloopdClient(_ yaml: String) -> Bool {
        let keys = childKeys(of: "clients", in: yaml)
        return keys.contains("planloopd") || keys.contains(legacyClientAlias)
    }

    static func childKeys(of key: String, in yaml: String) -> Set<String> {
        Document(yaml).childKeys(of: key)
    }

    static func secretIDs(in yaml: String) -> Set<String> {
        let doc = Document(yaml)
        guard let section = doc.section("secrets") else { return [] }
        var ids: Set<String> = []
        for index in section.body {
            let content = doc.content(index)
            guard !content.isEmpty, !content.hasPrefix("#") else { continue }
            var body = content
            if body == "-" || body.hasPrefix("- ") {
                body = String(body.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
            if let (key, value) = Document.splitKey(body), key == "id" {
                let id = Document.unquote(Document.stripComment(value))
                if !id.isEmpty { ids.insert(id) }
            }
        }
        return ids
    }

    /// Cheap structural checks on a generated file: no duplicate top-level keys, and nothing
    /// but comments after a document-end marker.
    static func structurallySound(_ yaml: String) -> Bool {
        let doc = Document(yaml)
        var seen: Set<String> = []
        var ended = false
        for index in doc.lines.indices {
            let line = doc.lines[index]
            let content = doc.content(index)
            if ended {
                if !content.isEmpty && !content.hasPrefix("#") { return false }
                continue
            }
            if Document.indent(of: line) == 0, content == "..." {
                ended = true
                continue
            }
            if let key = doc.topLevelKey(index) {
                if !seen.insert(key).inserted { return false }
            }
        }
        return true
    }

    // MARK: Generation

    /// Returns yaml with a tools agent, the egress credential bindings, and a planloopd
    /// client added wherever they are missing. Existing content is kept as is.
    /// Returns nil when the file uses a shape this editor cannot extend safely.
    public static func makePlanloopReady(_ yaml: String) -> String? {
        var doc = Document(yaml)

        if !doc.childKeys(of: "agents").contains("tools") {
            guard doc.insert(toolsAgentBlock, under: "agents") else { return nil }
        }

        let present = secretIDs(in: doc.text)
        let missingSecrets = egressSecrets.filter { !present.contains($0.id) }
        if !missingSecrets.isEmpty {
            guard doc.insert(missingSecrets.map(\.yaml).joined(), under: "secrets") else { return nil }
        }

        let clients = doc.childKeys(of: "clients")
        if !clients.contains("planloopd") && !clients.contains(legacyClientAlias) {
            guard doc.insert(planloopdClientBlock, under: "clients") else { return nil }
        }
        return doc.text
    }

    // MARK: YAML document (block style)

    /// A line-oriented view of a block-style YAML document that understands CRLF endings,
    /// quoted keys, inline comments, arbitrary indentation, unindented sequence items, and
    /// document start/end markers.
    struct Document {
        var lines: [String]
        let crlf: Bool
        let trailingNewline: Bool

        init(_ yaml: String) {
            // Swift treats "\r\n" as one Character, so normalize by scalar.
            var scalars = Array(yaml.unicodeScalars)
            var sawCRLF = false
            var out: [Unicode.Scalar] = []
            var i = 0
            while i < scalars.count {
                if scalars[i] == "\r" {
                    if i + 1 < scalars.count, scalars[i + 1] == "\n" {
                        sawCRLF = true
                        i += 1
                    }
                    out.append("\n")
                } else {
                    out.append(scalars[i])
                }
                i += 1
            }
            scalars = out
            var text = String(String.UnicodeScalarView(scalars))
            if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
            crlf = sawCRLF
            trailingNewline = text.hasSuffix("\n")
            var split = text.components(separatedBy: "\n")
            if trailingNewline { split.removeLast() }
            lines = split
        }

        var text: String {
            let joined = lines.joined(separator: "\n") + (trailingNewline || !lines.isEmpty ? "\n" : "")
            return crlf ? joined.replacingOccurrences(of: "\n", with: "\r\n") : joined
        }

        static func indent(of line: String) -> Int {
            line.prefix(while: { $0 == " " }).count
        }

        /// The line without leading spaces and surrounding whitespace.
        func content(_ index: Int) -> String {
            lines[index].trimmingCharacters(in: .whitespaces)
        }

        static func unquote(_ s: String) -> String {
            let t = s.trimmingCharacters(in: .whitespaces)
            if t.count >= 2, let f = t.first, let l = t.last, (f == "\"" && l == "\"") || (f == "'" && l == "'") {
                return String(t.dropFirst().dropLast())
            }
            return t
        }

        /// Removes an inline comment (a # that starts the text or follows whitespace, outside quotes).
        static func stripComment(_ s: String) -> String {
            var out = ""
            var quote: Character?
            var previous: Character = " "
            for ch in s {
                if let q = quote {
                    if ch == q { quote = nil }
                } else if ch == "\"" || ch == "'" {
                    quote = ch
                } else if ch == "#", previous == " " || previous == "\t" {
                    break
                }
                out.append(ch)
                previous = ch
            }
            return out.trimmingCharacters(in: .whitespaces)
        }

        /// Splits "key: value" into the unquoted key and the raw value. Nil if not a mapping entry.
        static func splitKey(_ content: String) -> (key: String, value: String)? {
            guard !content.isEmpty, !content.hasPrefix("#") else { return nil }
            var key = ""
            var rest: Substring
            if let q = content.first, q == "\"" || q == "'" {
                let after = content.index(after: content.startIndex)
                guard let close = content[after...].firstIndex(of: q) else { return nil }
                key = String(content[after..<close])
                rest = content[content.index(after: close)...]
                rest = rest.drop(while: { $0 == " " || $0 == "\t" })
                guard rest.first == ":" else { return nil }
                rest = rest.dropFirst()
            } else {
                guard let colon = content.firstIndex(of: ":") else { return nil }
                let after = content.index(after: colon)
                guard after == content.endIndex || content[after] == " " || content[after] == "\t" else { return nil }
                key = String(content[..<colon]).trimmingCharacters(in: .whitespaces)
                rest = content[after...]
            }
            guard !key.isEmpty else { return nil }
            return (key, String(rest))
        }

        static func isSequenceItem(_ content: String) -> Bool {
            content == "-" || content.hasPrefix("- ") || content.hasPrefix("-\t")
        }

        /// The key of a top-level mapping entry on this line, if any.
        func topLevelKey(_ index: Int) -> String? {
            let line = lines[index]
            guard let first = line.first, first != " ", first != "\t", first != "#" else { return nil }
            let content = line.trimmingCharacters(in: .whitespaces)
            if content == "---" || content.hasPrefix("--- ") || content == "..." { return nil }
            if Self.isSequenceItem(content) { return nil }
            return Self.splitKey(content)?.key
        }

        func isDocumentEnd(_ index: Int) -> Bool {
            Document.indent(of: lines[index]) == 0 && content(index) == "..."
        }

        struct Section {
            let header: Int
            /// Lines after the header up to (not including) the next top-level entry or document end.
            let body: Range<Int>
            /// Text after the colon on the header line, comments removed.
            let value: String
        }

        func section(_ key: String) -> Section? {
            guard let header = lines.indices.first(where: { topLevelKey($0) == key }) else { return nil }
            var end = lines.count
            var index = header + 1
            while index < lines.count {
                if topLevelKey(index) != nil || isDocumentEnd(index) {
                    end = index
                    break
                }
                let c = content(index)
                if Document.indent(of: lines[index]) == 0, c == "---" || c.hasPrefix("--- ") {
                    end = index
                    break
                }
                index += 1
            }
            let value = Document.splitKey(content(header)).map { Document.stripComment($0.value) } ?? ""
            return Section(header: header, body: (header + 1)..<end, value: value)
        }

        /// Indent of the direct children of a section: the smallest indent among its content lines.
        /// Sequence items may sit at column 0. Nil when the section has no content lines.
        func childIndent(of section: Section) -> Int? {
            var minIndent: Int?
            for index in section.body {
                let c = content(index)
                if c.isEmpty || c.hasPrefix("#") { continue }
                let indent = Document.indent(of: lines[index])
                minIndent = min(minIndent ?? indent, indent)
            }
            return minIndent
        }

        /// Direct child keys of top-level mapping key.
        func childKeys(of key: String) -> Set<String> {
            guard let section = section(key) else { return [] }
            if section.value.hasPrefix("{") {
                return Self.flowKeys(section.value)
            }
            guard let indent = childIndent(of: section) else { return [] }
            var keys: Set<String> = []
            for index in section.body {
                guard Document.indent(of: lines[index]) == indent else { continue }
                let c = content(index)
                if c.isEmpty || c.hasPrefix("#") || Document.isSequenceItem(c) { continue }
                if let (k, _) = Document.splitKey(c) { keys.insert(k) }
            }
            return keys
        }

        /// Keys of a single-line flow mapping such as { planloopd: { ... }, other: {} }.
        static func flowKeys(_ value: String) -> Set<String> {
            var keys: Set<String> = []
            var depth = 0
            var token = ""
            var expectKey = false
            var quote: Character?
            func flush() {
                let t = token.trimmingCharacters(in: .whitespaces)
                if expectKey, !t.isEmpty { keys.insert(unquote(t)) }
                token = ""
            }
            for ch in stripComment(value) {
                if let q = quote {
                    token.append(ch)
                    if ch == q { quote = nil }
                    continue
                }
                switch ch {
                case "\"", "'":
                    quote = ch
                    token.append(ch)
                case "{", "[":
                    depth += 1
                    if depth == 1 { expectKey = true } else { token.append(ch) }
                case "}", "]":
                    if depth == 1 { flush() }
                    depth -= 1
                case ",":
                    if depth == 1 { flush(); expectKey = true } else { token.append(ch) }
                case ":":
                    if depth == 1, expectKey { flush(); expectKey = false } else { token.append(ch) }
                default:
                    token.append(ch)
                }
            }
            return keys
        }

        /// Index of the document-end marker of the first document, or lines.count.
        func documentEndIndex() -> Int {
            lines.indices.first(where: { isDocumentEnd($0) }) ?? lines.count
        }

        /// Inserts block (written for 2-space children) as the first entries of top-level key,
        /// re-indented to the section's own child indent. Appends a new section before any
        /// document-end marker when the file has none, and expands an empty value ({}, [], null).
        /// Returns false when the section uses a shape that cannot be extended safely.
        mutating func insert(_ block: String, under key: String) -> Bool {
            let blockLines = block.components(separatedBy: "\n").dropLast()

            func reindented(to indent: Int) -> [String]? {
                var out: [String] = []
                for line in blockLines {
                    if line.trimmingCharacters(in: .whitespaces).isEmpty {
                        out.append("")
                        continue
                    }
                    guard line.hasPrefix("  ") else { return nil }
                    out.append(String(repeating: " ", count: indent) + line.dropFirst(2))
                }
                return out
            }

            if let section = section(key) {
                var childIndent = childIndent(of: section) ?? 2
                let value = section.value
                if !value.isEmpty {
                    if value == "{}" || value == "[]" || value == "null" || value == "~" {
                        lines[section.header] = key + ":"
                        childIndent = 2
                    } else {
                        // Non-empty inline content (flow mapping or scalar).
                        return false
                    }
                }
                guard let newLines = reindented(to: childIndent) else { return false }
                lines.insert(contentsOf: newLines, at: section.header + 1)
                return true
            }

            guard let newLines = reindented(to: 2) else { return false }
            var at = documentEndIndex()
            // Keep trailing blank lines and comments that sit right before the end marker after
            // the insertion point only if they follow content; simplest: insert before the marker,
            // after trimming nothing.
            while at > 0, lines[at - 1].trimmingCharacters(in: .whitespaces).isEmpty { at -= 1 }
            lines.insert(contentsOf: [key + ":"] + newLines, at: at)
            return true
        }
    }

    /// Removes the Claude subscription sign-in from a policy Kip writes: the
    /// claude-subscription secret entry, its place in agents.claude.auth and in the
    /// api.anthropic.com host rule, and comment lines that mention it. Claude then uses
    /// ANTHROPIC_API_KEY only. The person's own claude.yaml is never changed.
    static func removingClaudeSubscription(_ yaml: String) -> String {
        var doc = Document(yaml)
        let newline = doc.crlf ? "\r\n" : "\n"
        var lines = doc.lines

        func indentOf(_ l: String) -> Int { Document.indent(of: l) }
        func trimmed(_ l: String) -> String { l.trimmingCharacters(in: .whitespaces) }
        func isComment(_ l: String) -> Bool { trimmed(l).hasPrefix("#") }

        // 1. Drop the "- id: claude-subscription" list item, with its continuation lines and
        //    the comment lines directly above it.
        var index = 0
        while index < lines.count {
            let t = trimmed(lines[index])
            var body = t
            if body.hasPrefix("- ") { body = String(body.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
            let isItem = t.hasPrefix("- ")
            if isItem, let (key, value) = Document.splitKey(body), key == "id",
               Document.unquote(Document.stripComment(value)) == "claude-subscription" {
                let itemIndent = indentOf(lines[index])
                var end = index + 1
                while end < lines.count {
                    let c = trimmed(lines[end])
                    if c.isEmpty { break }
                    if indentOf(lines[end]) > itemIndent && !c.hasPrefix("- ") { end += 1; continue }
                    if indentOf(lines[end]) > itemIndent && c.hasPrefix("- ") { end += 1; continue }
                    break
                }
                var start = index
                while start > 0, isComment(lines[start - 1]), indentOf(lines[start - 1]) >= itemIndent { start -= 1 }
                lines.removeSubrange(start..<end)
                index = start
                continue
            }
            index += 1
        }

        // 2. Drop "claude-subscription" from inline lists (auth: [...], secrets: [...]).
        for i in lines.indices {
            let l = lines[i]
            guard !isComment(l), l.contains("claude-subscription"), let open = l.firstIndex(of: "["), let close = l.lastIndex(of: "]"), open < close else { continue }
            let items = l[l.index(after: open)..<close].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let kept = items.filter { Document.unquote($0) != "claude-subscription" }
            guard kept.count != items.count else { continue }
            lines[i] = String(l[..<open]) + "[" + kept.joined(separator: ", ") + "]" + String(l[l.index(after: close)...])
        }

        // 3. Drop comment lines that mention the subscription sign-in or its token variable,
        //    plus comment continuation lines that belong to them.
        var out: [String] = []
        var droppingContinuation = false
        var droppedIndent = 0
        for l in lines {
            if isComment(l), l.contains("claude-subscription") || l.contains("CLAUDE_CODE_OAUTH_TOKEN") || l.contains("setup-token") {
                droppingContinuation = true
                droppedIndent = indentOf(l)
                continue
            }
            if droppingContinuation, isComment(l), indentOf(l) > droppedIndent {
                continue
            }
            droppingContinuation = false
            out.append(l)
        }
        doc.lines = out
        _ = newline
        return doc.text
    }

    // MARK: Blocks (exeat policy schema, docs/API.md "Policy")

    static let toolsAgentBlock = """
      # Holds a sandbox open for the agent tools, which planloopd runs through exeat mcp.
      tools:
        image: exeat-tools:local
        command: ["sleep", "infinity"]
        prompt_args: []
        exec: true
        description: Sandbox for the exeat mcp tools

    """

    struct EgressSecret {
        let id: String
        let yaml: String
    }

    /// Credential bindings frontier egress needs. Each is optional, so the daemon starts
    /// without the key. No host rule is added, so sandboxes still cannot reach these hosts.
    static let egressSecrets: [EgressSecret] = [
        EgressSecret(id: "anthropic", yaml: """
          - id: anthropic
            kind: api-key
            env: ANTHROPIC_API_KEY
            header: x-api-key
            hosts: ["api.anthropic.com"]
            optional: true

        """),
        EgressSecret(id: "openai", yaml: """
          - id: openai
            kind: api-key
            env: OPENAI_API_KEY
            header: authorization
            prefix: "Bearer "
            hosts: ["api.openai.com"]
            optional: true

        """),
        EgressSecret(id: "xai", yaml: """
          - id: xai
            kind: api-key
            env: XAI_API_KEY
            header: authorization
            prefix: "Bearer "
            hosts: ["api.x.ai"]
            optional: true

        """),
        EgressSecret(id: "groq", yaml: """
          - id: groq
            kind: api-key
            env: GROQ_API_KEY
            header: authorization
            prefix: "Bearer "
            hosts: ["api.groq.com"]
            optional: true

        """),
        EgressSecret(id: "openrouter", yaml: """
          - id: openrouter
            kind: api-key
            env: OPENROUTER_API_KEY
            header: authorization
            prefix: "Bearer "
            hosts: ["openrouter.ai"]
            optional: true

        """),
        EgressSecret(id: "gemini", yaml: """
          - id: gemini
            kind: api-key
            env: GEMINI_API_KEY
            header: authorization
            prefix: "Bearer "
            hosts: ["generativelanguage.googleapis.com"]
            optional: true

        """),
    ]

    /// The planloopd client. No daily caps, so a fresh install is not stopped mid-day;
    /// the person can add daily_token_cap or daily_cost_cap_usd in planloop.yaml.
    static let planloopdClientBlock = """
      # Frontier egress for planloopd. Caps are optional and per client per UTC day.
      planloopd:
        providers: [anthropic, openai, xai, groq, openrouter, gemini]
        models: ["claude-*", "gpt-*", "o1*", "o3*", "o4*", "grok-*", "qwen/*", "meta-llama/*", "openai/gpt-oss-*", "moonshotai/*", "deepseek/*", "mistralai/*", "gemini-*"]

    """

    /// The Claude policy shipped by exeat 0.1.0 (written by exeat init), used only when the
    /// state directory has no claude.yaml to base the policy on.
    static let stockClaudePolicy = """
    # Policy for Claude Code. Your real credential stays on the host.
    version: 1
    default: deny
    unlisted_sites: ask
    agents:
      tools:
        image: exeat-tools:local
        command: ["sleep", "infinity"]
        prompt_args: []
        exec: true
        description: Sandbox for the exeat mcp tools
      claude:
        image: exeat-claude:local
        command: ["claude"]
        prompt_args: ["--permission-mode", "acceptEdits", "-p"]
        auth: ["anthropic"]
        description: Claude Code CLI
    secrets:
      - id: anthropic
        kind: api-key
        env: ANTHROPIC_API_KEY
        header: x-api-key
        hosts: ["api.anthropic.com"]
        optional: true
      - id: github
        kind: github-app
        env: GH_TOKEN
        also_env: ["GITHUB_TOKEN"]
        header: authorization
        prefix: "token "
        also_prefixes: ["Bearer "]
        basic_user: x-access-token
        hosts: ["github.com", "api.github.com"]
        optional: true
    hosts:
      - host: 127.0.0.1
        action: allow
        upstream: ollama
      - host: platform.claude.com
        action: deny
      - host: claude.ai
        action: deny
      - host: api.anthropic.com
        action: allow
        secrets: ["anthropic"]
        methods: ["GET", "POST", "HEAD"]
      - host: registry.npmjs.org
        action: allow
        methods: ["GET", "HEAD"]
      - host: registry.yarnpkg.com
        action: allow
        methods: ["GET", "HEAD"]
      - host: pypi.org
        action: allow
        methods: ["GET", "HEAD"]
      - host: files.pythonhosted.org
        action: allow
        methods: ["GET", "HEAD"]
      - host: github.com
        action: allow
        mitm: true
        secret: github
        credential_optional: true
        inspect: github-git
        routes:
          - suffix: /git-receive-pack
            action: ask
            label: git push
      - host: api.github.com
        action: allow
        secret: github
        credential_optional: true
        inspect: github-api
      - host: "*.githubusercontent.com"
        action: allow
        methods: ["GET", "HEAD"]
    commands:
      - argv0: git
        args_prefix: ["push"]
        action: ask
        label: git push
      - argv0: git
        args_prefix: ["push", "--force"]
        action: deny
        label: git push --force

    """
}

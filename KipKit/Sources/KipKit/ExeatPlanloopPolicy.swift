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
        // attributesOfItem uses lstat, so a dangling symlink counts as an existing file.
        if (try? fileManager.attributesOfItem(atPath: defaultURL.path)) != nil {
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
        guard case .stripped(let stripped) = Self.stripClaudeSubscription(ready) else { return nil }
        let basis = defaultText == nil ? "the policy the sandbox ships" : "policies/\(defaultPolicyFileName)"
        let newline = ready.contains("\r\n") ? "\r\n" : "\n"
        let text = managedHeader + newline
            + "# Based on \(basis), which is left unchanged." + newline
            + stripped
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

    // MARK: Removing the Claude subscription sign-in

    enum SubscriptionStripResult {
        case stripped(String)
        /// The policy cannot be rewritten safely; nothing should be written.
        case refused
    }

    /// True when any non-comment line has a double-quoted scalar containing a backslash.
    static func containsEscapedDoubleQuotedScalar(_ lines: [String]) -> Bool {
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("#") { continue }
            var inDouble = false
            var inSingle = false
            var prev: Character = " "
            for ch in line {
                if inDouble {
                    if ch == "\\" { return true }
                    if ch == "\"" { inDouble = false }
                } else if inSingle {
                    if ch == "'" { inSingle = false }
                } else if ch == "#" && (prev == " " || prev == "\t") {
                    break
                } else if ch == "\"" {
                    inDouble = true
                } else if ch == "'" {
                    inSingle = true
                }
                prev = ch
            }
        }
        return false
    }

    /// Removes the Claude subscription sign-in from a policy Kip writes, so Claude uses
    /// ANTHROPIC_API_KEY only. The person's own claude.yaml is never changed.
    ///
    /// A secret counts as a subscription secret when its id is claude-subscription, its kind is
    /// claude-subscription, or its env or also_env names CLAUDE_CODE_OAUTH_TOKEN, whatever the
    /// key order or list style. Those secrets are removed, and so is every reference to their
    /// ids in auth/secrets lists (flow or block style) and scalar secret: keys.
    ///
    /// An action: allow host on api.anthropic.com whose credentials were all removed is bound to
    /// the anthropic API key instead (adding that secret entry if needed). Any other allow host
    /// left with no credentials, or any shape that cannot be rewritten safely, is refused.
    static func stripClaudeSubscription(_ yaml: String) -> SubscriptionStripResult {
        var doc = Document(yaml)
        var lines = doc.lines

        // Refuse double-quoted scalars with backslash escapes: an escaped spelling such as
        // "claude-\x73ubscription" would slip past plain string matching.
        if Self.containsEscapedDoubleQuotedScalar(doc.lines) { return .refused }

        func trimmed(_ i: Int) -> String { lines[i].trimmingCharacters(in: .whitespaces) }
        func indent(_ i: Int) -> Int { Document.indent(of: lines[i]) }
        func blank(_ i: Int) -> Bool { trimmed(i).isEmpty }
        func comment(_ i: Int) -> Bool { trimmed(i).hasPrefix("#") }
        func skippable(_ i: Int) -> Bool { blank(i) || comment(i) }
        func isItem(_ i: Int) -> Bool { Document.isSequenceItem(trimmed(i)) }

        // Top-level secrets section: find subscription secrets.
        var removedIDs: Set<String> = ["claude-subscription"]
        var removeRanges: [Range<Int>] = []

        if let secrets = doc.section("secrets") {
            if secrets.value.hasPrefix("[") { return .refused } // flow-style secret definitions
            if let itemIndent = doc.childIndent(of: secrets) {
                let body = Array(secrets.body)
                var starts: [Int] = body.filter { isItem($0) && indent($0) == itemIndent }
                starts.append(secrets.body.upperBound)
                if starts.count > 1 {
                    for k in 0..<(starts.count - 1) {
                        let start = starts[k]
                        var end = starts[k + 1]
                        // Leave trailing blank lines and comments (which may introduce the next item) in place.
                        while end > start + 1, skippable(end - 1) { end -= 1 }
                        var fields: [String: String] = [:]
                        var alsoEnv: [String] = []
                        var j = start
                        var firstBody = trimmed(start)
                        firstBody = firstBody == "-" ? "" : String(firstBody.dropFirst(1)).trimmingCharacters(in: .whitespaces)
                        var pendingAlsoEnvBlock = false
                        func take(_ content: String) -> Bool {
                            guard let (key, value) = Document.splitKey(content) else { return false }
                            let v = Document.unquote(Document.stripComment(value))
                            fields[key] = v
                            if key == "also_env" {
                                let raw = Document.stripComment(value)
                                if raw.hasPrefix("[") {
                                    alsoEnv += raw.dropFirst().prefix(while: { $0 != "]" }).split(separator: ",").map { Document.unquote(String($0)) }
                                    pendingAlsoEnvBlock = false
                                } else {
                                    pendingAlsoEnvBlock = raw.isEmpty
                                }
                            } else {
                                pendingAlsoEnvBlock = false
                            }
                            return true
                        }
                        if !firstBody.isEmpty, !take(firstBody) { return .refused }
                        j = start + 1
                        while j < end {
                            let c = trimmed(j)
                            if skippable(j) { j += 1; continue }
                            if pendingAlsoEnvBlock, isItem(j) {
                                alsoEnv.append(Document.unquote(Document.stripComment(String(c.dropFirst()).trimmingCharacters(in: .whitespaces))))
                                j += 1
                                continue
                            }
                            if isItem(j) { return .refused } // nested list we don't understand
                            if c.hasPrefix("{") || firstBody.hasPrefix("{") { return .refused }
                            _ = take(c)
                            j += 1
                        }
                        let id = fields["id"] ?? ""
                        let isSubscription = id == "claude-subscription"
                            || fields["kind"] == "claude-subscription"
                            || fields["env"] == "CLAUDE_CODE_OAUTH_TOKEN"
                            || alsoEnv.contains("CLAUDE_CODE_OAUTH_TOKEN")
                        if isSubscription {
                            guard !id.isEmpty else { return .refused }
                            removedIDs.insert(id)
                            var rangeStart = start
                            // Drop comment lines directly above the item at the item indent.
                            while rangeStart > secrets.body.lowerBound, comment(rangeStart - 1), indent(rangeStart - 1) >= itemIndent { rangeStart -= 1 }
                            removeRanges.append(rangeStart..<end)
                        }
                    }
                }
            }
        }
        for range in removeRanges.reversed() { lines.removeSubrange(range) }

        // References.
        var hostsNeedingAnthropic = false
        var refused = false

        func splitFlowItems(_ inner: String) -> [String] {
            var items: [String] = []
            var current = ""
            var quote: Character?
            for ch in inner {
                if let q = quote {
                    current.append(ch)
                    if ch == q { quote = nil }
                } else if ch == "\"" || ch == "'" {
                    quote = ch
                    current.append(ch)
                } else if ch == "," {
                    items.append(current)
                    current = ""
                } else {
                    current.append(ch)
                }
            }
            items.append(current)
            return items
        }

        /// Finds the closing bracket of a flow list starting at lines[start][open], respecting
        /// quotes and comments. Returns (line, index) of the closing bracket.
        func findClose(start: Int, open: String.Index) -> (Int, String.Index)? {
            var li = start
            var idx = lines[start].index(after: open)
            var quote: Character?
            while li < lines.count {
                let line = lines[li]
                var inComment = false
                var prev: Character = " "
                while idx < line.endIndex {
                    let ch = line[idx]
                    if let q = quote {
                        if ch == q { quote = nil }
                    } else if inComment {
                        // skip to end of line
                    } else if ch == "\"" || ch == "'" {
                        quote = ch
                    } else if ch == "#", prev == " " || prev == "\t" || idx == line.startIndex {
                        inComment = true
                    } else if ch == "]" {
                        return (li, idx)
                    } else if ch == "[" {
                        return nil // nested flow collection: don't rewrite
                    }
                    prev = ch
                    idx = line.index(after: idx)
                }
                li += 1
                if li < lines.count { idx = lines[li].startIndex }
            }
            return nil
        }

        // Enclosing host item for a line: walk back to the sequence item that starts it, then
        // read host/action and credential keys.
        /// Dash column of the list item that encloses line i (including i itself if it is an item).
        func enclosingItemDash(_ i: Int) -> Int? {
            if isItem(i) { return indent(i) }
            var j = i - 1
            while j >= 0 {
                if !skippable(j), isItem(j), indent(j) < indent(i) { return indent(j) }
                if !skippable(j), !isItem(j), indent(j) < indent(i), keyColumn(lines[j]) < indent(i) {
                    // a parent key; keep looking for the item
                }
                j -= 1
            }
            return nil
        }

        /// Column where the mapping key starts on a line (after indentation and a "- " opener).
        func keyColumn(_ line: String) -> Int {
            let chars = Array(line)
            var k = 0
            while k < chars.count, chars[k] == " " { k += 1 }
            if k < chars.count, chars[k] == "-", k + 1 < chars.count, chars[k + 1] == " " || chars[k + 1] == "\t" {
                k += 1
                while k < chars.count, chars[k] == " " || chars[k] == "\t" { k += 1 }
            } else if k < chars.count, chars[k] == "-", k + 1 == chars.count {
                k += 1
            }
            return k
        }

        /// Index just past the key's colon on a mapping line, skipping quoted keys. Nil if none.
        func colonEndIndex(of line: String) -> String.Index? {
            var idx = line.startIndex
            while idx < line.endIndex, line[idx] == " " || line[idx] == "\t" { idx = line.index(after: idx) }
            if idx < line.endIndex, line[idx] == "-" {
                let next = line.index(after: idx)
                if next == line.endIndex || line[next] == " " || line[next] == "\t" {
                    idx = next
                    while idx < line.endIndex, line[idx] == " " || line[idx] == "\t" { idx = line.index(after: idx) }
                }
            }
            if idx < line.endIndex, line[idx] == "\"" || line[idx] == "'" {
                let q = line[idx]
                idx = line.index(after: idx)
                while idx < line.endIndex, line[idx] != q { idx = line.index(after: idx) }
                guard idx < line.endIndex else { return nil }
                idx = line.index(after: idx)
            } else {
                while idx < line.endIndex, line[idx] != ":" { idx = line.index(after: idx) }
            }
            while idx < line.endIndex, line[idx] == " " || line[idx] == "\t" { idx = line.index(after: idx) }
            guard idx < line.endIndex, line[idx] == ":" else { return nil }
            return line.index(after: idx)
        }

        /// The direct key column of the list item that starts at start: the key column of its
        /// first key line.
        func itemKeyColumn(start: Int, end: Int) -> Int {
            if !trimmed(start).dropFirst().trimmingCharacters(in: .whitespaces).isEmpty || trimmed(start) != "-" {
                if trimmed(start) != "-" { return keyColumn(lines[start]) }
            }
            var j = start + 1
            while j < end {
                if !skippable(j) { return keyColumn(lines[j]) }
                j += 1
            }
            return indent(start) + 2
        }

        struct HostInfo { let host: String; let action: String; let start: Int; let end: Int }
        func hostInfo(containing li: Int) -> HostInfo? {
            guard let hosts = Document(lines.joined(separator: "\n")).section("hosts"), hosts.body.contains(li) || hosts.header == li else { return nil }
            guard let itemIndent = Document(lines.joined(separator: "\n")).childIndent(of: hosts) else { return nil }
            var start = li
            while start >= hosts.body.lowerBound, !(isItem(start) && indent(start) == itemIndent) { start -= 1 }
            guard start >= hosts.body.lowerBound else { return nil }
            var end = start + 1
            while end < hosts.body.upperBound, !(isItem(end) && indent(end) == itemIndent) { end += 1 }
            var host = ""
            var action = ""
            let directColumn = itemKeyColumn(start: start, end: end)
            for j in start..<end {
                var c = trimmed(j)
                if skippable(j) { continue }
                // Only the host item's own keys; nested keys (for example under routes:) don't count.
                guard keyColumn(lines[j]) == directColumn else { continue }
                if j == start { c = c == "-" ? "" : String(c.dropFirst(1)).trimmingCharacters(in: .whitespaces) }
                if let (k, v) = Document.splitKey(c) {
                    if k == "host" { host = Document.unquote(Document.stripComment(v)) }
                    if k == "action" { action = Document.unquote(Document.stripComment(v)) }
                }
            }
            return HostInfo(host: host, action: action, start: start, end: end)
        }

        /// Handles a credential list/scalar that lost all entries.
        func handleEmptied(line li: Int) {
            guard let info = hostInfo(containing: li) else { refused = true; return }
            if info.action != "allow" { return }
            if info.host == "api.anthropic.com" {
                hostsNeedingAnthropic = true
                return
            }
            refused = true
        }

        var i = 0
        while i < lines.count {
            let line = lines[i]
            let t = trimmed(i)
            if comment(i) || t.isEmpty { i += 1; continue }
            var body = t
            let dash = isItem(i)
            if dash { body = body == "-" ? "" : String(body.dropFirst(1)).trimmingCharacters(in: .whitespaces) }
            guard let (key, rawValue) = Document.splitKey(body) else { i += 1; continue }
            let value = Document.stripComment(rawValue)

            if key == "secret" {
                let v = Document.unquote(value)
                if removedIDs.contains(v) {
                    // Scalar credential removed.
                    guard let prefixEnd = colonEndIndex(of: line) else {
                        refused = true
                        i += 1
                        continue
                    }
                    if let info = hostInfo(containing: i), info.action == "allow", info.host == "api.anthropic.com" {
                        lines[i] = String(line[..<prefixEnd]) + " anthropic"
                        hostsNeedingAnthropic = true
                    } else if let info = hostInfo(containing: i), info.action != "allow" {
                        lines[i] = String(line[..<prefixEnd])
                    } else {
                        refused = true
                    }
                }
                i += 1
                continue
            }

            guard key == "secrets" || key == "auth" else { i += 1; continue }

            if value.hasPrefix("[") {
                guard let open = line.firstIndex(of: "["), let (closeLine, closeIdx) = findClose(start: i, open: open) else {
                    refused = true
                    i += 1
                    continue
                }
                // Gather inner text across lines.
                var inner = ""
                if closeLine == i {
                    inner = String(line[line.index(after: open)..<closeIdx])
                } else {
                    inner = String(line[line.index(after: open)...]) + "\n"
                    for j in (i + 1)..<closeLine { inner += lines[j] + "\n" }
                    inner += String(lines[closeLine][..<closeIdx])
                }
                // Drop comments inside the flow list before splitting.
                let cleaned = inner.components(separatedBy: "\n").map { l -> String in
                    var out = ""
                    var quote: Character?
                    var prev: Character = " "
                    for ch in l {
                        if let q = quote { if ch == q { quote = nil } }
                        else if ch == "\"" || ch == "'" { quote = ch }
                        else if ch == "#", prev == " " || prev == "\t" || out.isEmpty { break }
                        out.append(ch)
                        prev = ch
                    }
                    return out
                }.joined(separator: " ")
                let items = splitFlowItems(cleaned).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                let kept = items.filter { !removedIDs.contains(Document.unquote($0)) }
                if kept.count != items.count {
                    let rendered = "[" + kept.joined(separator: ", ") + "]"
                    let head = String(line[..<open])
                    let tail = String(lines[closeLine][lines[closeLine].index(after: closeIdx)...])
                    lines.replaceSubrange(i...closeLine, with: [head + rendered + tail])
                    if kept.isEmpty, key == "secrets" {
                        handleEmptied(line: i)
                        if hostsNeedingAnthropic, let info = hostInfo(containing: i), info.host == "api.anthropic.com" {
                            let h = lines[i]
                            if let o = h.firstIndex(of: "["), let c = h[o...].firstIndex(of: "]") {
                                lines[i] = String(h[..<o]) + "[\"anthropic\"]" + String(h[h.index(after: c)...])
                            } else {
                                refused = true
                            }
                        }
                    }
                }
                i += 1
                continue
            }

            if value.isEmpty {
                // Block-style list under this key. Use the key's own column, which differs from
                // the line indent when the key follows "- ".
                let keyIndent = keyColumn(lines[i])
                // Never scan past the enclosing list item (the next "- " at or left of it).
                let enclosingDash = enclosingItemDash(i)
                var j = i + 1
                var itemLines: [Int] = []
                var listIndent: Int?
                while j < lines.count {
                    if skippable(j) { j += 1; continue }
                    if isItem(j), let d = enclosingDash, indent(j) <= d { break }
                    let ind = keyColumn(lines[j])
                    let lineIsItem = isItem(j)
                    if ind < keyIndent || (indent(j) <= keyIndent && !lineIsItem) { break }
                    if lineIsItem, indent(j) < keyIndent, indent(j) != keyIndent {
                        // sequence item belonging to this list may sit at the key column or deeper,
                        // but never left of the key column
                    }
                    if isItem(j) {
                        if listIndent == nil { listIndent = ind }
                        if ind == listIndent { itemLines.append(j) }
                    }
                    j += 1
                }
                let listEnd = j
                var removedAny = false
                var remaining = 0
                var removals: [Int] = []
                for li in itemLines {
                    let v = Document.unquote(Document.stripComment(String(trimmed(li).dropFirst()).trimmingCharacters(in: .whitespaces)))
                    if removedIDs.contains(v) { removals.append(li); removedAny = true } else { remaining += 1 }
                }
                for li in removals.reversed() { lines.remove(at: li) }
                if removedAny, remaining == 0, key == "secrets" {
                    // The list is now empty: replace with an inline empty list on the key line.
                    var k = i + 1
                    while k < lines.count, k < listEnd - removals.count, skippable(k) { k += 1 }
                    let emptiedAt = i
                    handleEmptied(line: emptiedAt)
                    let keyLine = lines[i]
                    if let colon = colonEndIndex(of: keyLine) {
                        let bindAnthropic = hostsNeedingAnthropic && hostInfo(containing: i)?.host == "api.anthropic.com"
                        lines[i] = String(keyLine[..<colon]) + (bindAnthropic ? " [\"anthropic\"]" : " []")
                    }
                    // Remove leftover blank/comment lines that belonged to the removed items only if nothing remains.
                    _ = listEnd
                }
                i += 1
                continue
            }

            i += 1
        }

        if refused { return .refused }

        // Make sure the anthropic API-key secret exists when a host was bound to it.
        if hostsNeedingAnthropic {
            doc.lines = lines
            let current = doc.text
            if !secretIDs(in: current).contains("anthropic") {
                guard let anthropic = egressSecrets.first(where: { $0.id == "anthropic" }) else { return .refused }
                guard doc.insert(anthropic.yaml, under: "secrets") else { return .refused }
            }
            lines = doc.lines
        }

        // Comment lines that mention the subscription sign-in or its token variable.
        var out: [String] = []
        var droppingContinuation = false
        var droppedIndent = 0
        for l in lines {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("#"), removedIDs.contains(where: { t.contains($0) }) || t.contains("CLAUDE_CODE_OAUTH_TOKEN") || t.contains("setup-token") || t.contains("claude-subscription") {
                droppingContinuation = true
                droppedIndent = Document.indent(of: l)
                continue
            }
            if droppingContinuation, t.hasPrefix("#"), Document.indent(of: l) > droppedIndent { continue }
            droppingContinuation = false
            out.append(l)
        }
        doc.lines = out
        let result = doc.text
        guard subscriptionFree(result, removedIDs: removedIDs) else { return .refused }
        return .stripped(result)
    }

    /// Final fail-closed guard: no subscription secret, token variable, removed custom id, or
    /// action: allow host with an empty credential list.
    static func subscriptionFree(_ yaml: String, removedIDs: Set<String> = ["claude-subscription"]) -> Bool {
        if yaml.contains("claude-subscription") || yaml.contains("CLAUDE_CODE_OAUTH_TOKEN") { return false }
        let doc = Document(yaml)
        if containsEscapedDoubleQuotedScalar(doc.lines) { return false }
        let lines = doc.lines
        for id in removedIDs where id != "claude-subscription" {
            for (i, l) in lines.enumerated() {
                let t = l.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("#") { continue }
                if containsToken(t, id) { _ = i; return false }
            }
        }
        // action: allow hosts with empty secrets.
        if let hosts = doc.section("hosts"), !hosts.value.hasPrefix("[") {
            let body = Array(hosts.body)
            var current: [Int] = []
            var groups: [[Int]] = []
            let itemIndent = doc.childIndent(of: hosts)
            for i in body {
                let t = doc.content(i)
                if t.isEmpty || t.hasPrefix("#") { continue }
                if Document.isSequenceItem(t), Document.indent(of: lines[i]) == itemIndent {
                    if !current.isEmpty { groups.append(current) }
                    current = [i]
                } else if !current.isEmpty {
                    current.append(i)
                }
            }
            if !current.isEmpty { groups.append(current) }
            func keyColumn(_ line: String) -> Int {
                let chars = Array(line)
                var k = 0
                while k < chars.count, chars[k] == " " { k += 1 }
                if k < chars.count, chars[k] == "-", k + 1 < chars.count, chars[k + 1] == " " {
                    k += 1
                    while k < chars.count, chars[k] == " " { k += 1 }
                }
                return k
            }
            for g in groups {
                var action = ""
                var emptySecrets = false
                var sawCredentialKey = false
                let first = g[0]
                var directColumn = keyColumn(lines[first])
                if doc.content(first) == "-", g.count > 1 { directColumn = keyColumn(lines[g[1]]) }
                let dashColumn = Document.indent(of: lines[first])
                for (n, i) in g.enumerated() {
                    var c = doc.content(i)
                    guard keyColumn(lines[i]) == directColumn else { continue }
                    if n == 0 { c = c == "-" ? "" : String(c.dropFirst(1)).trimmingCharacters(in: .whitespaces) }
                    guard let (k, v) = Document.splitKey(c) else { continue }
                    let value = Document.stripComment(v)
                    if k == "action" { action = Document.unquote(value) }
                    if k == "secrets" {
                        sawCredentialKey = true
                        if value.replacingOccurrences(of: " ", with: "") == "[]" { emptySecrets = true }
                        if value.isEmpty {
                            // block list? empty if no items follow before next key
                            var hasItem = false
                            let secretsColumn = keyColumn(lines[i])
                            for j in (i + 1)..<lines.count {
                                let ct = doc.content(j)
                                if ct.isEmpty || ct.hasPrefix("#") { continue }
                                let isSeq = Document.isSequenceItem(ct)
                                // Stop at the next item of the enclosing host list.
                                if isSeq, Document.indent(of: lines[j]) <= dashColumn { break }
                                if !isSeq, Document.indent(of: lines[j]) <= secretsColumn { break }
                                if isSeq, Document.indent(of: lines[j]) >= secretsColumn { hasItem = true; break }
                                if !g.contains(j), isSeq { break }
                            }
                            if !hasItem { emptySecrets = true }
                        }
                    }
                    if k == "secret" {
                        sawCredentialKey = true
                        if value.isEmpty { emptySecrets = true }
                    }
                }
                _ = sawCredentialKey
                if action == "allow", emptySecrets { return false }
            }
        }
        return true
    }

    static func containsToken(_ text: String, _ token: String) -> Bool {
        var search = text.startIndex
        while let r = text.range(of: token, range: search..<text.endIndex) {
            let beforeOK = r.lowerBound == text.startIndex || !isTokenChar(text[text.index(before: r.lowerBound)])
            let afterOK = r.upperBound == text.endIndex || !isTokenChar(text[r.upperBound])
            if beforeOK && afterOK { return true }
            search = r.upperBound
        }
        return false
    }

    static func isTokenChar(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "-" || c == "_" || c == "."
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

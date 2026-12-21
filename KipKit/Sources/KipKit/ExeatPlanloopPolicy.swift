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
/// - When claude.yaml already allows the planloopd client and defines the tools agent,
///   the daemon starts with --policy pointing at claude.yaml, the same policy as before.
/// - Otherwise Kip keeps a separate <state>/policies/planloop.yaml: a copy of claude.yaml
///   (or of the stock policy when there is none) with only the missing pieces added. An existing
///   planloop.yaml is never overwritten, so edits to it are kept.
public enum ExeatPlanloopPolicy {
    /// Name of the policy file Kip writes beside the person's own policies.
    public static let managedPolicyFileName = "planloop.yaml"
    /// The policy the sandbox daemon loads by default.
    public static let defaultPolicyFileName = "claude.yaml"
    /// First line of a policy file written by Kip.
    public static let managedHeader = "# Written by Kip: the sandbox policy for the local agent (planloopd)."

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
    /// Returns the file to pass with --policy, or nil to keep the sandbox's own default.
    @discardableResult
    public static func preparePolicy(
        stateDir: URL,
        fileManager: FileManager = .default
    ) -> URL? {
        let defaultURL = defaultPolicyURL(stateDir: stateDir)
        let managedURL = managedPolicyURL(stateDir: stateDir)

        let defaultText = try? String(contentsOf: defaultURL, encoding: .utf8)
        if let defaultText, isPlanloopReady(defaultText) {
            return defaultURL
        }

        if fileManager.fileExists(atPath: managedURL.path) {
            // Keep whatever is there, including the person's edits.
            return managedURL
        }

        let base = defaultText ?? stockClaudePolicy
        let basis = defaultText == nil ? "the policy the sandbox ships" : "policies/\(defaultPolicyFileName)"
        let text = managedHeader + "\n"
            + "# Based on \(basis), which is left unchanged.\n"
            + makePlanloopReady(base)
        do {
            try fileManager.createDirectory(
                at: policiesDirectory(stateDir: stateDir),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            // Write to a private temp file, then link it into place only if still absent,
            // so an existing file is never overwritten.
            let temp = policiesDirectory(stateDir: stateDir)
                .appendingPathComponent(".planloop.yaml.\(UUID().uuidString)", isDirectory: false)
            try Data(text.utf8).write(to: temp, options: [.atomic])
            try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
            defer { try? fileManager.removeItem(at: temp) }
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

    // MARK: Inspection

    /// True when the policy allows the planloopd egress client and defines the tools agent.
    public static func isPlanloopReady(_ yaml: String) -> Bool {
        hasPlanloopdClient(yaml) && hasToolsAgent(yaml)
    }

    public static func hasToolsAgent(_ yaml: String) -> Bool {
        childKeys(of: "agents", in: yaml).contains("tools")
    }

    public static func hasPlanloopdClient(_ yaml: String) -> Bool {
        childKeys(of: "clients", in: yaml).contains("planloopd")
    }

    static func secretIDs(in yaml: String) -> Set<String> {
        let all = lines(of: yaml)
        guard let range = sectionRange(of: "secrets", in: all) else { return [] }
        var ids: Set<String> = []
        for index in range {
            let trimmed = all[index].trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("#") else { continue }
            var body = trimmed
            if body.hasPrefix("- ") { body = String(body.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
            if body.hasPrefix("id:") {
                let value = body.dropFirst(3).trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if !value.isEmpty { ids.insert(value) }
            }
        }
        return ids
    }

    // MARK: Generation

    /// Returns yaml with a tools agent, the egress credential bindings, and a planloopd
    /// client added wherever they are missing. Existing content is kept as is.
    public static func makePlanloopReady(_ yaml: String) -> String {
        var text = yaml.hasSuffix("\n") ? yaml : yaml + "\n"

        if !hasToolsAgent(text) {
            text = insert(toolsAgentBlock, under: "agents", in: text)
        }

        let present = secretIDs(in: text)
        let missingSecrets = egressSecrets.filter { !present.contains($0.id) }
        if !missingSecrets.isEmpty {
            text = insert(missingSecrets.map(\.yaml).joined(), under: "secrets", in: text)
        }

        if !hasPlanloopdClient(text) {
            text = insert(planloopdClientBlock, under: "clients", in: text)
        }
        return text
    }

    /// Inserts block as the first entries of top-level key. Appends a new key section
    /// when the file has none, and expands an empty inline value (key: {} or key: []).
    static func insert(_ block: String, under key: String, in yaml: String) -> String {
        var all = lines(of: yaml)
        if yaml.hasSuffix("\n"), all.last == "" { all.removeLast() }

        if let header = topLevelHeaderIndex(of: key, in: all) {
            let line = all[header]
            let value = String(line.dropFirst(key.count + 1)).trimmingCharacters(in: .whitespaces)
            if value == "{}" || value == "[]" || value == "null" || value == "~" {
                all[header] = "\(key):"
            } else if !value.isEmpty && !value.hasPrefix("#") {
                // Inline content we can't extend safely; leave the file alone.
                return yaml
            }
            all.insert(contentsOf: lines(of: block).dropLast(), at: header + 1)
        } else {
            all.append("\(key):")
            all.append(contentsOf: lines(of: block).dropLast())
        }
        return all.joined(separator: "\n") + "\n"
    }

    // MARK: Line helpers

    static func lines(of yaml: String) -> [String] {
        yaml.components(separatedBy: "\n")
    }

    static func topLevelHeaderIndex(of key: String, in all: [String]) -> Int? {
        all.firstIndex { line in
            guard line.hasPrefix("\(key):") else { return false }
            let rest = line.dropFirst(key.count + 1)
            return rest.isEmpty || rest.first == " " || rest.first == "\t"
        }
    }

    /// Indices of the lines inside top-level key, not including its header.
    static func sectionRange(of key: String, in all: [String]) -> Range<Int>? {
        guard let header = topLevelHeaderIndex(of: key, in: all) else { return nil }
        var end = all.count
        var index = header + 1
        while index < all.count {
            let line = all[index]
            if let first = line.first, !first.isWhitespace, first != "#" {
                end = index
                break
            }
            index += 1
        }
        return (header + 1)..<end
    }

    /// Direct child keys of top-level mapping key (keys at the section's smallest indent).
    static func childKeys(of key: String, in yaml: String) -> Set<String> {
        let all = lines(of: yaml)
        guard let range = sectionRange(of: key, in: all) else { return [] }
        var entries: [(indent: Int, name: String)] = []
        for index in range {
            let line = all[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("- ") { continue }
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let after = trimmed[trimmed.index(after: colon)...]
            guard after.isEmpty || after.first == " " || after.first == "\t" else { continue }
            let indent = line.prefix(while: { $0 == " " }).count
            let name = String(trimmed[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            entries.append((indent, name))
        }
        guard let childIndent = entries.map(\.indent).min() else { return [] }
        return Set(entries.filter { $0.indent == childIndent }.map(\.name))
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
        auth: ["claude-subscription", "anthropic"]
        description: Claude Code CLI
    secrets:
      - id: claude-subscription
        kind: claude-subscription
        env: CLAUDE_CODE_OAUTH_TOKEN
        header: authorization
        prefix: "Bearer "
        hosts: ["api.anthropic.com"]
        optional: true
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
        secrets: ["claude-subscription", "anthropic"]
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

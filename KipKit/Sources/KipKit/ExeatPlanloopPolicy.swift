import Foundation
import Yams

// MARK: - Sandbox policy for the local agent

/// Makes sure the sandbox (exeat) that Kip starts itself loads a policy the local agent
/// (planloopd) can use.
///
/// Without --policy, the sandbox daemon loads <state>/policies/claude.yaml, the stock policy
/// that exeat init writes. Shipped exeat policies never list clients, so every frontier model
/// call from planloopd is refused with 403 client_not_allowed. Older or hand-edited policies
/// can also lack the tools sandbox agent that planloopd's agent tools run in.
///
/// Policies are read and written with Yams (libyaml), so every YAML spelling (indentation,
/// flow collections, quoted keys, escapes, block scalars, CRLF) decodes to the same values.
///
/// Rules:
/// - The person's own claude.yaml is never modified.
/// - When claude.yaml already covers the planloopd client (a clients.planloopd entry, or its
///   legacy alias clients.skipperd) and defines the tools agent, the daemon starts with --policy
///   pointing at claude.yaml, the same policy as before.
/// - Otherwise Kip keeps a separate <state>/policies/planloop.yaml: a copy of claude.yaml
///   (or of the stock policy when there is none) with the missing pieces added and every
///   Claude subscription sign-in removed. An existing planloop.yaml is never overwritten, so
///   edits to it are kept.
/// - A generated planloop.yaml is checked (re-parsed and verified free of subscription
///   credentials, and with the sandbox's own policy check when its binary is known) before it
///   is linked into place, so a bad file is never left where every later launch would load it.
/// - If claude.yaml exists but cannot be read as UTF-8 text, cannot be parsed, or is not a
///   mapping, Kip fails closed and writes nothing.
public enum ExeatPlanloopPolicy {
    /// Name of the policy file Kip writes beside the person's own policies.
    public static let managedPolicyFileName = "planloop.yaml"
    /// The policy the sandbox daemon loads by default.
    public static let defaultPolicyFileName = "claude.yaml"
    /// Additional built-in subscription agent policies loaded alongside the primary policy.
    public static let companionPolicyFileNames = ["agy.yaml", "codex.yaml"]
    /// First line of a policy file written by Kip.
    public static let managedHeader = "# Written by Kip: the sandbox policy for the local agent (planloopd)."
    /// The legacy name exeat still accepts for the planloopd client.
    public static let legacyClientAlias = "skipperd"

    /// Checks a candidate policy file. Returns true when the sandbox accepts it.
    public typealias PolicyValidator = @Sendable (_ candidate: URL) -> Bool
    /// Checks a multi-policy list (`exeat policy check --policy <p1> --policy <p2> ...`).
    public typealias MultiPolicyValidator = @Sendable (_ candidates: [URL]) -> Bool

    /// Outcome of preparing a multi-policy list for exeat.
    public enum MultiPolicyPreparationResult: Equatable, Sendable {
        case ready([URL])
        case failed(String)

        public var urls: [URL]? {
            if case .ready(let urls) = self { return urls }
            return nil
        }
    }

    /// Outcome of preparing the sandbox policy.
    public enum PolicyPreparationResult: Equatable, Sendable {
        /// Pass this file to the daemon with --policy.
        case ready(URL)
        /// No safe policy could be prepared. The daemon must not be started, because without
        /// --policy it would load the person's own claude.yaml.
        case failed(String)

        public var url: URL? {
            if case .ready(let url) = self { return url }
            return nil
        }

        var multiResult: MultiPolicyPreparationResult {
            switch self {
            case .ready(let url): return .ready([url])
            case .failed(let reason): return .failed(reason)
            }
        }
    }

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
    /// Returns the file to pass with --policy, or nil when no safe policy could be prepared.
    @discardableResult
    public static func preparePolicy(
        stateDir: URL,
        fileManager: FileManager = .default,
        validator: PolicyValidator? = nil
    ) -> URL? {
        prepare(stateDir: stateDir, fileManager: fileManager, validator: validator).url
    }

    /// Chooses (and if needed writes) the policy file for a sandbox Kip is about to start.
    /// - Parameter validator: optional check run on a generated candidate before it is linked
    ///   into place, on an existing planloop.yaml before it is passed, and on claude.yaml when
    ///   it is passed as is. When it fails, the result is .failed.
    public static func prepare(
        stateDir: URL,
        fileManager: FileManager = .default,
        validator: PolicyValidator? = nil
    ) -> PolicyPreparationResult {
        let defaultURL = defaultPolicyURL(stateDir: stateDir)
        let managedURL = managedPolicyURL(stateDir: stateDir)

        var defaultText: String?
        // attributesOfItem uses lstat, so a dangling symlink counts as an existing file.
        if (try? fileManager.attributesOfItem(atPath: defaultURL.path)) != nil {
            guard let data = try? Data(contentsOf: defaultURL),
                  let text = String(data: data, encoding: .utf8) else {
                // Exists but unreadable or not UTF-8: never replace it with the stock policy.
                return .failed("policies/\(defaultPolicyFileName) exists but cannot be read as text.")
            }
            guard parseRoot(text) != nil else {
                return .failed("policies/\(defaultPolicyFileName) is not a valid YAML mapping.")
            }
            defaultText = text
        }
        if let defaultText, isPlanloopReady(defaultText) {
            if let validator, !validator(defaultURL) {
                return .failed("The sandbox rejected policies/\(defaultPolicyFileName).")
            }
            return .ready(defaultURL)
        }

        if (try? fileManager.attributesOfItem(atPath: managedURL.path)) != nil {
            // Keep whatever is there, including the person's edits, but never hand the daemon
            // a file the sandbox rejects.
            guard let data = try? Data(contentsOf: managedURL),
                  let text = String(data: data, encoding: .utf8),
                  parseRoot(text) != nil else {
                return .failed("policies/\(managedPolicyFileName) cannot be read as a YAML mapping.")
            }
            if let upgraded = addingConnectionProviders(text) {
                // Kip's own file from before connections: add GitHub, Google and search to
                // planloopd's list, through a checked temp file, or keep the old file.
                let temp = managedURL.deletingLastPathComponent()
                    .appendingPathComponent(".planloop.yaml.\(UUID().uuidString)", isDirectory: false)
                if (try? Data(upgraded.utf8).write(to: temp, options: [.atomic])) != nil {
                    try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
                    if validator?(temp) ?? true {
                        _ = try? fileManager.replaceItemAt(managedURL, withItemAt: temp)
                    }
                    try? fileManager.removeItem(at: temp)
                }
            }
            if let validator, !validator(managedURL) {
                return .failed("The sandbox rejected policies/\(managedPolicyFileName).")
            }
            return .ready(managedURL)
        }

        let base = defaultText ?? stockClaudePolicy
        guard let ready = makePlanloopReady(base) else {
            return .failed("The sandbox policy could not be extended for the local agent.")
        }
        guard case .stripped(let stripped, let removedIDs) = Self.stripClaudeSubscription(ready) else {
            return .failed("The sandbox policy could not be rewritten without the Claude subscription sign-in.")
        }
        let basis = defaultText == nil ? "the policy the sandbox ships" : "policies/\(defaultPolicyFileName)"
        var text = managedHeader + "\n"
            + "# Based on \(basis), which is left unchanged.\n"
            + stripped
        guard isPlanloopReady(text), subscriptionFree(text, removedIDs: removedIDs) else {
            return .failed("The generated sandbox policy did not pass Kip's checks.")
        }
        if base.unicodeScalars.contains("\r") {
            text = text.replacingOccurrences(of: "\n", with: "\r\n")
        }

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
                return .failed("The sandbox rejected the policy Kip generated for the local agent.")
            }
            do {
                try fileManager.linkItem(at: temp, to: managedURL)
            } catch {
                guard fileManager.fileExists(atPath: managedURL.path) else {
                    return .failed("policies/\(managedPolicyFileName) could not be written.")
                }
            }
            return .ready(managedURL)
        } catch {
            return .failed("policies/\(managedPolicyFileName) could not be written: \(error.localizedDescription)")
        }
    }

    #if os(macOS)
    /// Probes `exeat daemon --help` (falling back to `exeat --help`) for `--policy-dir`,
    /// which PR #50 added alongside repeatable `--policy`. Older exeat binaries silently keep
    /// only the last `--policy` flag and exit 0, so `policy check` alone is not reliable.
    public static func supportsMultiPolicy(executable: URL, timeout: TimeInterval = 5) -> Bool {
        for args in [["daemon", "--help"], ["--help"]] {
            if let output = runOutput(executable: executable, arguments: args, timeout: timeout),
               output.contains("--policy-dir") {
                return true
            }
        }
        return false
    }

    /// Runs the sandbox's own policy check on a file: exeat policy check --policy <file>.
    public static func exeatPolicyValidator(executable: URL, timeout: TimeInterval = 10) -> PolicyValidator {
        { candidate in
            runPolicyCheck(executable: executable, candidates: [candidate], timeout: timeout)
        }
    }

    /// Verifies multi-policy support via `--policy-dir` help-probe first, then runs
    /// `exeat policy check --policy <p1> --policy <p2> ...` and returns true when exit == 0.
    public static func exeatMultiPolicyValidator(executable: URL, timeout: TimeInterval = 10) -> MultiPolicyValidator {
        { candidates in
            guard !candidates.isEmpty else { return false }
            if candidates.count > 1, !supportsMultiPolicy(executable: executable, timeout: min(timeout, 5)) {
                return false
            }
            return runPolicyCheck(executable: executable, candidates: candidates, timeout: timeout)
        }
    }

    private static func runPolicyCheck(executable: URL, candidates: [URL], timeout: TimeInterval) -> Bool {
        guard !candidates.isEmpty else { return false }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["policy", "check"] + candidates.flatMap { ["--policy", $0.path] }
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

    private static func runOutput(executable: URL, arguments: [String], timeout: TimeInterval) -> String? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        final class DataBox: @unchecked Sendable {
            private let lock = NSLock()
            private var data = Data()
            func append(_ chunk: Data) { lock.withLock { data.append(chunk) } }
            func value() -> Data { lock.withLock { data } }
        }
        let box = DataBox()
        let group = DispatchGroup()
        let outHandle = outPipe.fileHandleForReading
        let errHandle = errPipe.fileHandleForReading
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            box.append(outHandle.readDataToEndOfFile())
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            box.append(errHandle.readDataToEndOfFile())
            group.leave()
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            usleep(20_000)
        }
        if process.isRunning {
            process.terminate()
            return nil
        }
        _ = group.wait(timeout: .now() + 1)
        return String(data: box.value(), encoding: .utf8)
    }
    #endif

    /// Finds present, regular, valid, subscription-free companion policy files (`agy.yaml`, `codex.yaml`).
    /// Symlinks are skipped via `attributesOfItem` (`lstat`) and never followed.
    public static func companionPolicies(
        stateDir: URL,
        fileManager: FileManager = .default
    ) -> [URL] {
        let dir = policiesDirectory(stateDir: stateDir)
        var result: [URL] = []
        for name in companionPolicyFileNames {
            let url = dir.appendingPathComponent(name, isDirectory: false)
            guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
                  (attrs[.type] as? FileAttributeType) == .typeRegular else {
                continue
            }
            guard let data = try? Data(contentsOf: url),
                  let text = String(data: data, encoding: .utf8),
                  parseRoot(text) != nil,
                  subscriptionFree(text) else {
                continue
            }
            result.append(url)
        }
        return result
    }

    #if os(macOS)
    /// Prepares `[primary]` plus validated companion policies (`agy.yaml`, `codex.yaml`), falling
    /// back cleanly to `[primary]` if the exeat binary does not advertise `--policy-dir` or rejects
    /// multiple `--policy` flags.
    public static func prepareMultiPolicy(
        stateDir: URL,
        executable: URL,
        fileManager: FileManager = .default
    ) -> MultiPolicyPreparationResult {
        guard supportsMultiPolicy(executable: executable) else {
            return prepare(stateDir: stateDir, fileManager: fileManager, validator: exeatPolicyValidator(executable: executable))
                .multiResult
        }
        return prepareMultiPolicy(
            stateDir: stateDir,
            fileManager: fileManager,
            validator: exeatPolicyValidator(executable: executable),
            multiValidator: exeatMultiPolicyValidator(executable: executable)
        )
    }
    #endif

    /// Testable multi-policy preparation entrypoint.
    public static func prepareMultiPolicy(
        stateDir: URL,
        fileManager: FileManager = .default,
        validator: PolicyValidator? = nil,
        multiValidator: MultiPolicyValidator? = nil
    ) -> MultiPolicyPreparationResult {
        switch prepare(stateDir: stateDir, fileManager: fileManager, validator: validator) {
        case .failed(let reason):
            return .failed(reason)
        case .ready(let primary):
            let rawCompanions = companionPolicies(stateDir: stateDir, fileManager: fileManager)
            let companions = compatibleCompanions(primary: primary, candidates: rawCompanions)
            guard !companions.isEmpty else {
                return .ready([primary])
            }
            let combined = [primary] + companions
            if let multiValidator {
                if multiValidator(combined) {
                    return .ready(combined)
                }
                if companions.count > 1 {
                    let individuallyValid = companions.filter { multiValidator([primary, $0]) }
                    if !individuallyValid.isEmpty && multiValidator([primary] + individuallyValid) {
                        return .ready([primary] + individuallyValid)
                    }
                }
                return .ready([primary])
            }
            return .ready(combined)
        }
    }

    /// Filters out companion policies whose `secrets` or `hosts` definitions conflict with `primary`.
    private static func compatibleCompanions(primary: URL, candidates: [URL]) -> [URL] {
        guard !candidates.isEmpty,
              let primaryData = try? Data(contentsOf: primary),
              let primaryText = String(data: primaryData, encoding: .utf8),
              let primaryRoot = parseRoot(primaryText) else {
            return candidates
        }
        return candidates.filter { candidate in
            guard let data = try? Data(contentsOf: candidate),
                  let text = String(data: data, encoding: .utf8),
                  let companionRoot = parseRoot(text) else {
                return false
            }
            return !policiesConflict(primaryRoot, companionRoot)
        }
    }

    static func policiesConflict(_ primary: Node, _ companion: Node) -> Bool {
        let primarySecrets = normalizedSecrets(in: primary)
        let companionSecrets = normalizedSecrets(in: companion)
        for (id, cSecret) in companionSecrets {
            if let pSecret = primarySecrets[id], pSecret != cSecret {
                return true
            }
        }
        let primaryHosts = normalizedHosts(in: primary)
        let companionHosts = normalizedHosts(in: companion)
        for (host, cHost) in companionHosts {
            if let pHost = primaryHosts[host], pHost != cHost {
                return true
            }
        }
        return false
    }

    private struct NormalizedSecret: Equatable {
        let env: String
        let alsoEnv: [String]
        let header: String
        let prefix: String
        let hosts: [String]
        let kind: String
        let optional: Bool
    }

    private struct NormalizedHost: Equatable {
        let action: String
        let upstream: String
        let description: String
    }

    private static func normalizedSecrets(in root: Node) -> [String: NormalizedSecret] {
        guard let seq = root["secrets"]?.sequence else { return [:] }
        var map: [String: NormalizedSecret] = [:]
        for item in seq {
            guard let m = item.mapping, let id = stringValue(m["id"]) else { continue }
            let env = stringValue(m["env"]) ?? ""
            let alsoEnv = (m["also_env"]?.sequence ?? []).compactMap(stringValue)
            let header = (stringValue(m["header"]) ?? "").lowercased()
            let prefix = stringValue(m["prefix"]) ?? ""
            let hosts = (m["hosts"]?.sequence ?? []).compactMap { stringValue($0)?.lowercased() }
            let rawKind = stringValue(m["kind"]) ?? ""
            let kind = rawKind.isEmpty ? "api-key" : rawKind
            let optional = m["optional"]?.bool ?? false
            map[id] = NormalizedSecret(
                env: env,
                alsoEnv: alsoEnv,
                header: header,
                prefix: prefix,
                hosts: hosts,
                kind: kind,
                optional: optional
            )
        }
        return map
    }

    private static func normalizedHosts(in root: Node) -> [String: NormalizedHost] {
        guard let seq = root["hosts"]?.sequence else { return [:] }
        var map: [String: NormalizedHost] = [:]
        for item in seq {
            guard let m = item.mapping, let host = stringValue(m["host"])?.lowercased(), !host.hasPrefix("*.") else { continue }
            let action = (stringValue(m["action"]) ?? "").lowercased()
            let upstream = stringValue(m["upstream"]) ?? ""
            let description = stringValue(m["description"]) ?? ""
            map[host] = NormalizedHost(action: action, upstream: upstream, description: description)
        }
        return map
    }

    // MARK: Parsing

    /// Parses yaml with libyaml and returns the root mapping, or nil when the document is not
    /// a mapping (or is empty), is malformed, or has duplicate keys.
    static func parseRoot(_ yaml: String) -> Node? {
        guard let node = try? Yams.compose(yaml: yaml), node.mapping != nil else { return nil }
        return node
    }

    static func serialize(_ node: Node) -> String? {
        try? Yams.serialize(node: node)
    }

    /// A scalar's string value (escapes already decoded). Nil for collections and null.
    static func stringValue(_ node: Node?) -> String? {
        guard let node, case .scalar = node, node.null == nil else { return nil }
        return node.scalar?.string
    }

    static func isNull(_ node: Node?) -> Bool {
        guard let node else { return true }
        if case .scalar = node { return node.null != nil }
        return false
    }

    /// Keys of a mapping, as strings.
    static func keys(of mapping: Node.Mapping) -> [String] {
        mapping.compactMap { stringValue($0.key) }
    }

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
        guard let root = parseRoot(yaml), let section = root[key]?.mapping else { return [] }
        return Set(keys(of: section))
    }

    static func secretIDs(in yaml: String) -> Set<String> {
        guard let root = parseRoot(yaml), let secrets = root["secrets"]?.sequence else { return [] }
        var ids: Set<String> = []
        for item in secrets {
            if let id = stringValue(item["id"]) { ids.insert(id) }
        }
        return ids
    }

    /// A generated file is sound when it parses as a mapping without duplicate keys.
    static func structurallySound(_ yaml: String) -> Bool {
        parseRoot(yaml) != nil
    }

    // MARK: Generation

    /// Returns yaml with a tools agent, the egress credential bindings, and a planloopd
    /// client added wherever they are missing. Returns nil when the file is not a mapping or
    /// uses a shape that cannot be extended safely.
    public static func makePlanloopReady(_ yaml: String) -> String? {
        guard var root = parseRoot(yaml) else { return nil }

        // agents.tools
        if let agents = root["agents"], !isNull(agents) {
            guard agents.mapping != nil else { return nil }
        }
        if root["agents"]?["tools"] == nil {
            guard let tools = try? Yams.compose(yaml: toolsAgentYAML) else { return nil }
            var agents = root["agents"]?.mapping ?? Node.Mapping([])
            agents["tools"] = tools
            root["agents"] = Node.mapping(agents)
        }

        // secrets
        if let secrets = root["secrets"], !isNull(secrets), secrets.sequence == nil { return nil }
        var secrets = root["secrets"]?.sequence ?? Node.Sequence([])
        let present = Set(secrets.compactMap { stringValue($0["id"]) })
        for secret in egressSecrets where !present.contains(secret.id) {
            guard let item = Self.secretItemNode(secret) else { return nil }
            secrets.append(item)
        }
        if !secrets.isEmpty || root["secrets"] != nil {
            root["secrets"] = Node.sequence(secrets)
        }

        // clients.planloopd
        if let clients = root["clients"], !isNull(clients), clients.mapping == nil { return nil }
        let clients = root["clients"]?.mapping
        let clientKeys = clients.map { keys(of: $0) } ?? []
        if !clientKeys.contains("planloopd") && !clientKeys.contains(legacyClientAlias) {
            guard let entry = try? Yams.compose(yaml: planloopdClientYAML) else { return nil }
            var updated = clients ?? Node.Mapping([])
            updated["planloopd"] = entry
            root["clients"] = Node.mapping(updated)
        }
        return serialize(root)
    }

    /// The mapping for one egress secret definition (its YAML is written as a list item).
    static func secretItemNode(_ secret: EgressSecret) -> Node? {
        guard let node = try? Yams.compose(yaml: secret.yaml) else { return nil }
        if let seq = node.sequence, seq.count == 1 { return seq[0] }
        return node.mapping != nil ? node : nil
    }

    // MARK: Removing the Claude subscription sign-in

    public enum SubscriptionStripResult {
        case stripped(String, removedIDs: Set<String>)
        /// The policy cannot be rewritten safely; nothing should be written.
        case refused
    }

    static let subscriptionSecretID = "claude-subscription"
    static let subscriptionTokenEnv = "CLAUDE_CODE_OAUTH_TOKEN"

    /// Removes the Claude subscription sign-in from a policy Kip writes, so Claude uses
    /// ANTHROPIC_API_KEY only. The person's own claude.yaml is never changed.
    ///
    /// A secret counts as a subscription secret when its id is claude-subscription, its kind is
    /// claude-subscription, or its env or also_env names CLAUDE_CODE_OAUTH_TOKEN. Those secrets
    /// are removed, and so is every reference to their ids in agents' auth lists and in hosts'
    /// secrets lists and secret keys.
    ///
    /// When a host's credential list is emptied: it stays empty only if the host's own action is
    /// plainly "deny"; an api.anthropic.com host whose action is "allow" or "ask" is bound to the
    /// anthropic API key instead; anything else (other hosts, missing or non-string action) is
    /// refused.
    public static func stripClaudeSubscription(_ yaml: String) -> SubscriptionStripResult {
        guard var root = parseRoot(yaml) else { return .refused }
        var removedIDs: Set<String> = [subscriptionSecretID]
        var hostsNeedingAnthropic = false

        // secrets
        if let secretsNode = root["secrets"], !isNull(secretsNode) {
            guard let secrets = secretsNode.sequence else { return .refused }
            var kept = Node.Sequence([])
            for item in secrets {
                guard let fields = item.mapping else { return .refused }
                let id = stringValue(fields["id"])
                var alsoEnv: [String] = []
                if let also = fields["also_env"], !isNull(also) {
                    if let list = also.sequence {
                        for v in list {
                            guard let s = stringValue(v) else { return .refused }
                            alsoEnv.append(s)
                        }
                    } else if let s = stringValue(also) {
                        alsoEnv.append(s)
                    } else {
                        return .refused
                    }
                }
                let isSubscription = id == subscriptionSecretID
                    || stringValue(fields["kind"]) == subscriptionSecretID
                    || stringValue(fields["env"]) == subscriptionTokenEnv
                    || alsoEnv.contains(subscriptionTokenEnv)
                if isSubscription {
                    guard let id, !id.isEmpty else { return .refused }
                    removedIDs.insert(id)
                } else {
                    kept.append(item)
                }
            }
            root["secrets"] = Node.sequence(kept)
        }

        // agents.*.auth
        if let agentsNode = root["agents"], !isNull(agentsNode) {
            guard var agents = agentsNode.mapping else { return .refused }
            for (key, value) in Array(agents) {
                guard var agent = value.mapping, let auth = agent["auth"], !isNull(auth) else { continue }
                if let list = auth.sequence {
                    var out = Node.Sequence([])
                    for v in list {
                        if let s = stringValue(v), removedIDs.contains(s) { continue }
                        out.append(v)
                    }
                    agent["auth"] = Node.sequence(out)
                } else if let s = stringValue(auth), removedIDs.contains(s) {
                    agent["auth"] = Node.sequence(Node.Sequence([]))
                }
                agents[key] = Node.mapping(agent)
            }
            root["agents"] = Node.mapping(agents)
        }

        // hosts
        if let hostsNode = root["hosts"], !isNull(hostsNode) {
            guard let hosts = hostsNode.sequence else { return .refused }
            var out = Node.Sequence([])
            for item in hosts {
                guard var host = item.mapping else { return .refused }
                let hostName = stringValue(host["host"])
                let actionNode = host["action"]
                let action = stringValue(actionNode)

                var emptied = false
                if let secrets = host["secrets"], !isNull(secrets) {
                    guard let list = secrets.sequence else { return .refused }
                    var kept = Node.Sequence([])
                    for v in list {
                        if let s = stringValue(v), removedIDs.contains(s) { continue }
                        kept.append(v)
                    }
                    if kept.isEmpty && !list.isEmpty { emptied = true }
                    host["secrets"] = Node.sequence(kept)
                } else if host["secrets"] != nil {
                    // secrets: with no value is an empty credential list already; leave it,
                    // the final guard refuses it unless the action is deny.
                }
                var scalarRemoved = false
                if let secret = host["secret"], !isNull(secret) {
                    guard let s = stringValue(secret) else { return .refused }
                    if removedIDs.contains(s) { scalarRemoved = true }
                }

                if emptied || scalarRemoved {
                    if Self.plainlyDenied(Node.mapping(host)) {
                        if scalarRemoved { host["secret"] = nil }
                    } else if hostName == "api.anthropic.com", action == "allow" || action == "ask" || action == "deny" {
                        // action deny with a non-deny route is not plainly denied.
                        if emptied { host["secrets"] = Node.sequence(Node.Sequence(["anthropic"])) }
                        if scalarRemoved { host["secret"] = "anthropic" }
                        hostsNeedingAnthropic = true
                    } else {
                        return .refused
                    }
                }
                out.append(Node.mapping(host))
            }
            root["hosts"] = Node.sequence(out)
        }

        if hostsNeedingAnthropic {
            guard let anthropic = egressSecrets.first(where: { $0.id == "anthropic" }),
                  let item = Self.secretItemNode(anthropic) else { return .refused }
            var secrets = root["secrets"]?.sequence ?? Node.Sequence([])
            if !secrets.contains(where: { stringValue($0["id"]) == "anthropic" }) {
                secrets.append(item)
                root["secrets"] = Node.sequence(secrets)
            }
        }

        guard let text = serialize(root) else { return .refused }
        guard subscriptionFree(text, removedIDs: removedIDs) else { return .refused }
        return .stripped(text, removedIDs: removedIDs)
    }

    /// True only when a host is denied on every path: its own action is plainly "deny" and it
    /// either has no routes (or an empty routes list) or every route is a mapping whose own
    /// action is plainly "deny". A matching route's allow/ask overrides the host's deny in exeat,
    /// so such a host can still pass requests through with no credential.
    static func plainlyDenied(_ hostNode: Node) -> Bool {
        guard let host = hostNode.mapping, stringValue(host["action"]) == "deny" else { return false }
        guard let routes = host["routes"] else { return true }
        if isNull(routes) { return false }
        guard let list = routes.sequence else { return false }
        return list.allSatisfy { route in
            route.mapping != nil && stringValue(route["action"]) == "deny"
        }
    }

    /// Final fail-closed guard, on the re-parsed document: no subscription secret, token
    /// variable, removed custom id, or emptied credential list on a host whose action is not
    /// plainly deny.
    public static func subscriptionFree(_ yaml: String, removedIDs: Set<String> = ["claude-subscription"]) -> Bool {
        guard let root = parseRoot(yaml) else { return false }
        var ids = removedIDs
        ids.insert(subscriptionSecretID)

        func walk(_ node: Node) -> Bool {
            switch node {
            case .scalar(let scalar):
                let s = scalar.string
                if s.contains(subscriptionSecretID) || s.contains(subscriptionTokenEnv) { return false }
                if ids.contains(s) { return false }
                return true
            case .sequence(let seq):
                return seq.allSatisfy { walk($0) }
            case .mapping(let map):
                return map.allSatisfy { walk($0.key) && walk($0.value) }
            case .alias:
                return false
            }
        }
        guard walk(root) else { return false }

        if let hostsNode = root["hosts"], !isNull(hostsNode) {
            guard let hosts = hostsNode.sequence else { return false }
            for item in hosts {
                guard let host = item.mapping else { return false }
                let denied = plainlyDenied(item)
                if let secrets = host["secrets"], !isNull(secrets) {
                    guard let list = secrets.sequence else { return false }
                    if list.isEmpty && !denied { return false }
                } else if host["secrets"] != nil {
                    // secrets: with no value
                    if !denied { return false }
                }
                if let secret = host["secret"], isNull(secret), !denied { return false }
            }
        }
        return true
    }

    // MARK: Blocks (exeat policy schema, docs/API.md "Policy")

    /// The tools agent, as a mapping.
    static let toolsAgentYAML = """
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
            also_env: [CODEX_API_KEY]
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
            header: x-goog-api-key
            hosts: ["generativelanguage.googleapis.com"]
            optional: true

        """),
    ]

    /// The models planloopd's client rule listed before it also listed connections and search.
    static let olderModelProviders = ["anthropic", "openai", "xai", "groq", "openrouter", "gemini"]
    /// What planloopd reaches besides models: GitHub and Google (Gmail and Calendar) through
    /// exeat's connections, and web search. Without them exeat refuses those calls.
    static let connectionProviders = ["github", "google", "tavily", "exa", "brave"]

    /// planloopd's providers in a policy (or its legacy alias's), or nil when there's no such
    /// list.
    static func planloopdProviders(_ yaml: String) -> [String]? {
        guard let clients = parseRoot(yaml)?["clients"] else { return nil }
        let entry = clients["planloopd"] ?? clients[legacyClientAlias]
        return entry?["providers"]?.sequence?.compactMap { stringValue($0) }
    }

    /// A planloop.yaml Kip wrote before connections, its planloopd providers still exactly the
    /// six models Kip put there, with the connection providers added. Only that one list
    /// changes, in place, found by where the parser saw its last item, so the person's other
    /// edits and comments stay. Works for both `[a, b]` and `- a` lists. nil when the file
    /// isn't Kip's, the list was changed, or there's nothing to add.
    public static func addingConnectionProviders(_ text: String) -> String? {
        guard text.hasPrefix(managedHeader),
              let clients = parseRoot(text)?["clients"] else { return nil }
        let entry = clients["planloopd"] ?? clients[legacyClientAlias]
        guard let providers = entry?["providers"]?.sequence,
              providers.compactMap({ stringValue($0) }) == olderModelProviders,
              let mark = providers.last?.mark else { return nil }
        var lines = text.components(separatedBy: "\n")
        let row = mark.line - 1
        guard lines.indices.contains(row) else { return nil }
        let line = lines[row]
        let crlf = line.hasSuffix("\r") ? "\r" : ""
        if providers.style == .flow {
            // Add the names just before the "]" that follows the last item.
            let start = line.index(line.startIndex, offsetBy: min(max(mark.column - 1, 0), line.count))
            guard let close = line[start...].firstIndex(of: "]") else { return nil }
            lines[row] = String(line[..<close]) + ", " + connectionProviders.joined(separator: ", ") + String(line[close...])
        } else {
            // A "- gemini" line: the new items go right after it, at the same indent.
            let indent = String(line.prefix { $0 == " " })
            guard line.dropFirst(indent.count).hasPrefix("-") else { return nil }
            lines.insert(contentsOf: connectionProviders.map { indent + "- " + $0 + crlf }, at: row + 1)
        }
        let replaced = lines.joined(separator: "\n")
        guard planloopdProviders(replaced) == olderModelProviders + connectionProviders else { return nil }
        return replaced
    }

    /// The planloopd client. No daily caps, so a fresh install is not stopped mid-day;
    /// the person can add daily_token_cap or daily_cost_cap_usd in planloop.yaml.
    /// The planloopd client entry, as a mapping.
    static let planloopdClientYAML = """
        providers: [anthropic, openai, xai, groq, openrouter, gemini, github, google, tavily, exa, brave]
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
        description: Local model server on this Mac. Only a local run may use it, and only this one port.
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

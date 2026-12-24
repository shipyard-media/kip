import Foundation
import Yams

// MARK: - Bringing an older Mac's sandbox policy up to date

/// A Mac that Kip set up earlier keeps the sandbox policy Kip wrote then, and Kip never
/// rewrites it on its own, so things added since (GitHub, Google, web search, connectors) stay off
/// for the local agent (kip#114, kip#118). The Doctor notices and offers Update, which adds
/// only the missing providers to the agent's rule in Kip's own `planloop.yaml`. Nothing else in
/// the file changes: caps, comments and the person's own edits stay as they are. The list of
/// allowed models is brought up to date too, but only while it's word for word one Kip wrote
/// (kip#195); a list the person changed stays theirs.
public enum PolicyUpgrade {
    /// What the local agent's rule should allow. Only the ones this Mac's sandbox accepts are
    /// ever added (`exeat policy check` decides), so a newer Kip with an older sandbox is safe.
    public static let wantedProviders = [
        "anthropic", "openai", "xai", "groq", "openrouter", "gemini",
        "github", "google", "tavily", "exa", "brave", "mcp",
    ]

    /// The ones that look things up on the web (kip#201).
    static let searchProviders: Set<String> = ["tavily", "exa", "brave"]

    /// The local agent's providers in a policy, or nil when it has no such rule.
    public static func planloopdProviders(in yaml: String) -> [String]? {
        guard let root = ExeatPlanloopPolicy.parseRoot(yaml),
              let clients = root["clients"]?.mapping else { return nil }
        let entry = clients["planloopd"] ?? clients[ExeatPlanloopPolicy.legacyClientAlias]
        guard let entry, entry.mapping != nil else { return nil }
        guard let list = entry["providers"]?.sequence else { return [] }
        return list.compactMap { ExeatPlanloopPolicy.stringValue($0) }
    }

    /// The wanted providers a policy's local-agent rule lacks, in `wantedProviders` order.
    /// Empty when there is nothing to add or no rule to add them to.
    public static func missingProviders(in yaml: String) -> [String] {
        guard let have = planloopdProviders(in: yaml) else { return [] }
        let present = Set(have)
        return wantedProviders.filter { !present.contains($0) }
    }

    /// Whether Kip wrote the file (and so may add to it). The person's own claude.yaml is
    /// never changed.
    public static func isKipsOwn(_ yaml: String) -> Bool {
        yaml.hasPrefix(ExeatPlanloopPolicy.managedHeader)
    }

    /// The file with `providers` appended to the local agent's one-line `providers: [...]`
    /// list, touching no other line. nil when the list isn't written that way, or when the
    /// result would read as anything but the same policy with those providers added.
    public static func adding(_ providers: [String], to yaml: String) -> String? {
        guard !providers.isEmpty, let before = planloopdProviders(in: yaml) else { return nil }
        let toAdd = providers.filter { !before.contains($0) }
        guard !toAdd.isEmpty else { return nil }
        guard toAdd.allSatisfy({ $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } }) else { return nil }

        var lines = yaml.components(separatedBy: "\n")
        guard let line = providersLineIndex(in: lines) else { return nil }
        let text = lines[line]
        guard let close = text.lastIndex(of: "]") else { return nil }
        let after = text[text.index(after: close)...]
        // Only a trailing comment may follow the list.
        let rest = after.trimmingCharacters(in: .whitespaces)
        guard rest.isEmpty || rest.hasPrefix("#") else { return nil }
        guard let open = text.firstIndex(of: "["), open < close else { return nil }
        let inside = text[text.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
        let joined = (inside.isEmpty ? "" : inside + ", ") + toAdd.joined(separator: ", ")
        lines[line] = String(text[...open]) + joined + String(text[close...])
        let updated = lines.joined(separator: "\n")

        // The same policy, with those providers added, and nothing else changed.
        guard planloopdProviders(in: updated) == before + toAdd,
              let oldRoot = ExeatPlanloopPolicy.parseRoot(yaml),
              let newRoot = ExeatPlanloopPolicy.parseRoot(updated),
              withoutPlanloopdProviders(oldRoot) == withoutPlanloopdProviders(newRoot)
        else { return nil }
        return updated
    }

    /// The local agent's allowed models in a policy, or nil when it has no such rule.
    static func planloopdModels(in yaml: String) -> [String]? {
        guard let clients = ExeatPlanloopPolicy.parseRoot(yaml)?["clients"]?.mapping else { return nil }
        let entry = clients["planloopd"] ?? clients[ExeatPlanloopPolicy.legacyClientAlias]
        return entry?["models"]?.sequence?.compactMap { ExeatPlanloopPolicy.stringValue($0) }
    }

    /// Whether the allowed models are still the ones an earlier Kip wrote.
    static func hasEarlierModels(_ yaml: String) -> Bool {
        planloopdModels(in: yaml) == ExeatPlanloopPolicy.earlierAllowedModels
    }

    /// The file with today's allowed models in place of the ones an earlier Kip wrote. The list
    /// may run over several lines. nil when it's the person's own, isn't written as `[...]`, or
    /// when anything else would read differently.
    static func updatingModels(in yaml: String) -> String? {
        guard hasEarlierModels(yaml) else { return nil }
        var lines = yaml.components(separatedBy: "\n")
        guard let first = listLineIndex("models", in: lines),
              let last = lines[first...].firstIndex(where: { $0.contains("]") }),
              let open = lines[first].firstIndex(of: "["),
              let close = lines[last].lastIndex(of: "]") else { return nil }
        let list = ExeatPlanloopPolicy.allowedModels.map { "\"\($0)\"" }.joined(separator: ", ")
        lines.replaceSubrange(first...last, with: [String(lines[first][...open]) + list + String(lines[last][close...])])
        let updated = lines.joined(separator: "\n")
        guard planloopdModels(in: updated) == ExeatPlanloopPolicy.allowedModels,
              let oldRoot = ExeatPlanloopPolicy.parseRoot(yaml),
              let newRoot = ExeatPlanloopPolicy.parseRoot(updated),
              withoutPlanloopd("models", oldRoot) == withoutPlanloopd("models", newRoot)
        else { return nil }
        return updated
    }

    /// The line `providers: [...]` inside `clients:` › `planloopd:` (or its old name).
    static func providersLineIndex(in lines: [String]) -> Int? { listLineIndex("providers", in: lines) }

    /// The line where `<key>: [` starts inside `clients:` › `planloopd:` (or its old name).
    static func listLineIndex(_ key: String, in lines: [String]) -> Int? {
        let listKey = key + ":"
        func indent(_ s: String) -> Int { s.prefix { $0 == " " }.count }
        func isBlankOrComment(_ s: String) -> Bool {
            let t = s.trimmingCharacters(in: .whitespaces)
            return t.isEmpty || t.hasPrefix("#")
        }
        guard let clients = lines.firstIndex(where: { $0.hasPrefix("clients:") && $0.dropFirst(8).trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
        var i = clients + 1
        var entry: Int?
        while i < lines.count {
            let line = lines[i]
            if !isBlankOrComment(line) {
                if indent(line) == 0 { break }
                let key = line.trimmingCharacters(in: .whitespaces)
                if key == "planloopd:" || key == "\(ExeatPlanloopPolicy.legacyClientAlias):" {
                    entry = i
                    break
                }
            }
            i += 1
        }
        guard let entry else { return nil }
        let entryIndent = indent(lines[entry])
        var j = entry + 1
        var found: Int?
        while j < lines.count {
            let line = lines[j]
            if !isBlankOrComment(line) {
                if indent(line) <= entryIndent { break }
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix(listKey) {
                    guard found == nil else { return nil }
                    let value = trimmed.dropFirst(listKey.count).trimmingCharacters(in: .whitespaces)
                    guard value.hasPrefix("[") else { return nil }
                    found = j
                }
            }
            j += 1
        }
        return found
    }

    /// The policy with the local agent's providers taken out, to compare two versions.
    static func withoutPlanloopdProviders(_ root: Node) -> Node { withoutPlanloopd("providers", root) }

    /// The policy with one of the local agent's lists taken out, to compare two versions.
    static func withoutPlanloopd(_ list: String, _ root: Node) -> Node {
        var root = root
        guard var clients = root["clients"]?.mapping else { return root }
        for name in ["planloopd", ExeatPlanloopPolicy.legacyClientAlias] {
            guard let entry = clients[name]?.mapping else { continue }
            let kept: [(Node, Node)] = entry
                .filter { ExeatPlanloopPolicy.stringValue($0.key) != list }
                .map { ($0.key, $0.value) }
            clients[name] = Node.mapping(Node.Mapping(kept))
        }
        root["clients"] = Node.mapping(clients)
        return root
    }
}

#if os(macOS)
public extension PolicyUpgrade {
    /// What Update would do on this Mac: Kip's own policy file and the providers this Mac's
    /// sandbox accepts that it lacks. nil when there's nothing to do.
    struct Plan: Equatable, Sendable {
        public var file: URL
        public var providers: [String]
        /// The allowed models are an earlier Kip's and can be brought up to date.
        public var models = false

        /// What the update brings, for the Doctor's words.
        public var brings: [String] { providers + (models ? ["models"] : []) }
    }

    /// Only the allowed models, for a key that was just saved: nil when there's nothing to do.
    static func modelsPlan(stateDir: URL, fileManager: FileManager = .default) -> Plan? {
        let file = ExeatPlanloopPolicy.managedPolicyURL(stateDir: stateDir)
        guard let data = fileManager.contents(atPath: file.path),
              let yaml = String(data: data, encoding: .utf8),
              isKipsOwn(yaml), updatingModels(in: yaml) != nil else { return nil }
        return Plan(file: file, providers: [], models: true)
    }

    /// Only the web search services, for a search key that was just saved: nil when there's
    /// nothing to do. `apply` checks the result with the sandbox, as always.
    static func searchPlan(stateDir: URL, fileManager: FileManager = .default) -> Plan? {
        let file = ExeatPlanloopPolicy.managedPolicyURL(stateDir: stateDir)
        guard let data = fileManager.contents(atPath: file.path),
              let yaml = String(data: data, encoding: .utf8),
              isKipsOwn(yaml) else { return nil }
        let missing = missingProviders(in: yaml).filter { searchProviders.contains($0) }
        return missing.isEmpty ? nil : Plan(file: file, providers: missing)
    }

    /// Looks at Kip's own policy and checks each missing provider with the sandbox's policy
    /// check, one at a time, on a copy next to it. Runs `exeat policy check` a few times, so
    /// callers keep the answer until the file or the sandbox changes.
    static func plan(stateDir: URL, executable: URL, fileManager: FileManager = .default) -> Plan? {
        let file = ExeatPlanloopPolicy.managedPolicyURL(stateDir: stateDir)
        guard let data = fileManager.contents(atPath: file.path),
              let yaml = String(data: data, encoding: .utf8),
              isKipsOwn(yaml) else { return nil }
        let missing = missingProviders(in: yaml)
        let models = updatingModels(in: yaml) != nil
        guard !missing.isEmpty || models else { return nil }
        let check = ExeatPlanloopPolicy.exeatPolicyValidator(executable: executable)
        var accepted: [String] = []
        for provider in missing {
            guard let candidate = adding(accepted + [provider], to: yaml),
                  let ok = try? withTemporaryCopy(candidate, beside: file, fileManager: fileManager, check),
                  ok else { continue }
            accepted.append(provider)
        }
        return accepted.isEmpty && !models ? nil : Plan(file: file, providers: accepted, models: models)
    }

    /// Applies a plan: keeps the old file as `planloop.yaml.before-update`, checks the new one
    /// with the sandbox, then moves it into place. False when anything doesn't check out; the
    /// file is then left as it was.
    static func apply(_ plan: Plan, executable: URL, fileManager: FileManager = .default) -> Bool {
        guard let data = fileManager.contents(atPath: plan.file.path),
              let yaml = String(data: data, encoding: .utf8),
              isKipsOwn(yaml) else { return false }
        var updated = yaml
        if !plan.providers.isEmpty {
            guard let added = adding(plan.providers, to: updated) else { return false }
            updated = added
        }
        if plan.models {
            guard let fresh = updatingModels(in: updated) else { return false }
            updated = fresh
        }
        let check = ExeatPlanloopPolicy.exeatPolicyValidator(executable: executable)
        let dir = plan.file.deletingLastPathComponent()
        let temp = dir.appendingPathComponent(".planloop.yaml.update.\(UUID().uuidString)")
        do {
            try Data(updated.utf8).write(to: temp, options: [.atomic])
            try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
            guard check(temp) else {
                try? fileManager.removeItem(at: temp)
                return false
            }
            let backup = dir.appendingPathComponent(ExeatPlanloopPolicy.managedPolicyFileName + ".before-update")
            try? fileManager.removeItem(at: backup)
            try fileManager.copyItem(at: plan.file, to: backup)
            _ = try fileManager.replaceItemAt(plan.file, withItemAt: temp)
            return true
        } catch {
            try? fileManager.removeItem(at: temp)
            return false
        }
    }

    private static func withTemporaryCopy(
        _ text: String,
        beside file: URL,
        fileManager: FileManager,
        _ check: ExeatPlanloopPolicy.PolicyValidator
    ) throws -> Bool {
        let temp = file.deletingLastPathComponent()
            .appendingPathComponent(".planloop.yaml.check.\(UUID().uuidString)")
        try Data(text.utf8).write(to: temp, options: [.atomic])
        defer { try? fileManager.removeItem(at: temp) }
        return check(temp)
    }
}
#endif

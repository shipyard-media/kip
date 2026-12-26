import Foundation

/// What the agent is doing, in plain words, from the name of the tool it's using
/// (`exeat.read` becomes "Reading a file"). Kip never shows a tool's own name: people
/// shouldn't need to know what the agent is built from.
public enum ToolLabel {
    /// A short phrase for a caption under the conversation: "Reading a file". `agent` is the
    /// coding agent a project job went to ("Grok Build"), named because people pick and pay for
    /// those themselves: "Grok Build is working on your project".
    public static func describe(_ tool: String, agent: String? = nil) -> String {
        let name = tool.lowercased()
        // The part after the last dot or "__" (MCP tools come as `server__tool`).
        let verb = name.components(separatedBy: CharacterSet(charactersIn: ".")).last?
            .components(separatedBy: "__").last ?? name

        if CommandAsk.isTool(tool) {
            return String(localized: "Running a command on your Mac")
        }
        // Apple Contacts, Notes and Reminders on the Mac. Checked before the general verbs:
        // reminders.list is not "Searching files", and Kip's own reminders are schedule.*.
        if let apple = AppleConnectionAsk.activity(tool) {
            return apple
        }
        // An online service from the list: notion.search is not "Searching files".
        if let service = Connector.service(ofTool: tool) {
            return String(localized: "Using \(service)")
        }
        // Skill tools live on the memory server too (musterbook.skills.write), so they are
        // checked first: saving a skill is not saving to memory.
        if let skill = skillAction(name) {
            switch skill {
            case .save: return String(localized: "Saving a skill")
            case .delete: return String(localized: "Deleting a skill")
            case .lookUp: return String(localized: "Looking up a skill")
            case .use: return String(localized: "Using a skill")
            case .page: return String(localized: "Making the page")
            }
        }
        if name.hasPrefix("memory") || name.contains("musterbook") || verb.hasPrefix("memory") {
            switch true {
            case verb.contains("delete"), verb.contains("remove"), verb.contains("forget"):
                return String(localized: "Forgetting something")
            case verb.contains("write"), verb.contains("append"), verb.contains("save"):
                return String(localized: "Saving to memory")
            default:
                return String(localized: "Checking its memory")
            }
        }
        if name == "user.show" {
            return String(localized: "Showing you what it made")
        }
        if name == "preview.check" {
            return String(localized: "Trying it out on your Mac")
        }
        if isPhoto(name) {
            return String(localized: "Looking at a photo again")
        }
        if name == "user.show_cart" || name == "user__show_cart" {
            return String(localized: "Showing you the cart")
        }
        // Kip's own browser: `exeat.browser_open`, or `browser__open` as the model calls it.
        if verb.hasPrefix("browser_") || name.hasPrefix("browser__") {
            let action = verb.hasPrefix("browser_") ? String(verb.dropFirst("browser_".count)) : verb
            switch action {
            case "open": return String(localized: "Opening a web page")
            case "click", "type", "select": return String(localized: "Using a website")
            case "screenshot": return String(localized: "Taking a picture of a page")
            default: return String(localized: "Looking at a web page")
            }
        }
        // A store's own catalog and cart: `exeat.shop_search`, or `shop__search` as the model calls it.
        if verb.hasPrefix("shop_") || name.hasPrefix("shop__") {
            let action = verb.hasPrefix("shop_") ? String(verb.dropFirst("shop_".count)) : verb
            return action == "cart"
                ? String(localized: "Filling the cart")
                : String(localized: "Searching a store")
        }
        if name.hasPrefix("user.") {
            return verb == "notify"
                ? String(localized: "Letting you know")
                : String(localized: "Asking you")
        }
        if name.hasPrefix("schedule.") || name.hasPrefix("schedule__") {
            switch verb {
            case "list": return String(localized: "Checking your reminders")
            case "cancel": return String(localized: "Cancelling a reminder")
            default: return String(localized: "Setting a reminder")
            }
        }
        if name.contains("google") {
            // Gmail and Google Calendar: google.mail_search, google__calendar_create.
            switch verb {
            case "mail_draft": return String(localized: "Writing a draft email")
            case "mail_send": return String(localized: "Sending an email")
            case "mail_trash": return String(localized: "Moving an email to the trash")
            case "calendar_create": return String(localized: "Adding to your calendar")
            case "calendar_update": return String(localized: "Changing an event")
            case "calendar_delete": return String(localized: "Deleting an event")
            case let v where v.hasPrefix("mail_"): return String(localized: "Checking your mail")
            case let v where v.hasPrefix("calendar_"): return String(localized: "Checking your calendar")
            default: break
            }
        }
        if verb.contains("fetch") || verb.contains("browse") || name == "web.get" {
            return String(localized: "Reading a web page")
        }
        if name == "web.search" {
            return String(localized: "Searching the web")
        }
        if name.hasPrefix("web.") {
            return String(localized: "Using a website")
        }
        switch verb {
        case "read", "cat", "view", "open":
            return String(localized: "Reading a file")
        case "write", "edit", "patch", "apply_patch", "create":
            return String(localized: "Editing a file")
        case "glob", "grep", "search", "find", "ls", "list":
            return String(localized: "Searching files")
        case "exec", "shell", "bash", "command", "sh":
            return String(localized: "Running a command")
        case "install":
            return String(localized: "Installing software")
        case "run":
            if let agent, !agent.isEmpty {
                return String(localized: "\(agent) is working on your project")
            }
            return String(localized: "Working on your project")
        default:
            return String(localized: "Using a tool")
        }
    }

    /// photos.open, photos__open: Kip looks at a photo from earlier in the conversation.
    static func isPhoto(_ tool: String) -> Bool {
        let name = tool.lowercased()
        return name.hasPrefix("photos.") || name.hasPrefix("photos__")
    }

    /// What a skill tool does. Nil when the tool isn't about skills.
    enum SkillAction { case lookUp, use, page, save, delete }

    /// musterbook.skills.write, musterbook__skills_delete, skills.find: the skill tools,
    /// named by the "skills" (or "skill") part of the tool name.
    static func skillAction(_ tool: String) -> SkillAction? {
        let parts = tool.lowercased().components(separatedBy: CharacterSet(charactersIn: "._-"))
        guard let i = parts.firstIndex(where: { $0 == "skills" || $0 == "skill" }) else { return nil }
        let words = parts[(i + 1)...].filter { !$0.isEmpty }
        // Kip's own two: skill.open reads one to use it, and skill.page makes what it makes.
        if words == ["open"] { return .use }
        if words == ["page"] { return .page }
        let action = words.joined(separator: "_")
        if ["write", "save", "update", "create", "add"].contains(where: action.contains) { return .save }
        if ["delete", "remove", "forget"].contains(where: action.contains) { return .delete }
        return .lookUp
    }

    /// A page that needs files from other websites (kip#233).
    static var pageFiles: String { String(localized: "Loading files from other websites") }

    /// What an approval card says, in plain words: a phrase for what the agent wants to do and,
    /// when there is one, what it's about. The agent labels its asks `tool: target`
    /// ("exeat.read: README.md"), which becomes "Reading a file" and "README.md". The sandbox's
    /// own labels ("connect api.github.com", "open linkedin.com", "git push") become plain words
    /// the same way.
    public static func approval(tool: String?, label: String?) -> (title: String, target: String?) {
        let label = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let tool, CommandAsk.isTool(tool) {
            // "Run on Studio: df -h": the command is what it's about.
            let command = label?.range(of: ": ").map { String(label![$0.upperBound...]) }
            return (describe(tool), command)
        }
        if let tool, !tool.isEmpty {
            var target: String?
            if let label, !label.isEmpty, label != tool {
                if label.hasPrefix(tool + ":") {
                    target = String(label.dropFirst(tool.count + 1))
                        .trimmingCharacters(in: .whitespaces)
                } else if !looksLikeToolName(label) {
                    // Already in plain words.
                    return (label, nil)
                }
            }
            // A tool with no title or path gets its whole arguments as the target; the card
            // shows those under it already.
            if let t = target, t.isEmpty || t.hasPrefix("{") || t.hasPrefix("[") {
                target = nil
            }
            return (describe(tool), target)
        }
        guard let label, !label.isEmpty else {
            return (String(localized: "Using a tool"), nil)
        }
        let lower = label.lowercased()
        if lower.hasPrefix("connect ") {
            let host = String(label.dropFirst("connect ".count)).trimmingCharacters(in: .whitespaces)
            return (String(localized: "Connecting to a website"), host.isEmpty ? nil : host)
        }
        // "load files from fonts.net, shopcdn.com for shop.com" (kip#233).
        if lower.hasPrefix("load files from ") {
            let names = label.dropFirst("load files from ".count).components(separatedBy: " for ")[0]
            return (pageFiles, names)
        }
        if lower.hasPrefix("open "), let site = ExeatApproval.plainSite(String(label.dropFirst("open ".count))) {
            // A website the rules don't list: "open linkedin.com".
            return (String(localized: "Opening a website"), site)
        }
        if lower.hasPrefix("install ") {
            // Software for the agent's workspace: "install Node packages vite, three".
            return installing(label: String(label.dropFirst("install ".count)))
        }
        if lower == "git push" || lower.hasPrefix("git push ") {
            return (String(localized: "Sending changes to a code repository"), nil)
        }
        if let colon = label.firstIndex(of: ":"), looksLikeToolName(String(label[..<colon])) {
            let name = String(label[..<colon])
            let rest = String(label[label.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            return (describe(name), rest.isEmpty || rest.hasPrefix("{") ? nil : rest)
        }
        if looksLikeToolName(label) {
            return (describe(label), nil)
        }
        return (label, nil)
    }

    /// The kinds of software exeat names, longest first, so "Rust crates" wins over "Rust".
    private static let softwareKinds = [
        "Node packages", "Python packages", "Rust crates", "Go packages", "System packages", "Rust", "Go",
    ]

    /// An install as one line: "Installing Node packages" and "vite, three", or "Installing
    /// Rust". From what the card knew, or from the label the agent's history keeps.
    public static func installing(_ ask: InstallAsk?) -> (title: String, target: String?) {
        guard let ask else { return (String(localized: "Installing software"), nil) }
        let what = ask.whatInSentence
        if ask.packages.isEmpty {
            if ask.project != nil, !ask.isToolchain {
                return (String(localized: "Installing the project\u{2019}s \(what)"), nil)
            }
            return (String(localized: "Installing \(what)"), nil)
        }
        return (String(localized: "Installing \(what)"), ask.packages.joined(separator: ", "))
    }

    static func installing(label rest: String) -> (title: String, target: String?) {
        let rest = rest.trimmingCharacters(in: .whitespaces)
        if rest.lowercased().hasPrefix("the project") {
            return (String(localized: "Installing \(rest)"), nil)
        }
        for kind in softwareKinds where rest == kind || rest.hasPrefix(kind + " ") {
            let tail = String(rest.dropFirst(kind.count)).trimmingCharacters(in: .whitespaces)
            let what = kind.hasPrefix("System ") ? kind.prefix(1).lowercased() + kind.dropFirst() : kind
            return (String(localized: "Installing \(what)"), tail.isEmpty ? nil : tail)
        }
        return (String(localized: "Installing software"), rest.isEmpty ? nil : rest)
    }

    /// The label the agent's history falls back to when a sandbox request came without one.
    /// It names a building block and says nothing in plain words, so Kip leaves it out.
    static func isPlaceholder(_ label: String?) -> Bool {
        label?.trimmingCharacters(in: .whitespaces).lowercased() == "exeat approval"
    }

    /// `exeat.read`, `musterbook__memory_search`: one word with a dot or `__` in it.
    static func looksLikeToolName(_ text: String) -> Bool {
        guard !text.isEmpty, !text.contains(" ") else { return false }
        guard text.contains(".") || text.contains("__") else { return false }
        return text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-" }
    }
}

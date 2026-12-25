import Foundation

/// What your Mac says when something goes wrong, in words a Kip user knows. The agent on the Mac
/// is built from parts (planloop, exeat, Musterbook) that a Kip user never needs to hear of, so an
/// error that names one of them, a config file, a model alias, a sandbox, a proxy or a status
/// code is replaced by the plain sentence for what happened. Anything else is shown as it is.
public enum AgentWords {
    public static func error(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return String(localized: "Something went wrong.") }
        let l = t.lowercased()
        guard leaks(l) || l.contains(notStarted) else { return t }

        if let refusal = refusalOnTheMac(l) ?? serviceRefusal(t, l) {
            return refusal
        }
        if l.contains("shutting down") || l.contains("stopped before this") {
            return String(localized: "Kip on your Mac was restarting. Try again in a moment.")
        }
        if l.contains("already has a running run") {
            return String(localized: "Kip is still working on your last message. Wait for it to finish, or stop it.")
        }
        if workspaceTrouble(l) {
            return String(localized: "Kip's workspace on your Mac couldn't start. The Doctor in Kip on your Mac shows what it needs.")
        }
        if l.contains("subscription agent") || l.contains("exeat login") || l.contains("not signed in") {
            return String(localized: "Sign in on your Mac to use this model.")
        }
        if l.contains("unknown model alias") {
            return String(localized: "That model isn't set up on your Mac anymore. Pick another model in Kip on your Mac.")
        }
        if l.contains("cap is reached") || l.contains("daily_tokens") || l.contains("daily_cost") {
            return String(localized: "Kip reached today's usage limit. You can raise it in Settings.")
        }
        if l.contains("needs a key") || l.contains("egress") || l.contains("(e1)") || l.contains("never holds keys") {
            return String(localized: "This model needs an account or key that isn't set up yet. Add it in Kip on your Mac.")
        }
        if l.contains("usage limit") || l.contains("cap reached") || l.contains("429") || l.contains("rate limit") {
            return String(localized: "The model's usage limit was reached. Try again later.")
        }
        if l.contains("cannot reach") || l.contains("could not reach") || l.contains("connection refused")
            || l.contains("model error") || l.contains("no model call") {
            return String(localized: "Kip couldn't reach the model. Check that your Mac is awake and the model is running, then try again.")
        }
        if l.contains("config.yaml") || l.contains("planloop init") {
            return String(localized: "Kip's settings on your Mac need attention. Open Kip on your Mac to fix them.")
        }
        if l.contains("unproven") || l.contains("plan step") || l.contains("run stopped") {
            return String(localized: "Kip stopped before it could finish every step. You can ask it to try again.")
        }
        if siteRefused(l) {
            return String(localized: "That site isn't allowed yet, so Kip couldn't open it.")
        }
        return String(localized: "Something went wrong on your Mac. Try again.")
    }

    /// What the Mac says when it didn't start the agent that was to answer.
    private static let notStarted = "couldn't start on this mac"

    /// The Mac itself didn't start the reply, so no model service ever saw the message
    /// (kip#237). An older Mac puts "model server answered 400:" in front of the same words, and
    /// the agent's own name in them ("Claude Code") says nothing about who refused.
    private static func refusalOnTheMac(_ l: String) -> String? {
        if l.contains("the task is"), l.contains("bytes; the limit is") {
            return String(localized: "This chat got too long for Kip to pass on, so your message never left your Mac. Try again, or start a new chat.")
        }
        if l.contains(notStarted) {
            return String(localized: "Kip couldn't start this reply, so your message never left your Mac. Try again, or pick another model.")
        }
        if l.contains("workspace isn't fully set up on this mac") || l.contains("sandbox on this mac isn't running") {
            return String(localized: "Kip's workspace on your Mac couldn't start. The Doctor in Kip on your Mac shows what it needs.")
        }
        if l.contains("isn't added on this mac yet") {
            return String(localized: "What this model runs on isn't added on your Mac yet. Add it under Coding in Kip's settings, or pick another model.")
        }
        if l.contains("subscription agent `agent/") {
            return String(localized: "Sign in on your Mac to use this model.")
        }
        return nil
    }

    /// Whether an error, as shown, is the Mac's own refusal, whose words say what happened. The
    /// card shows them even though sending again can work.
    public static func neverLeftTheMac(_ shown: String) -> Bool {
        shown.lowercased().contains("your message never left your mac")
    }

    /// A model service turned the request down ("model server answered 401: {…}"): say which
    /// service and what to do, never its raw reply (kip#146).
    private static func serviceRefusal(_ text: String, _ l: String) -> String? {
        guard let match = l.range(of: #"answered\s+([1-5][0-9]{2})"#, options: .regularExpression) else { return nil }
        let code = Int(l[match].filter(\.isNumber)) ?? 0
        let service = serviceName(l)
        // A 400 can also mean a bad key (xAI and Gemini answer a wrong key that way); a busy or
        // failing service is never a key problem, whatever its reply mentions.
        let keyProblem = code == 401 || code == 403
            || code == 400 && ["api key", "api_key", "apikey", "authentication", "unauthorized", "permission denied", "invalid x-api-key"].contains(where: l.contains)
        if keyProblem {
            return String(localized: "\(service) didn't accept the key Kip has for it. Check that key in Kip on your Mac, or pick another model.")
        }
        switch code {
        case 429:
            return String(localized: "\(service) says its usage limit was reached. Try again later, or pick another model.")
        case 500...599:
            return String(localized: "\(service) had a problem on its side. Try again in a moment.")
        case 402:
            return String(localized: "\(service) needs credit on its account before it answers. Add it there, or pick another model.")
        default:
            return String(localized: "\(service) turned this request down. Pick another model, or say it a different way.")
        }
    }

    /// The model service named in an error, in the words its users know.
    private static func serviceName(_ l: String) -> String {
        if l.contains("openrouter") { return "OpenRouter" }
        if l.contains("anthropic") || l.contains("claude") { return "Anthropic" }
        if l.contains("x.ai") || l.contains("xai") || l.contains("grok") { return "xAI" }
        if l.contains("openai") || l.contains("gpt") { return "OpenAI" }
        if l.contains("gemini") || l.contains("googleapis") || l.contains("google") { return "Google Gemini" }
        return String(localized: "The model service")
    }

    /// Whether sending the same message again could work after this error, as shown. A refused
    /// key, a sign-in, a limit or a request the service turned down fails the same way again.
    public static func canRetry(_ shown: String) -> Bool {
        let l = shown.lowercased()
        let noUse = ["didn't accept the key", "sign in", "usage limit", "turned this request down", "needs credit",
                     "isn't set up", "isn't added on", "need attention", "needs attention", "isn't allowed", "add it in kip"]
        return !noUse.contains(where: l.contains)
    }

    /// Whether this error, as shown, is one only the person who set up Kip can put right on their
    /// Mac: a key or account that's missing, turned down or out of credit, or a model that isn't
    /// running. A family member hears that it isn't anything they did (kip#202).
    public static func needsTheMac(_ shown: String) -> Bool {
        let l = shown.lowercased()
        return ["own sign-in", "account or key", "didn't accept the key", "needs credit", "sign in on your mac",
                "isn't set up on your mac", "couldn't reach the model", "need attention"].contains(where: l.contains)
    }

    /// What to say when signing a coding agent in fails. A site is never the reason: the page
    /// opens in your own browser.
    public static func signInError(_ text: String, onThisMac: Bool = true) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let l = t.lowercased()
        if workspaceTrouble(l) {
            return String(localized: "The sign-in couldn't start because Kip's workspace isn't ready. The Doctor in Kip's Settings shows what it needs.")
        }
        if l.contains("shutting down") {
            return error(t)
        }
        if l.contains("didn't finish") {
            return String(localized: "The sign-in didn't finish. Try again.")
        }
        if t.isEmpty || leaks(l) || l.contains("sign-in cli") || l.contains("sign-in couldn't start") || l.contains("sign-in couldn't be set up") {
            return onThisMac
                ? String(localized: "The sign-in couldn't start on this Mac. Try again in a moment.")
                : String(localized: "The sign-in couldn't start. Try again in a moment.")
        }
        return t
    }

    /// The workspace, or the container tool under it, couldn't start.
    private static func workspaceTrouble(_ lowercased: String) -> Bool {
        ["container run ", "container refused", "container network", "no container backend",
         "network is not prepared", "setup-firewall", "docker run", "coding agents aren't available"].contains(where: lowercased.contains)
    }

    /// A site was really refused, rather than an error that only mentions the way out.
    private static func siteRefused(_ lowercased: String) -> Bool {
        if lowercased.contains("403") { return true }
        guard lowercased.contains("policy") || lowercased.contains("proxy") else { return false }
        return ["denied", "denies", "refused", "blocked", "forbidden", "not allowed", "doesn't allow", "does not allow"]
            .contains(where: lowercased.contains)
    }

    /// Does the text name a part Kip is built from, or internal plumbing?
    static func leaks(_ lowercased: String) -> Bool {
        let words = ["planloop", "exeat", "musterbook", "hashmark", "sandbox", "proxy", "policy",
                     "config.yaml", "alias", "egress", "mcp server", "socket", "unproven",
                     "cannot reach", "connection refused", "model error", "subscription agent"]
        if words.contains(where: lowercased.contains) || workspaceTrouble(lowercased) { return true }
        // A service's raw reply: "answered 400", a web address, or JSON (kip#146).
        if lowercased.range(of: #"answered\s+[1-5][0-9]{2}"#, options: .regularExpression) != nil { return true }
        if lowercased.contains("http://") || lowercased.contains("https://") { return true }
        if lowercased.range(of: #"\{\s*"[a-z_]+"\s*:"#, options: .regularExpression) != nil { return true }
        // Internal ids: tc_…, sbx_…, ap_…, run_…, conv_….
        if lowercased.range(of: #"\b(tc|sbx|ap|run|conv)_[0-9a-z]{6,}"#, options: .regularExpression) != nil {
            return true
        }
        // A status code written as one: "HTTP 502", "status 403", "403 Forbidden".
        let pattern = #"\b(http|status|code)\s*:?\s*[1-5][0-9]{2}\b|\b[45][0-9]{2}\s+(forbidden|unauthorized|not found|bad gateway|service unavailable|too many requests)"#
        return lowercased.range(of: pattern, options: .regularExpression) != nil
    }
}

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
        guard leaks(l) else { return t }

        if l.contains("shutting down") || l.contains("stopped before this") {
            return String(localized: "Kip on your Mac was restarting. Try again in a moment.")
        }
        if l.contains("already has a running run") {
            return String(localized: "Kip is still working on your last message. Wait for it to finish, or stop it.")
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
        if l.contains("policy") || l.contains("proxy") || l.contains("403") {
            return String(localized: "That site isn't allowed yet, so Kip couldn't open it.")
        }
        return String(localized: "Something went wrong on your Mac. Try again.")
    }

    /// Does the text name a part Kip is built from, or internal plumbing?
    static func leaks(_ lowercased: String) -> Bool {
        let words = ["planloop", "exeat", "musterbook", "hashmark", "sandbox", "proxy", "policy",
                     "config.yaml", "alias", "egress", "mcp server", "socket", "unproven",
                     "cannot reach", "connection refused", "model error", "subscription agent"]
        if words.contains(where: lowercased.contains) { return true }
        // Internal ids: tc_…, sbx_…, ap_…, run_…, conv_….
        if lowercased.range(of: #"\b(tc|sbx|ap|run|conv)_[0-9a-z]{6,}"#, options: .regularExpression) != nil {
            return true
        }
        // A status code written as one: "HTTP 502", "status 403", "403 Forbidden".
        let pattern = #"\b(http|status|code)\s*:?\s*[1-5][0-9]{2}\b|\b[45][0-9]{2}\s+(forbidden|unauthorized|not found|bad gateway|service unavailable|too many requests)"#
        return lowercased.range(of: pattern, options: .regularExpression) != nil
    }
}

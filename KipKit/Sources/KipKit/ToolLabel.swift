import Foundation

/// What the agent is doing, in plain words, from the name of the tool it's using
/// (`exeat.read` becomes "Reading a file"). Kip never shows a tool's own name: people
/// shouldn't need to know what the agent is built from.
public enum ToolLabel {
    /// A short phrase for a caption under the conversation: "Reading a file".
    public static func describe(_ tool: String) -> String {
        let name = tool.lowercased()
        // The part after the last dot or "__" (MCP tools come as `server__tool`).
        let verb = name.components(separatedBy: CharacterSet(charactersIn: ".")).last?
            .components(separatedBy: "__").last ?? name

        if name.hasPrefix("memory") || name.contains("musterbook") || verb.hasPrefix("memory") {
            switch true {
            case verb.contains("write"), verb.contains("append"), verb.contains("save"), verb.contains("forget"):
                return String(localized: "Saving to memory")
            default:
                return String(localized: "Checking its memory")
            }
        }
        if name.hasPrefix("user.") {
            return verb == "notify"
                ? String(localized: "Letting you know")
                : String(localized: "Asking you")
        }
        if name.hasPrefix("skill") || verb.hasPrefix("skill") {
            return String(localized: "Looking up a skill")
        }
        if verb.contains("fetch") || verb.contains("browse") || name == "web.get" {
            return String(localized: "Reading a web page")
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
        case "run":
            return String(localized: "Working on your project")
        default:
            return String(localized: "Using a tool")
        }
    }
}

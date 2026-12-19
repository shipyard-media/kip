import Foundation

public enum ListTitle: Equatable {
    case none
    case conversations
    case agent(String)
}

public enum HeaderTitle {
    public static func list(isSetUp: Bool, agentName: String?) -> ListTitle {
        guard isSetUp else { return .none }
        guard let name = agentDisplayName(agentName) else { return .conversations }
        return .agent(name)
    }

    public static func agentDisplayName(_ raw: String?) -> String? {
        guard let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return nil
        }
        let prefix = name.prefix(32)
        return prefix.endIndex == name.endIndex ? name : String(prefix) + "…"
    }
}

import Foundation

/// How Kip treats a website it hasn't opened before (kip#222).
public enum NewSitesChoice: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Ask with a card first. What every Mac starts with.
    case ask
    /// Open any ordinary website without asking.
    case open

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ask: return String(localized: "Ask About New Sites")
        case .open: return String(localized: "Open Any Site")
        }
    }
}

/// What Kip's assistant may reach on this Mac: `GET /v1/access`. It is kept beside the Mac's
/// settings file, which Kip never changes, so it works the same on a Mac set up long ago or by
/// hand.
public struct SiteAccess: Decodable, Sendable, Equatable {
    /// How new websites are treated now, or nil when a settings file on the Mac blocks them.
    public var newSites: NewSitesChoice?
    /// What Update would let the assistant use, by service (`github`, `tavily`, `mcp`…), and
    /// `models` for newer models. Empty when nothing is behind.
    public var update: [String]
    /// Services with a saved key that a settings file on the Mac keeps off.
    public var blocked: [String]
    /// False when the workspace on this Mac is too old to say any of this.
    public var isSupported: Bool

    public init(newSites: NewSitesChoice?, update: [String] = [], blocked: [String] = [], isSupported: Bool = true) {
        self.newSites = newSites
        self.update = update
        self.blocked = blocked
        self.isSupported = isSupported
    }

    private enum Key: String, CodingKey {
        case supported, update, blocked
        case newSites = "new_sites"
    }

    private struct NewSites: Decodable { var now: String }

    private struct Update: Decodable {
        var providers: [String]
        var models: Bool
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        isSupported = try values.decodeIfPresent(Bool.self, forKey: .supported) ?? true
        newSites = try values.decodeIfPresent(NewSites.self, forKey: .newSites).flatMap { NewSitesChoice(rawValue: $0.now) }
        let update = try values.decodeIfPresent(Update.self, forKey: .update)
        self.update = (update?.providers ?? []) + (update?.models == true ? ["models"] : [])
        blocked = try values.decodeIfPresent([String].self, forKey: .blocked) ?? []
    }
}

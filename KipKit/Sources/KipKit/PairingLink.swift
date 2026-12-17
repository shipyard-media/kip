import Foundation

/// Where planloopd is and the token it wants: what `planloopd --pair` prints as
/// `kip://pair?url=https%3A%2F%2Fstudio.tail1234.ts.net&token=…` behind `tailscale serve`, or
/// `kip://pair?url=http%3A%2F%2F100.64.0.7%3A7878&token=…` when it listens on an address itself.
public struct AgentAddress: Hashable, Sendable, Codable {
    public var url: URL
    public var token: String

    public init(url: URL, token: String) {
        self.url = url
        self.token = token
    }

    /// Reads a pairing link, or a bare address you typed (`100.64.0.7:7878`, `studio.tail1234.ts.net:7878`).
    public init?(pairingLink text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              components.scheme == "kip",
              components.host == "pair" || components.path.hasPrefix("pair") || components.path.hasPrefix("//pair")
        else { return nil }
        let items = components.queryItems ?? []
        guard let rawURL = items.first(where: { $0.name == "url" })?.value,
              let url = AgentAddress.url(from: rawURL),
              let token = items.first(where: { $0.name == "token" })?.value,
              !token.isEmpty
        else { return nil }
        self.init(url: url, token: token)
    }

    /// Turns what someone typed into an http or https URL with no path, or nil. A bare
    /// `*.ts.net` name with no port is `tailscale serve`'s https address; anything else typed
    /// without a scheme is http.
    public static func url(from typed: String) -> URL? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") {
            let bare = text.hasSuffix("/") ? String(text.dropLast()) : text
            let servedName = bare.lowercased().hasSuffix(".ts.net") && !bare.contains(":") && !bare.contains("/")
            text = (servedName ? "https://" : "http://") + text
        }
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else { return nil }
        components.scheme = scheme
        components.path = ""
        components.query = nil
        components.fragment = nil
        return components.url
    }

    /// "100.64.0.7:7878" for http, "https://studio.tail1234.ts.net" for https, so that
    /// typing it back in (`url(from:)`) gives the same URL.
    public var displayHost: String {
        guard let host = url.host() else { return url.absoluteString }
        let hostPort = url.port.map { "\(host):\($0)" } ?? host
        return url.scheme == "https" ? "https://" + hostPort : hostPort
    }
}

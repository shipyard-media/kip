import Foundation

/// Where your Mac's agent is and this device's own token for it: what Kip keeps in the Keychain
/// once it's paired.
///
/// Older pairing links carried the token itself, `kip://pair?url=…&token=…`; Kip still reads
/// those, so a device paired that way keeps working.
public struct AgentAddress: Hashable, Sendable, Codable {
    public var url: URL
    public var token: String

    public init(url: URL, token: String) {
        self.url = url
        self.token = token
    }

    /// Reads an older `kip://pair?url=…&token=…` link.
    public init?(pairingLink text: String) {
        guard let items = PairingLink.queryItems(text),
              let rawURL = items.first(where: { $0.name == "url" })?.value,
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
    public var displayHost: String { Self.displayHost(of: url) }

    static func displayHost(of url: URL) -> String {
        guard let host = url.host() else { return url.absoluteString }
        let hostPort = url.port.map { "\(host):\($0)" } ?? host
        return url.scheme == "https" ? "https://" + hostPort : hostPort
    }
}

/// A one-time pairing code your Mac shows as a QR code: `kip://pair?url=…&code=…`. Kip trades
/// it for this device's own token (`AgentClient.pair`). The code works once, for a few minutes,
/// so a photo of the QR code is no use later.
public struct PairingInvite: Hashable, Sendable {
    public var url: URL
    public var code: String

    public init(url: URL, code: String) {
        self.url = url
        self.code = code
    }

    public init?(link text: String) {
        guard let items = PairingLink.queryItems(text),
              let rawURL = items.first(where: { $0.name == "url" })?.value,
              let url = AgentAddress.url(from: rawURL),
              let code = items.first(where: { $0.name == "code" })?.value,
              PairingInvite.looksLikeACode(code)
        else { return nil }
        self.init(url: url, code: code)
    }

    public var displayHost: String { AgentAddress.displayHost(of: url) }

    /// The `kip://pair?url=…&code=…` link a QR code holds.
    public var link: String {
        // Every character but A-Z, a-z, 0-9 and -._~ is percent-encoded, as planloopd does.
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let encode = { (v: String) in v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v }
        return "kip://pair?url=\(encode(url.absoluteString))&code=\(encode(code))"
    }

    /// Whether a phone can use it: a link to the Mac itself (`127.0.0.1`) can't be.
    public var isReachableFromOtherDevices: Bool { !PrivateNetworkAddress.isLoopback(url) }

    /// Codes are hex today; take any short run of ASCII letters and digits.
    static func looksLikeACode(_ code: String) -> Bool {
        (4...128).contains(code.count) && code.unicodeScalars.allSatisfy {
            $0.isASCII && CharacterSet.alphanumerics.contains($0)
        }
    }
}

/// What a `kip://pair` link holds: a one-time code (from your Mac's QR code), or an older
/// link with the token in it.
public enum PairingLink: Hashable, Sendable {
    case invite(PairingInvite)
    case address(AgentAddress)

    public init?(_ text: String) {
        if let invite = PairingInvite(link: text) {
            self = .invite(invite)
        } else if let address = AgentAddress(pairingLink: text) {
            self = .address(address)
        } else {
            return nil
        }
    }

    public var displayHost: String {
        switch self {
        case .invite(let invite): return invite.displayHost
        case .address(let address): return address.displayHost
        }
    }

    /// The query of a `kip://pair?…` link, or nil for anything else.
    static func queryItems(_ text: String) -> [URLQueryItem]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              components.scheme == "kip",
              components.host == "pair" || components.path.hasPrefix("pair") || components.path.hasPrefix("//pair")
        else { return nil }
        return components.queryItems ?? []
    }
}

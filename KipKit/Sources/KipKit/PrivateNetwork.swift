import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Kip's own way through to your Mac from anywhere: a private network (Tailscale) that Kip
/// joins by itself on each device, so no other app is needed. A request to an address on that
/// network goes through the session this hands out; everything else goes straight.
public protocol PrivateNetwork: Sendable {
    /// A session whose requests travel over the private network. Throws
    /// `AgentError.privateNetworkOff` when this device isn't signed in to it yet.
    func session() async throws -> URLSession
}

/// Addresses on the private network: Tailscale's `100.64.0.0/10` and `fd7a:115c:a1e0::/48`,
/// and names under `ts.net`.
public enum PrivateNetworkAddress {
    public static func contains(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return contains(host: host)
    }

    public static func contains(host raw: String) -> Bool {
        let host = raw.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        if host.hasSuffix(".ts.net") { return true }
        let parts = host.split(separator: ".")
        if parts.count == 4, let a = UInt8(parts[0]), let b = UInt8(parts[1]),
           parts.dropFirst(2).allSatisfy({ UInt8($0) != nil }) {
            return a == 100 && (b & 0xc0) == 64
        }
        return host.hasPrefix("fd7a:115c:a1e0:")
    }

    /// `localhost`, `127.x.x.x` and `::1`: this device itself, which no other device can reach.
    public static func isLoopback(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return isLocalAgent(url) || host.hasSuffix(".localhost") || host == "0.0.0.0"
    }

    /// Only forward ports or discover a sign-in door for an agent on this device.
    public static func isLocalAgent(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased()), let host = url.host()?.lowercased() else { return false }
        if host == "localhost" || host == "[::1]" || host == "::1" { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.first == "127" && parts.allSatisfy { part in
            guard let octet = UInt8(part) else { return false }
            return String(octet) == part
        }
    }
}

/// The local ports to expose while this Mac is connected. Dictation needs the agent to
/// check the phone's token, so its door can open only beside the agent's.
public struct PrivateNetworkDoors {
    public let agent: UInt16?
    public let dictation: UInt16?

    public init(connected: Bool, address: URL?, dictation: UInt16?) {
        if connected, let address, PrivateNetworkAddress.isLocalAgent(address),
           let port = address.port.flatMap(UInt16.init(exactly:)), port > 0 {
            self.agent = port
            self.dictation = dictation
        } else {
            self.agent = nil
            self.dictation = nil
        }
    }
}

/// What the private network says about this device: `tailscale_status_json`, the same JSON
/// as Tailscale's `/localapi/v0/status` (`BackendState`, `AuthURL`, `Self`, …).
public struct PrivateNetworkStatus: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// Starting up, or waiting for the network.
        case starting
        /// Needs the person to sign in on this page.
        case needsSignIn(URL?)
        /// Signed in and on the network.
        case connected
        /// Signed in, but the network's owner hasn't approved this device yet.
        case needsApproval
        case stopped
    }

    public var state: State
    /// This device's name on the network, `kip-todds-mac.tail1234.ts.net`, without the dot.
    public var name: String?
    /// Its IPv4 address there, `100.x.y.z`.
    public var address: String?
    /// Who it's signed in as, `todd@example.com`, when the network says.
    public var account: String?

    public init(state: State, name: String? = nil, address: String? = nil, account: String? = nil) {
        self.state = state
        self.name = name
        self.address = address
        self.account = account
    }

    public init?(json data: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let backend = root["BackendState"] as? String ?? ""
        let authURL = (root["AuthURL"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
            .flatMap { $0.scheme == "https" ? $0 : nil }
        switch backend {
        case "Running": state = .connected
        case "NeedsLogin": state = .needsSignIn(authURL)
        case "NeedsMachineAuth": state = .needsApproval
        case "Stopped": state = .stopped
        default: state = authURL.map { .needsSignIn($0) } ?? .starting
        }
        let me = root["Self"] as? [String: Any]
        let dns = (me?["DNSName"] as? String).map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }
        name = (dns?.isEmpty ?? true) ? nil : dns?.lowercased()
        address = (me?["TailscaleIPs"] as? [String])?.first { !$0.contains(":") }
        if let userID = me?["UserID"], let users = root["User"] as? [String: Any],
           let user = users["\(userID)"] as? [String: Any] {
            account = user["LoginName"] as? String
        } else {
            account = nil
        }
    }

    /// Where another device reaches this one on `port`: its name when it has one (Kip allows
    /// plain HTTP under `ts.net`; the network itself is encrypted end to end), else its address.
    public func url(port: Int) -> URL? {
        guard state == .connected, let host = name ?? address else { return nil }
        var c = URLComponents()
        c.scheme = "http"
        c.host = host
        if port != 80 { c.port = port }
        return c.url
    }
}

/// A name for this device on the private network: `kip-` and the device's name in lowercase
/// letters, digits and hyphens, so it reads well in the network's device list.
public func privateNetworkHostName(for deviceName: String) -> String {
    let folded = deviceName.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
    var out = ""
    for scalar in folded.unicodeScalars {
        if ("a"..."z").contains(Character(scalar)) || ("0"..."9").contains(Character(scalar)) {
            out.unicodeScalars.append(scalar)
        } else if !out.hasSuffix("-") {
            out.append("-")
        }
    }
    let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    let name = "kip-" + (trimmed.isEmpty ? "device" : trimmed)
    return String(name.prefix(63)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
}

/// Where the private network keeps its sign-in: `tailscaled.state` in its folder, the name
/// Tailscale's library uses. Read through a plain file path (never a percent-encoded one), since
/// the folder sits under "Application Support", whose space a URL's default `path()` turns into
/// `%20` and then no file is ever found.
public enum PrivateNetworkStateFile {
    public static let name = "tailscaled.state"

    public static func url(in directory: URL) -> URL {
        directory.appending(path: name, directoryHint: .notDirectory)
    }

    /// The file's size in bytes, or nil when there's no file (this device never signed in).
    public static func size(in directory: URL) -> Int? {
        let path = url(in: directory).path(percentEncoded: false)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        return (attributes[.size] as? NSNumber)?.intValue
    }

    public static func exists(in directory: URL) -> Bool {
        size(in: directory) != nil
    }
}

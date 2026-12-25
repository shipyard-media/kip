import Foundation

/// What Kip makes of a QR code its own camera reads (Scan Code on iPhone and iPad).
///
/// Only a `kip://pair` link counts; anything else the camera sees, a menu's web address or a
/// Wi-Fi code, is passed over. A link to the Mac itself (`127.0.0.1`) is read but can't pair a
/// phone, so it gets its own answer instead of failing later.
public enum ScannedCode: Hashable, Sendable {
    /// A pairing link from Kip on your Mac, for Settings to confirm.
    case pairing(PairingLink)
    /// A pairing link that only works on the Mac that shows it.
    case onlyOnThatMac
    /// A code from Kip on a Mac that lets this device allow commands there (kip#226).
    case commands(CommandLink)
    /// Some other code.
    case notForKip

    /// No pairing link is anywhere near this long; a longer code is someone else's.
    static let longest = 2048

    public init(_ payload: String) {
        let text = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count <= Self.longest, let link = CommandLink(link: text) {
            self = .commands(link)
            return
        }
        guard text.count <= Self.longest, let link = PairingLink(text) else {
            self = .notForKip
            return
        }
        if PrivateNetworkAddress.isLoopback(link.url) {
            self = .onlyOnThatMac
        } else {
            self = .pairing(link)
        }
    }

    /// The pairing link, when there is one Kip can use.
    public var link: PairingLink? {
        if case .pairing(let link) = self { return link }
        return nil
    }
}

extension PairingLink {
    /// The Mac's address the link points to.
    public var url: URL {
        switch self {
        case .invite(let invite): return invite.url
        case .address(let address): return address.url
        }
    }
}

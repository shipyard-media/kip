import Foundation

/// Someone with a space of their own on the Mac that runs Kip: the Mac's owner, or a family
/// member the owner added. Each person's conversations, memory, files, reminders and paired
/// devices are theirs alone; the Mac keeps them apart, not only Kip.
public struct KipPerson: Decodable, Hashable, Sendable, Identifiable {
    public var id: String
    /// nil for the Mac's owner, whose name Kip takes from their profile.
    public var name: String?
    public var owner: Bool
    /// Whether this is the person using this device.
    public var me: Bool

    enum CodingKeys: String, CodingKey { case id, name, owner, me }

    public init(id: String, name: String?, owner: Bool, me: Bool = false) {
        self.id = id
        self.name = name
        self.owner = owner
        self.me = me
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        owner = try c.decodeIfPresent(Bool.self, forKey: .owner) ?? false
        me = try c.decodeIfPresent(Bool.self, forKey: .me) ?? false
    }
}

/// Whose space this device works in, from `GET /v1/me`.
public struct KipMe: Decodable, Hashable, Sendable {
    public var person: KipPerson
    /// Whether this device may add and remove people (the owner's Mac).
    public var managesPeople: Bool

    enum CodingKeys: String, CodingKey {
        case person
        case managesPeople = "manages_people"
    }

    public init(person: KipPerson, managesPeople: Bool) {
        self.person = person
        self.managesPeople = managesPeople
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        person = try c.decode(KipPerson.self, forKey: .person)
        managesPeople = try c.decodeIfPresent(Bool.self, forKey: .managesPeople) ?? false
    }

    /// Whether this is the Mac's owner. An older Mac that doesn't know people is the owner's.
    public var isOwner: Bool { person.owner }
}

/// A person just added, with the code their first device joins with.
public struct NewKipPerson: Decodable, Sendable {
    public var person: KipPerson
    public var pairing: PairingOffer

    enum CodingKeys: String, CodingKey { case person }
    private enum PersonKeys: String, CodingKey { case pairing }

    public init(person: KipPerson, pairing: PairingOffer) {
        self.person = person
        self.pairing = pairing
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        person = try c.decode(KipPerson.self, forKey: .person)
        let inner = try c.nestedContainer(keyedBy: PersonKeys.self, forKey: .person)
        pairing = try inner.decode(PairingOffer.self, forKey: .pairing)
    }
}

/// Remembers, in this app's defaults, that Kip in this Mac login joined the agent another login
/// on this Mac runs, as a family member. Kip then starts no agent of its own here: the one in the
/// owner's login serves everyone, each in their own space.
public struct FamilyMembership {
    public static let key = "joinedAnotherLoginsKip"
    private let defaults: UserDefaults?

    public init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
    }

    public var joinedAnotherLogin: Bool {
        defaults?.bool(forKey: Self.key) ?? false
    }

    public func setJoinedAnotherLogin(_ value: Bool) {
        guard let defaults else { return }
        if value {
            defaults.set(true, forKey: Self.key)
        } else {
            defaults.removeObject(forKey: Self.key)
        }
    }

    /// The invite Kip in another login uses: the code from the owner's Kip, at the agent's
    /// address on this Mac. nil when the code doesn't look like one, or there's no local address.
    public static func invite(code: String, localURL: URL?) -> PairingInvite? {
        let code = code.filter { !$0.isWhitespace }
        guard let localURL, PairingInvite.looksLikeACode(code) else { return nil }
        return PairingInvite(url: localURL, code: code)
    }
}

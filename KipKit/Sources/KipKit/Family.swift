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
    /// The model a family member's Kip answers with. Only those who manage people see it; nil
    /// for the owner, and from a Mac that can't say.
    public var model: FamilyModel?
    /// How many devices they've paired. Only those who manage people see it.
    public var devices: Int?

    enum CodingKeys: String, CodingKey { case id, name, owner, me, model, devices }

    public init(id: String, name: String?, owner: Bool, me: Bool = false, model: FamilyModel? = nil, devices: Int? = nil) {
        self.id = id
        self.name = name
        self.owner = owner
        self.me = me
        self.model = model
        self.devices = devices
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        owner = try c.decodeIfPresent(Bool.self, forKey: .owner) ?? false
        me = try c.decodeIfPresent(Bool.self, forKey: .me) ?? false
        model = try c.decodeIfPresent(FamilyModel.self, forKey: .model)
        devices = try c.decodeIfPresent(Int.self, forKey: .devices)
    }
}

/// The model a family member's Kip answers with: one behind a saved key, or a local one that
/// runs. Never one from the owner's plan (kip#202).
public struct FamilyModel: Decodable, Hashable, Sendable {
    /// nil while there is nothing for them to use.
    public var alias: String?
    public var name: String?
    /// The key's service, such as "openrouter". nil for a local model.
    public var provider: String?
    public var providerName: String?
    public var canChat: Bool
    /// Whether they're signed in to a plan of their own. Never which one (kip#137). nil from a
    /// Mac that can't say.
    public var ownPlan: Bool?

    enum CodingKeys: String, CodingKey {
        case alias, name, provider
        case providerName = "provider_name"
        case canChat = "can_chat"
        case ownPlan = "own_plan"
    }

    public init(alias: String?, name: String? = nil, provider: String? = nil, providerName: String? = nil, canChat: Bool, ownPlan: Bool? = nil) {
        self.alias = alias
        self.name = name
        self.provider = provider
        self.providerName = providerName
        self.canChat = canChat
        self.ownPlan = ownPlan
    }
}

public extension KipPerson {
    /// Under someone's name in Settings › Family: how their Kip answers. Never which plan they
    /// have, whose account it is, or how much they use. nil from a Mac that can't say.
    var howTheyAnswer: String? {
        guard let model else { return nil }
        if model.ownPlan == true { return String(localized: "Uses a plan of their own") }
        guard model.canChat else {
            return String(localized: "Can\u{2019}t chat yet. \(name ?? "") can sign in to a plan, or you can add an API key.")
        }
        return model.provider == nil
            ? String(localized: "Uses a model on this Mac")
            : String(localized: "Uses your API key")
    }
}

/// `GET /v1/people`: everyone with a space on the Mac, and what someone added now would answer
/// with. Only those who manage people see the models.
public struct KipFamily: Decodable, Equatable, Sendable {
    public var people: [KipPerson]
    /// nil from a Mac that can't say.
    public var newPersonModel: FamilyModel?

    private enum CodingKeys: String, CodingKey {
        case people
        case newPerson = "new_person"
    }
    private struct NewPerson: Decodable { var model: FamilyModel? }

    public init(people: [KipPerson], newPersonModel: FamilyModel? = nil) {
        self.people = people
        self.newPersonModel = newPersonModel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        people = try c.decode([KipPerson].self, forKey: .people)
        newPersonModel = try c.decodeIfPresent(NewPerson.self, forKey: .newPerson)?.model
    }

    /// Everyone but the Mac's owner.
    public var members: [KipPerson] { people.filter { !$0.owner } }
}

/// Whose space this device works in, from `GET /v1/me`.
public struct KipMe: Decodable, Hashable, Sendable {
    public var person: KipPerson
    /// Whether this device may add and remove people (the owner's Mac).
    public var managesPeople: Bool
    /// For a family member, whether the Mac has a model they can use yet. nil for the owner, and
    /// from a Mac that can't say.
    public var canChat: Bool?

    enum CodingKeys: String, CodingKey {
        case person
        case managesPeople = "manages_people"
        case canChat = "can_chat"
    }

    public init(person: KipPerson, managesPeople: Bool, canChat: Bool? = nil) {
        self.person = person
        self.managesPeople = managesPeople
        self.canChat = canChat
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        person = try c.decode(KipPerson.self, forKey: .person)
        managesPeople = try c.decodeIfPresent(Bool.self, forKey: .managesPeople) ?? false
        canChat = try c.decodeIfPresent(Bool.self, forKey: .canChat)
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

    /// Whether a Kip answers at `url` that has no device for this login: it refuses with
    /// `unpaired`. Anything else there, or nothing, isn't one.
    public static func kipThatDoesntKnowMe(at url: URL, session: URLSession = .shared) async -> Bool {
        var request = URLRequest(url: url.appending(path: "v1/me"))
        request.timeoutInterval = 3
        guard let (data, response) = try? await session.data(for: request) else { return false }
        return isUnpaired(status: (response as? HTTPURLResponse)?.statusCode, body: data)
    }

    static func isUnpaired(status: Int?, body: Data) -> Bool {
        struct Refusal: Decodable { var code: String? }
        return status == 401 && (try? JSONDecoder().decode(Refusal.self, from: body))?.code == "unpaired"
    }

    /// The invite Kip in another login uses: the code from the owner's Kip, at the agent's
    /// address on this Mac. nil when the code doesn't look like one, or there's no local address.
    public static func invite(code: String, localURL: URL?) -> PairingInvite? {
        let code = code.filter { !$0.isWhitespace }
        guard let localURL, PairingInvite.looksLikeACode(code) else { return nil }
        return PairingInvite(url: localURL, code: code)
    }
}

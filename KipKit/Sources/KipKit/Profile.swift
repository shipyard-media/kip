import Foundation

public struct UserProfile: Decodable, Hashable, Sendable {
    public var userID: String
    public var displayName: String?
    public var deviceName: String?
    public var switchable: Bool

    public init(userID: String = "", displayName: String? = nil, deviceName: String? = nil, switchable: Bool = false) {
        self.userID = userID
        self.displayName = displayName
        self.deviceName = deviceName
        self.switchable = switchable
    }

    private enum Keys: String, CodingKey { case user, device, switchable, id, displayName = "display_name", name }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
        let user = try? fields.nestedContainer(keyedBy: Keys.self, forKey: .user)
        let device = try? fields.nestedContainer(keyedBy: Keys.self, forKey: .device)
        userID = (try? user?.decode(String.self, forKey: .id)) ?? ""
        displayName = try? user?.decode(String.self, forKey: .displayName)
        deviceName = try? device?.decode(String.self, forKey: .name)
        switchable = (try? fields.decode(Bool.self, forKey: .switchable)) ?? false
    }
}

public enum ProfileStatus: Equatable {
    case thisMac, connected, connecting, offline(String), notSetUp

    public init(connection: ChatStore.Connection, isMac: Bool) {
        switch connection {
        case .connected: self = isMac ? .thisMac : .connected
        case .connecting: self = .connecting
        case .offline(let why): self = .offline(why)
        case .notSetUp: self = .notSetUp
        }
    }
}

public enum ProfileSummary {
    public static func name(profile: UserProfile?, localFullName: String?) -> String {
        for candidate in [profile?.displayName, localFullName] {
            if let name = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        }
        return String(localized: "You")
    }

    public static func initials(_ name: String) -> String? {
        guard name.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return String(name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first)).localizedUppercase
    }

    public static func tintIndex(for seed: String, count: Int) -> Int {
        guard count > 0 else { return 0 }
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in seed.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return Int(hash % UInt64(count))
    }

    public static func statusWords(_ status: ProfileStatus) -> String {
        switch status {
        case .thisMac: String(localized: "On this Mac")
        case .connected: String(localized: "Connected to your Mac")
        case .connecting: String(localized: "Reconnecting…")
        case .offline(let why): why
        case .notSetUp: String(localized: "Not paired yet")
        }
    }
}

public enum DemoScreen: String {
    case list, conversation, approvals, settings, pairing, reminders, unpaired, profile, queued, steer, connections, skills, modelPicker, modelPickerSearch
    /// On the Mac, nothing paired and Connect to This Mac showing why it couldn't connect: in
    /// Settings (`pairingProblem`) or the main window (`unpairedProblem`).
    case pairingProblem, unpairedProblem
    /// The weather conversation with the inspector open on Media & Files, or on Links.
    case inspector, inspectorLinks
    /// Subscription sign-in sheet (macOS Settings) and inline re-auth prompt in conversation.
    case subscriptionSignIn, reauthPrompt
    /// Settings › Connections with its connectors, and the Add Connector sheet (Mac).
    case connectors, addConnector
    /// Settings › Skills: the ones that come with Kip, one of them changed, and one you saved.
    /// (`skills` is the card that asks before saving one.)
    case skillsList
    /// The weather conversation with Kip's card for changing settings you asked for.
    case settingsCard
    /// "Green title for my page": a finished page under Kip's words, and a change to it.
    case page
    /// "A bedtime story about a lighthouse": the story card and its Read button.
    case story
    /// iPhone and iPad: what shows the first time a device pairs, over the list.
    case pairedHello

    public init?(environment: [String: String]) {
        guard environment["KIP_DEMO"] == "1", let screen = environment["KIP_DEMO_SCREEN"] else { return nil }
        self.init(rawValue: screen)
    }
}

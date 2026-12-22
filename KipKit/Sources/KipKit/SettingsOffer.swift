import Foundation

/// One setting on Kip's settings card: what it is now and what it becomes, in the words the
/// card shows ("Daily limit": "2M tokens" → "3M tokens").
public struct SettingsChange: Decodable, Hashable, Sendable, Identifiable {
    /// `default_model`, `daily_limit`, `extra_today`, `default_coding_agent` or `your_name`.
    public var setting: String
    public var label: String
    public var from: String
    public var to: String

    public var id: String { setting }

    public init(setting: String, label: String, from: String, to: String) {
        self.setting = setting
        self.label = label
        self.from = from
        self.to = to
    }
}

/// Kip offering to change some of its own settings, after you asked in a conversation
/// (`settings.offer`). Kip shows it as a card with Change; nothing changes until you tap it,
/// and your Mac then applies what it offered, never values a device sends.
public struct SettingsOffer: Identifiable, Hashable, Sendable {
    public enum State: Hashable, Sendable {
        case waiting
        case changing
        case changed
        /// Your Mac said why it couldn't, in plain words. Change can be tapped again.
        case failed(String)
    }

    public var conv: String
    public var run: String?
    /// The tool call it came from, which your Mac knows the card by.
    public var id: String
    public var changes: [SettingsChange]
    public var state: State

    public init(conv: String, run: String?, id: String, changes: [SettingsChange], state: State = .waiting) {
        self.conv = conv
        self.run = run
        self.id = id
        self.changes = changes
        self.state = state
    }
}

/// What your Mac answers after Change: which settings it changed, and why it stopped if it did.
public struct SettingsOfferResult: Decodable, Hashable, Sendable {
    public var ok: Bool
    public var changes: [SettingsChange]
    public var error: String?

    public init(ok: Bool, changes: [SettingsChange], error: String? = nil) {
        self.ok = ok
        self.changes = changes
        self.error = error
    }

    enum CodingKeys: String, CodingKey { case ok, changes, error }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        changes = (try? c.decodeIfPresent([Lenient<SettingsChange>].self, forKey: .changes))?
            .compactMap(\.value) ?? []
        error = try c.decodeIfPresent(String.self, forKey: .error)
    }
}

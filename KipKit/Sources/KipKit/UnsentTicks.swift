import Foundation

/// A tick on a list in a reply: `{run, item, done}` in a conversation's history and `tick` events.
public struct Tick: Codable, Hashable, Sendable {
    public var run: String
    public var item: Int
    public var done: Bool

    public init(run: String, item: Int, done: Bool) {
        self.run = run
        self.item = item
        self.done = done
    }
}

/// Ticks made while the Mac was out of reach, kept on this device until it hears them.
struct UnsentTicks {
    private(set) var ticks: [String: [Tick]] = [:]
    /// nil keeps them only while Kip runs (previews and tests).
    private let defaults: UserDefaults?
    private static let key = "unsentTicks"

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([String: [Tick]].self, from: data) {
            ticks = saved
        }
    }

    /// Only the last word on each thing is kept.
    mutating func keep(_ tick: Tick, in conv: String) {
        drop(run: tick.run, item: tick.item, in: conv)
        ticks[conv, default: []].append(tick)
        save()
    }

    /// The Mac has it, unless you've changed your mind since.
    mutating func sent(_ tick: Tick, in conv: String) {
        guard ticks[conv]?.contains(tick) == true else { return }
        drop(run: tick.run, item: tick.item, in: conv)
        save()
    }

    mutating func forget(_ conv: String) {
        guard ticks.removeValue(forKey: conv) != nil else { return }
        save()
    }

    mutating func forgetAll() {
        ticks = [:]
        save()
    }

    private mutating func drop(run: String, item: Int, in conv: String) {
        ticks[conv]?.removeAll { $0.run == run && $0.item == item }
        if ticks[conv]?.isEmpty == true { ticks[conv] = nil }
    }

    private func save() {
        guard let defaults else { return }
        if ticks.isEmpty {
            defaults.removeObject(forKey: Self.key)
        } else if let data = try? JSONEncoder().encode(ticks) {
            defaults.set(data, forKey: Self.key)
        }
    }
}

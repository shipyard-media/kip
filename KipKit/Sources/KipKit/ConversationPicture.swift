import Foundation

/// A conversation's picture in the list: the picture of the newest thing Kip made in it, or a
/// symbol for its subject in that subject's color.
///
/// The subject your Mac picked always wins. What was made, a reminder and work on files only say
/// something when there's no clearer subject: a chat about a full disk is about the disk, not the
/// code Kip ran.
public struct ConversationPicture: Equatable, Sendable {
    /// The color a symbol and its tile have. Symbols about the same kind of thing share one.
    public enum Tint: String, CaseIterable, Sendable {
        case orange, green, blue, pink, teal, purple
    }

    /// What to show the picture of, once it has loaded. nil: only the symbol.
    public var preview: AgentPreview?
    /// An SF Symbol.
    public var symbol: String
    public var tint: Tint

    public init(preview: AgentPreview? = nil, symbol: String, tint: Tint) {
        self.preview = preview
        self.symbol = symbol
        self.tint = tint
    }

    public static func of(messages: [ChatMessage], previews: [AgentPreview], work: [WorkStep],
                          symbol: String? = nil) -> ConversationPicture {
        let made = previews.last
        var picture = subject(symbol)
            ?? made.map { ConversationPicture(symbol: $0.symbol, tint: $0.kind == .page ? .blue : .purple) }
            ?? reminder(in: messages)
            ?? code(in: work)
            ?? ConversationPicture(symbol: "bubble.left", tint: .blue)
        if let made, made.hasPicture || made.kind == .image { picture.preview = made }
        return picture
    }

    /// The subject your Mac picked. The bell means a reminder and nothing clearer, so what's
    /// left to go on decides.
    private static func subject(_ symbol: String?) -> ConversationPicture? {
        guard let symbol, symbol != "bell", let tint = tints[symbol] else { return nil }
        return ConversationPicture(symbol: symbol, tint: tint)
    }

    private static func reminder(in messages: [ChatMessage]) -> ConversationPicture? {
        guard messages.contains(where: { $0.isScheduleCard || $0.isReminder }) else { return nil }
        return ConversationPicture(symbol: "bell", tint: .orange)
    }

    private static func code(in work: [WorkStep]) -> ConversationPicture? {
        guard work.contains(where: { $0.kind == .editFile || $0.kind == .project }) else { return nil }
        return ConversationPicture(symbol: "chevron.left.forwardslash.chevron.right", tint: .blue)
    }

    // MARK: The symbols

    /// Every symbol a subject can have, and its color. Anything else a Mac sends is left out, so
    /// a name this version doesn't know can't leave an empty square. The Mac picks from the same
    /// list, so keep the two alike.
    public static let tints: [String: Tint] = {
        var all: [String: Tint] = [:]
        for (tint, names) in groups + earlier {
            for name in names { all[name] = tint }
        }
        return all
    }()

    static let groups: [(Tint, [String])] = [
        // Food and drink
        (.orange, [
            "fork.knife", "frying.pan", "birthday.cake", "cup.and.saucer", "wineglass", "carrot",
            "takeoutbag.and.cup.and.straw", "refrigerator", "popcorn",
        ]),
        // Shopping and money
        (.green, [
            "cart", "bag", "creditcard", "dollarsign.circle", "banknote", "percent",
            "chart.line.uptrend.xyaxis", "building.columns", "shippingbox",
        ]),
        // Work
        (.blue, [
            "briefcase", "person.crop.rectangle", "calendar", "checklist", "chart.bar", "tablecells",
            "doc.text", "envelope", "megaphone", "signature", "person.3",
        ]),
        // Computers
        (.blue, [
            "internaldrive", "laptopcomputer", "smartphone", "chevron.left.forwardslash.chevron.right", "terminal",
            "ladybug", "wifi", "lock", "server.rack", "cpu", "sparkles", "globe", "link", "printer",
            "puzzlepiece.extension",
        ]),
        // Home
        (.green, [
            "house", "sofa", "hammer", "wrench.and.screwdriver", "paintbrush", "lightbulb", "washer", "shower",
            "key", "leaf", "tree", "drop", "flame", "trash", "bolt",
        ]),
        // People and occasions
        (.pink, [
            "gift", "balloon.2", "heart", "person.2", "figure.and.child.holdinghands", "stroller", "hand.wave",
            "bubble.left.and.bubble.right", "snowflake", "pawprint", "bird", "fish",
        ]),
        // Health
        (.pink, [
            "stethoscope", "pills", "cross.case", "heart.text.square", "brain.head.profile", "bed.double",
            "dumbbell", "figure.run", "figure.yoga", "bicycle", "eyeglasses", "tshirt",
        ]),
        // Travel and outdoors
        (.teal, [
            "airplane", "suitcase", "car", "fuelpump", "ev.charger", "tram", "sailboat", "map",
            "mappin.and.ellipse", "building.2", "tent", "mountain.2", "beach.umbrella", "figure.pool.swim",
            "cloud.sun", "sun.max", "moon.stars",
        ]),
        // Learning
        (.purple, [
            "book", "graduationcap", "function", "atom", "character.book.closed", "newspaper",
            "building.columns.circle", "magnifyingglass", "questionmark.circle", "number", "ruler", "clock",
            "scroll",
        ]),
        // Making and fun
        (.purple, [
            "pencil.and.outline", "paintpalette", "photo", "camera", "scissors", "cube", "film", "music.note",
            "headphones", "guitars", "gamecontroller", "dice", "trophy", "soccerball", "theatermasks",
            "wand.and.stars",
        ]),
        // Reminders
        (.orange, [
            "alarm", "timer", "bell",
        ]),
    ]

    /// What an earlier version could pick, for a conversation that still has it.
    static let earlier: [(Tint, [String])] = [
        (.blue, ["desktopcomputer", "iphone"]),
        (.purple, ["pencil", "x.squareroot"]),
    ]
}

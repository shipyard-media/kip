import Foundation

/// A few things to choose from in a reply (kip#224): "- 🎁 **Pottery class** · $90 · for the two
/// of them". Kip's own pick is the first. Kip on the Mac asks for this shape in planloop's
/// voice.rs; anywhere that can't draw the card it's an ordinary list.
public struct PickList: Hashable, Sendable {
    public struct Pick: Hashable, Sendable {
        /// An SF Symbol for the kind of thing.
        public var symbol: String
        public var name: String
        /// The price, or whatever else decides it. May hold Markdown, like `detail`.
        public var fact: String?
        /// Who or what it's for.
        public var detail: String?
        /// The page the row opens.
        public var url: URL?
    }

    public struct Group: Hashable, Sendable {
        public var title: String?
        public var picks: [Pick]
    }

    public var groups: [Group]

    public var picks: [Pick] { groups.flatMap(\.picks) }

    /// One thing is a sentence, and many are a list.
    static let count = 2...8

    /// Something to choose between, with what sets the picks apart on at least one of them.
    var isCard: Bool {
        Self.count.contains(picks.count) && picks.contains { $0.fact != nil && $0.detail != nil }
    }

    /// The picks as text, for Copy.
    public var text: String {
        var lines: [String] = []
        for group in groups {
            if let title = group.title { lines.append(title) }
            lines += group.picks.map { pick in
                [pick.name, pick.fact.map(Markdown.plain), pick.detail.map(Markdown.plain), pick.url?.absoluteString]
                    .compactMap { $0 }.joined(separator: " \u{00B7} ")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// The picks of a list, or nil when it's any other list.
    static func picks(in items: [MarkdownListItem]) -> [Pick]? {
        guard !items.isEmpty else { return nil }
        var picks: [Pick] = []
        for item in items {
            guard item.depth == 0, item.checked == nil, let pick = Pick(item.text) else { return nil }
            picks.append(pick)
        }
        return picks
    }
}

extension PickList.Pick {
    /// The pick a list item says, or nil when it isn't written as one.
    init?(_ text: String) {
        guard let (symbol, rest) = Self.symbol(startingLine: text), let named = Self.name(startingLine: rest) else { return nil }
        let after = named.rest.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard let mark = after.first, Self.separators.contains(mark) else { return nil }
        // Only with a space on both sides, so "7.5 oz" or "A|B" stays whole.
        var fields = [""]
        for word in after.dropFirst().split(separator: " ") {
            if word.count == 1, let c = word.first, Self.separators.contains(c) {
                fields.append("")
            } else {
                if !fields[fields.count - 1].isEmpty { fields[fields.count - 1].append(" ") }
                fields[fields.count - 1].append(contentsOf: word)
            }
        }
        fields.removeAll(where: \.isEmpty)
        guard let first = fields.first else { return nil }
        self.symbol = symbol
        name = named.name
        url = named.url
        if fields.count > 1 {
            var fact = first
            var detail = fields.dropFirst().joined(separator: " \u{00B7} ")
            // The two the other way around.
            if fact.count > Self.factLength, detail.count <= Self.factLength { swap(&fact, &detail) }
            self.fact = fact
            self.detail = detail
        } else if first.count <= Self.factLength, first.contains(where: \.isNumber) {
            fact = first
        } else {
            detail = first
        }
    }

    private static let factLength = 24
    private static let separators: Set<Character> = ["\u{00B7}", "\u{2022}", "|"]

    /// Whether a list item that's still being written may turn out to be a pick.
    static func couldBecomeOne(_ text: String) -> Bool {
        if text.isEmpty { return true }
        guard let (_, rest) = symbol(startingLine: text) else { return false }
        if rest.isEmpty || "**".hasPrefix(rest) || "[**".hasPrefix(rest) { return true }
        guard rest.hasPrefix("**") || rest.hasPrefix("[**") else { return false }
        guard let named = name(startingLine: rest) else { return true }
        let after = named.rest.trimmingCharacters(in: .whitespaces)
        return after.first.map(separators.contains) ?? true
    }

    /// The emoji a line starts with, as a symbol, and what comes after it.
    private static func symbol(startingLine text: String) -> (symbol: String, rest: String)? {
        guard let emoji = text.first, let scalar = emoji.unicodeScalars.first,
              scalar.properties.isEmoji, scalar.value > 0xFF else { return nil }
        return (symbols[scalar] ?? anySymbol, String(text.dropFirst()).trimmingCharacters(in: .whitespaces))
    }

    /// The name in bold a line starts with, its link, and what comes after it:
    /// "**Name**", "**[Name](https://…)**" or "[**Name**](https://…)".
    private static func name(startingLine text: String) -> (name: String, url: URL?, rest: String)? {
        var name: String
        var link: String?
        var rest: Substring
        if text.hasPrefix("[**") {
            guard let end = text.range(of: "**](") else { return nil }
            name = String(text[text.index(text.startIndex, offsetBy: 3)..<end.lowerBound])
            guard let close = linkEnd(in: text[end.upperBound...]) else { return nil }
            link = String(text[end.upperBound..<close])
            rest = text[text.index(after: close)...]
        } else if text.hasPrefix("**") {
            let start = text.index(text.startIndex, offsetBy: 2)
            guard let end = text.range(of: "**", range: start..<text.endIndex) else { return nil }
            name = String(text[start..<end.lowerBound])
            rest = text[end.upperBound...]
            if name.hasPrefix("["), let middle = name.range(of: "]("), let close = linkEnd(in: name[middle.upperBound...]),
               name.index(after: close) == name.endIndex {
                link = String(name[middle.upperBound..<close])
                name = String(name[name.index(after: name.startIndex)..<middle.lowerBound])
            }
        } else {
            return nil
        }
        name = Markdown.plain(name).trimmingCharacters(in: CharacterSet(charactersIn: " :"))
        guard !name.isEmpty else { return nil }
        return (name, link.flatMap(webPage), String(rest))
    }

    /// The ")" that ends a link, past any pairs inside the address.
    private static func linkEnd(in text: Substring) -> Substring.Index? {
        var open = 0
        for i in text.indices {
            if text[i] == "(" { open += 1 }
            if text[i] == ")" {
                if open == 0 { return i }
                open -= 1
            }
        }
        return nil
    }

    private static func webPage(_ address: String) -> URL? {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host?.isEmpty == false else { return nil }
        return url
    }

    static let anySymbol = "tag"
    /// All in macOS 14 and iOS 17. Any other emoji is a plain tag.
    static let symbols: [Unicode.Scalar: String] = [
        "\u{1F381}": "gift",
        "\u{1F6CD}": "bag", "\u{1F6D2}": "cart",
        "\u{1F37D}": "fork.knife", "\u{1F374}": "fork.knife", "\u{1F355}": "fork.knife", "\u{1F363}": "fork.knife",
        "\u{1F35C}": "fork.knife", "\u{1F354}": "fork.knife", "\u{1F32E}": "fork.knife", "\u{1F35D}": "fork.knife",
        "\u{1F373}": "frying.pan", "\u{1F382}": "birthday.cake", "\u{1F370}": "birthday.cake", "\u{1F9C1}": "birthday.cake",
        "\u{2615}": "cup.and.saucer", "\u{1F375}": "cup.and.saucer",
        "\u{1F377}": "wineglass", "\u{1F378}": "wineglass", "\u{1F942}": "wineglass", "\u{1F37A}": "mug",
        "\u{1F3E8}": "bed.double", "\u{1F6CF}": "bed.double", "\u{1F3E0}": "house", "\u{1F3E1}": "house",
        "\u{1F4CD}": "mappin.and.ellipse", "\u{1F5FA}": "map", "\u{1F3DB}": "building.columns", "\u{1F306}": "building.2",
        "\u{1F3D6}": "beach.umbrella", "\u{1F3DD}": "beach.umbrella", "\u{1F30A}": "water.waves", "\u{1F3C4}": "water.waves",
        "\u{1F3DE}": "mountain.2", "\u{26F0}": "mountain.2", "\u{1F97E}": "mountain.2", "\u{26FA}": "tent",
        "\u{1F39F}": "ticket", "\u{1F3AB}": "ticket", "\u{1F3AD}": "theatermasks",
        "\u{1F3B5}": "music.note", "\u{1F3B6}": "music.note", "\u{1F3B8}": "guitars", "\u{1F3AC}": "film", "\u{1F4FA}": "tv",
        "\u{1F4D6}": "book", "\u{1F4DA}": "books.vertical", "\u{1F4D5}": "book",
        "\u{1F3AE}": "gamecontroller", "\u{1F3B2}": "dice", "\u{1F9E9}": "puzzlepiece", "\u{1F9F8}": "teddybear",
        "\u{1F3A8}": "paintpalette", "\u{1F5BC}": "photo.artframe", "\u{1F3FA}": "paintpalette",
        "\u{1F455}": "tshirt", "\u{1F457}": "tshirt", "\u{1F9E5}": "tshirt", "\u{1F45F}": "shoeprints.fill",
        "\u{231A}": "applewatch", "\u{1F48D}": "sparkles", "\u{1F48E}": "sparkles", "\u{1F9F4}": "drop", "\u{1F9D6}": "sparkles",
        "\u{1F45C}": "handbag", "\u{1F392}": "backpack", "\u{1F9F3}": "suitcase",
        "\u{2708}": "airplane", "\u{1F697}": "car", "\u{1F699}": "car", "\u{1F686}": "tram", "\u{1F6A2}": "ferry", "\u{26F5}": "sailboat",
        "\u{1F6B2}": "bicycle", "\u{1F6BC}": "stroller", "\u{1F476}": "stroller",
        "\u{1FAB4}": "leaf", "\u{1F331}": "leaf", "\u{1F33F}": "leaf", "\u{1F490}": "camera.macro", "\u{1F338}": "camera.macro",
        "\u{1F43E}": "pawprint", "\u{1F436}": "pawprint", "\u{1F431}": "pawprint",
        "\u{1F4BB}": "laptopcomputer", "\u{1F5A5}": "desktopcomputer", "\u{1F4F1}": "iphone", "\u{1F3A7}": "headphones",
        "\u{1F50A}": "hifispeaker", "\u{1F4F7}": "camera", "\u{1F4F8}": "camera", "\u{1F50C}": "powerplug",
        "\u{1F6CB}": "sofa", "\u{1FA91}": "chair", "\u{1F4A1}": "lightbulb", "\u{1F56F}": "flame",
        "\u{1F527}": "wrench.adjustable", "\u{1F6E0}": "hammer", "\u{1F528}": "hammer",
        "\u{1F3CB}": "dumbbell", "\u{1F3C3}": "figure.run", "\u{26BD}": "soccerball", "\u{1F3C0}": "basketball", "\u{1F3BE}": "tennis.racket",
        "\u{2764}": "heart", "\u{1F393}": "graduationcap", "\u{1F4B3}": "creditcard", "\u{1F48A}": "pills", "\u{2B50}": "star",
    ]
}

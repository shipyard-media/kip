import Foundation

/// A street address Kip wrote in a reply, for the map under it (kip#199).
public struct StreetAddress: Hashable, Sendable {
    /// "1 Ferry Building"
    public var street: String
    public var city: String?
    public var state: String?
    public var zip: String?
    public var country: String?

    public init(street: String, city: String? = nil, state: String? = nil, zip: String? = nil, country: String? = nil) {
        self.street = street
        self.city = city
        self.state = state
        self.zip = zip
        self.country = country
    }

    /// On one line. This is all Apple's map service is asked about: never the words around the
    /// address, nor whose it is.
    public var line: String {
        let area = [state, zip].compactMap { $0 }.joined(separator: " ")
        return [street, city, area.isEmpty ? nil : area, country].compactMap { $0 }.joined(separator: ", ")
    }

    /// The house number: "221B" in "221B Baker Street", but not the "5th" in "5th Avenue".
    var number: String? {
        Self.words(street).first { $0.range(of: #"^\d+[a-z]?([-\x{2013}/]\d+[a-z]?)?$"#, options: .regularExpression) != nil }
    }

    /// Enough to put on a map: a house number, and the city or the postal code.
    var isWhole: Bool { number != nil && (city != nil || zip != nil) }

    /// Lowercase and without accents, split at spaces and commas. Hyphens and slashes stay.
    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.;()#")))
            .filter { !$0.isEmpty }
    }
}

/// What the map service found for an address. A wrong pin is worse than none, so it only counts
/// when it's the same house, on the same street, in the same place.
public struct FoundAddress: Hashable, Sendable {
    public var number: String?
    public var street: String?
    public var city: String?
    /// A part of the city, such as Brooklyn.
    public var area: String?
    public var state: String?
    public var zip: String?

    public init(number: String? = nil, street: String? = nil, city: String? = nil, area: String? = nil,
                state: String? = nil, zip: String? = nil) {
        self.number = number
        self.street = street
        self.city = city
        self.area = area
        self.state = state
        self.zip = zip
    }

    public func matches(_ asked: StreetAddress) -> Bool {
        guard let askedNumber = asked.number, let number, Self.sameNumber(askedNumber, number),
              let street, Self.sameStreet(asked.street, street) else { return false }
        if let askedZip = asked.zip, let zip { return Self.sameZip(askedZip, zip) }
        if let a = asked.state?.lowercased(), let b = state?.lowercased(), a.count == 2, b.count == 2, a != b { return false }
        guard let askedCity = asked.city.map(Self.joined), !askedCity.isEmpty else { return false }
        let cities = [city, area].compactMap { $0 }.map(Self.joined).filter { !$0.isEmpty }
        return cities.contains { $0.contains(askedCity) || askedCity.contains($0) }
    }

    /// The one match among what was found. Two are as good as none: Kip can't tell which is meant.
    public static func pick(for asked: StreetAddress, from found: [FoundAddress]) -> Int? {
        let matching = found.indices.filter { found[$0].matches(asked) }
        return matching.count == 1 ? matching[0] : nil
    }

    private static func joined(_ text: String) -> String { StreetAddress.words(text).joined(separator: " ") }

    /// "221B" is 221, and "1600" is an end of "1600-1610".
    private static func sameNumber(_ a: String, _ b: String) -> Bool {
        func ends(_ number: String) -> [String] {
            number.components(separatedBy: CharacterSet(charactersIn: "-\u{2013}/"))
                .map { $0.filter { $0.isASCII && $0.isNumber } }
                .filter { !$0.isEmpty }
        }
        let one = ends(a), other = ends(b)
        guard !one.isEmpty, !other.isEmpty else { return false }
        return one == other || (one.count == 1 && other.contains(one[0])) || (other.count == 1 && one.contains(other[0]))
    }

    /// They share a word that names the street: "Main" in "Main St" and "Main Street".
    private static func sameStreet(_ a: String, _ b: String) -> Bool {
        let others = names(b)
        return names(a).contains { x in
            others.contains { y in
                guard min(x.count, y.count) > 2 else { return x == y }
                // "Friedrichstr." is "Friedrichstra\u{00DF}e".
                return x.commonPrefix(with: y).count >= min(x.count, y.count, 5)
            }
        }
    }

    private static func names(_ street: String) -> [String] {
        StreetAddress.words(street).filter { word in
            !common.contains(word) && word.range(of: #"^\d+[a-z]?([-\x{2013}/]\d+[a-z]?)?$"#, options: .regularExpression) == nil
        }
    }

    /// Words that many streets have, so sharing one says nothing.
    private static let common: Set<String> = [
        "street", "st", "avenue", "ave", "av", "road", "rd", "drive", "dr", "boulevard", "blvd", "lane", "ln", "way",
        "court", "ct", "place", "pl", "square", "sq", "highway", "hwy", "parkway", "pkwy", "terrace", "ter", "circle", "cir",
        "north", "south", "east", "west", "n", "s", "e", "w", "ne", "nw", "se", "sw",
        "apt", "apartment", "suite", "ste", "unit", "floor", "fl",
        "rue", "via", "calle", "rua", "strasse", "stra\u{00DF}e", "str", "de", "la", "le", "del", "du", "des", "the",
    ]

    /// "94111-1234" is 94111, and "SW1A 2AA" is "sw1a2aa".
    private static func sameZip(_ a: String, _ b: String) -> Bool {
        func plain(_ zip: String) -> String {
            let short = zip.range(of: #"^\s*\d{5}-\d{4}\s*$"#, options: .regularExpression) == nil ? zip : String(zip.split(separator: "-")[0])
            return short.lowercased().filter { !$0.isWhitespace }
        }
        return plain(a) == plain(b)
    }
}

public enum Addresses {
    /// More than this in one reply is a list to read, not a map.
    static let most = 8

    /// The whole street addresses in a reply, in order, each once. Found on this device, by the
    /// same system feature that underlines addresses in Mail. Code is left out.
    public static func find(in reply: String) -> [StreetAddress] {
        // Nearly every reply ends here: no number, no address.
        guard reply.contains(where: \.isNumber),
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.address.rawValue) else { return [] }
        var found: [StreetAddress] = []
        for text in texts(in: reply) {
            for match in detector.matches(in: text, options: [], range: NSRange(text.startIndex..., in: text)) {
                guard let address = whole(match.addressComponents ?? [:]),
                      !found.contains(address) else { continue }
                found.append(address)
                if found.count == most { return found }
            }
        }
        return found
    }

    static func whole(_ parts: [NSTextCheckingKey: String]) -> StreetAddress? {
        func part(_ key: NSTextCheckingKey) -> String? {
            let words = parts[key]?.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            return words?.isEmpty == false ? words : nil
        }
        guard let street = part(.street) else { return nil }
        let address = StreetAddress(street: street, city: part(.city), state: part(.state), zip: part(.zip), country: part(.country))
        return address.isWhole ? address : nil
    }

    /// What the reply says, a piece at a time, without its Markdown marks.
    static func texts(in reply: String) -> [String] {
        Markdown.blocks(reply).flatMap { block -> [String] in
            switch block {
            case .heading(_, let text), .paragraph(let text), .quote(let text): return [text]
            case .list(let items): return items.map(\.text)
            case .table(let header, let rows, _): return header + rows.flatMap { $0 }
            case .code, .rule: return []
            }
        }.map(plain)
    }

    private static func plain(_ text: String) -> String {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)).map { String($0.characters) } ?? text
    }
}

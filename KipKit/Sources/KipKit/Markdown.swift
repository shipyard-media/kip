import Foundation

/// Kip's replies as blocks to lay out: headings, paragraphs, lists, quotes, code and tables.
/// Agents answer in Markdown, and showing it as typed ("## Plan", "| a | b |") is what made
/// replies read like a log. Inline styling (bold, italics, `code`, links) stays in each
/// block's text for `AttributedString` to read.
///
/// The parser is forgiving on purpose: a reply is drawn while it streams in, so an unclosed
/// code block or a half-typed table still has to come out as something sensible.
public enum MarkdownBlock: Hashable, Sendable {
    case heading(level: Int, text: String)
    /// Lines kept as written: in chat a single line break is meant.
    case paragraph(String)
    case list([MarkdownListItem])
    case quote(String)
    case code(language: String?, text: String)
    case table(header: [String], rows: [[String]], alignments: [MarkdownAlignment])
    case rule
}

public struct MarkdownListItem: Hashable, Sendable {
    public var text: String
    /// 0 for the outer list, 1 for a list inside it, and so on.
    public var depth: Int
    /// The number of an ordered item, nil for a bullet.
    public var number: Int?
    /// A task list item ("- [x] Done"), nil otherwise.
    public var checked: Bool?

    public init(text: String, depth: Int = 0, number: Int? = nil, checked: Bool? = nil) {
        self.text = text
        self.depth = depth
        self.number = number
        self.checked = checked
    }
}

public enum MarkdownAlignment: Hashable, Sendable {
    case leading, center, trailing
}

public enum Markdown {
    /// The blocks of `text`, in order.
    public static func blocks(_ text: String) -> [MarkdownBlock] {
        var parser = Parser(lines: text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n"))
        return parser.run()
    }

    /// True when `text` has nothing beyond plain paragraphs, so a simple text view will do.
    public static func isPlain(_ text: String) -> Bool {
        blocks(text).allSatisfy { if case .paragraph = $0 { return true } else { return false } }
    }

    /// Bold, italics, code and links; line breaks kept as written.
    public static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: escapingSingleTildes(text), options: options)) ?? AttributedString(text)
    }

    /// The words alone, with no Markdown in them.
    public static func plain(_ text: String) -> String {
        String(inline(text).characters)
    }

    /// The system's Markdown crosses out what's between two single tildes, so "~$149 or ~$200"
    /// lost its middle. Here a single one is a tilde, and only "~~two~~" cross out (kip#225).
    /// Code and web addresses stay as they are.
    static func escapingSingleTildes(_ text: String) -> String {
        guard text.contains("~") else { return text }
        let all = Array(text)
        /// How many of the same character stand from `i` on.
        func run(at i: Int) -> Int { all[i...].prefix { $0 == all[i] }.count }
        var out = ""
        var i = 0
        /// Where the word that `i` is in starts.
        var word = 0
        while i < all.count {
            let c = all[i]
            if c.isWhitespace { word = i + 1 }
            switch c {
            case "\\" where i + 1 < all.count:
                out += String(all[i...(i + 1)])
                i += 2
            case "`":
                let ticks = run(at: i)
                // To the end of the code, or past the ticks when nothing closes it.
                var end = i + ticks
                var j = end
                while j < all.count {
                    guard all[j] == "`" else { j += 1; continue }
                    let more = run(at: j)
                    j += more
                    if more == ticks { end = j; break }
                }
                out += String(all[i..<end])
                i = end
            case "~":
                let tildes = run(at: i)
                let isAddress = String(all[word..<i]).contains("://")
                out += tildes == 1 && !isAddress ? "\\~" : String(repeating: "~", count: tildes)
                i += tildes
            default:
                out.append(c)
                i += 1
            }
        }
        return out
    }

    private struct Parser {
        let lines: [String]
        var i = 0
        var out: [MarkdownBlock] = []

        init(lines: [String]) { self.lines = lines }

        mutating func run() -> [MarkdownBlock] {
            while i < lines.count {
                let line = lines[i]
                if line.trimmingCharacters(in: .whitespaces).isEmpty {
                    i += 1
                } else if let fence = Self.fence(line) {
                    code(fence)
                } else if let heading = Self.heading(line) {
                    out.append(heading)
                    i += 1
                } else if Self.isRule(line) {
                    out.append(.rule)
                    i += 1
                } else if isTableStart(at: i) {
                    table()
                } else if Self.listItem(line) != nil {
                    list()
                } else if Self.quoteText(line) != nil {
                    quote()
                } else {
                    paragraph()
                }
            }
            return out
        }

        // MARK: Code

        /// The fence's character and length, and the language after it: "```swift".
        static func fence(_ line: String) -> (char: Character, count: Int, language: String?)? {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let first = t.first, first == "`" || first == "~" else { return nil }
            let count = t.prefix { $0 == first }.count
            guard count >= 3 else { return nil }
            let info = t.dropFirst(count).trimmingCharacters(in: .whitespaces)
            // A backtick fence's info string can't hold a backtick.
            if first == "`", info.contains("`") { return nil }
            let language = info.split(separator: " ").first.map(String.init)
            return (first, count, language?.isEmpty == false ? language : nil)
        }

        mutating func code(_ fence: (char: Character, count: Int, language: String?)) {
            i += 1
            var body: [String] = []
            while i < lines.count {
                let t = lines[i].trimmingCharacters(in: .whitespaces)
                if t.first == fence.char, t.prefix(while: { $0 == fence.char }).count >= fence.count,
                   t.allSatisfy({ $0 == fence.char }) {
                    i += 1
                    break
                }
                body.append(lines[i])
                i += 1
            }
            out.append(.code(language: fence.language, text: body.joined(separator: "\n")))
        }

        // MARK: Headings and rules

        static func heading(_ line: String) -> MarkdownBlock? {
            let t = line.trimmingCharacters(in: .whitespaces)
            let level = t.prefix { $0 == "#" }.count
            guard (1...6).contains(level) else { return nil }
            let rest = t.dropFirst(level)
            guard rest.isEmpty || rest.first == " " else { return nil }
            var text = rest.trimmingCharacters(in: .whitespaces)
            // A closing run of #s is decoration: "## Plan ##".
            while text.hasSuffix("#") { text.removeLast() }
            return .heading(level: level, text: text.trimmingCharacters(in: .whitespaces))
        }

        static func isRule(_ line: String) -> Bool {
            let t = line.filter { !$0.isWhitespace }
            guard t.count >= 3, let first = t.first, "-*_".contains(first) else { return false }
            return t.allSatisfy { $0 == first }
        }

        // MARK: Tables

        func isTableStart(at index: Int) -> Bool {
            guard index + 1 < lines.count, lines[index].contains("|") else { return false }
            return Self.alignments(lines[index + 1]) != nil
        }

        /// The delimiter row under a table's header: "| :--- | ---: |".
        static func alignments(_ line: String) -> [MarkdownAlignment]? {
            let cells = Self.cells(line)
            guard !cells.isEmpty, line.contains("-") else { return nil }
            var result: [MarkdownAlignment] = []
            for cell in cells {
                let c = cell.trimmingCharacters(in: .whitespaces)
                let core = c.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
                guard !core.isEmpty, core.allSatisfy({ $0 == "-" }) else { return nil }
                switch (c.hasPrefix(":"), c.hasSuffix(":")) {
                case (true, true): result.append(.center)
                case (false, true): result.append(.trailing)
                default: result.append(.leading)
                }
            }
            return result
        }

        static func cells(_ line: String) -> [String] {
            var t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("|") { t.removeFirst() }
            if t.hasSuffix("|"), !t.hasSuffix("\\|") { t.removeLast() }
            // Split on pipes that aren't escaped.
            var cells: [String] = []
            var current = ""
            var escaped = false
            for ch in t {
                if escaped {
                    current.append(ch)
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "|" {
                    cells.append(current.trimmingCharacters(in: .whitespaces))
                    current = ""
                } else {
                    current.append(ch)
                }
            }
            cells.append(current.trimmingCharacters(in: .whitespaces))
            return cells
        }

        mutating func table() {
            let header = Self.cells(lines[i])
            let aligns = Self.alignments(lines[i + 1]) ?? []
            i += 2
            var rows: [[String]] = []
            while i < lines.count, lines[i].contains("|"), !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                var row = Self.cells(lines[i])
                // Every row as wide as the header, so the columns line up.
                if row.count < header.count { row += Array(repeating: "", count: header.count - row.count) }
                rows.append(Array(row.prefix(header.count)))
                i += 1
            }
            var alignments = Array(aligns.prefix(header.count))
            if alignments.count < header.count {
                alignments += Array(repeating: .leading, count: header.count - alignments.count)
            }
            out.append(.table(header: header, rows: rows, alignments: alignments))
        }

        // MARK: Lists

        /// An item's indent (in spaces), number (nil for a bullet) and text.
        static func listItem(_ line: String) -> (indent: Int, number: Int?, text: String)? {
            var indent = 0
            var rest = Substring(line)
            while let c = rest.first, c == " " || c == "\t" {
                indent += c == "\t" ? 4 : 1
                rest = rest.dropFirst()
            }
            if let c = rest.first, "-*+".contains(c), rest.dropFirst().first == " " {
                return (indent, nil, String(rest.dropFirst(2)))
            }
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            guard (1...9).contains(digits.count) else { return nil }
            let after = rest.dropFirst(digits.count)
            guard let mark = after.first, mark == "." || mark == ")", after.dropFirst().first == " " else { return nil }
            return (indent, Int(digits), String(after.dropFirst(2)))
        }

        /// Bullets and numbers in a row are two lists (kip#236), except further in.
        mutating func list() {
            var items: [MarkdownListItem] = []
            var indents: [Int] = []
            func startsAnother(_ item: (indent: Int, number: Int?, text: String)) -> Bool {
                guard let first = items.first, let outer = indents.first else { return false }
                return item.indent <= outer && (item.number == nil) != (first.number == nil)
            }
            while i < lines.count {
                let line = lines[i]
                if let item = Self.listItem(line) {
                    if startsAnother(item) { break }
                    // How deep this item sits: deeper than an item above it if it's indented past it.
                    while let last = indents.last, item.indent < last { indents.removeLast() }
                    if indents.isEmpty || item.indent > indents.last! { indents.append(item.indent) }
                    var text = String(item.text.drop { $0 == " " || $0 == "\t" })
                    var checked: Bool?
                    // The Mac counts the same boxes the same way (kip#161): only one with words after it.
                    for (box, value) in [("[ ] ", false), ("[x] ", true), ("[X] ", true)]
                    where text.hasPrefix(box) && !text.dropFirst(box.count).allSatisfy(\.isWhitespace) {
                        checked = value
                        text = String(text.dropFirst(box.count))
                        break
                    }
                    items.append(MarkdownListItem(text: text.trimmingCharacters(in: .whitespaces),
                                                  depth: indents.count - 1, number: item.number, checked: checked))
                    i += 1
                } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                    // A blank line ends the list unless another item follows it.
                    var j = i + 1
                    while j < lines.count, lines[j].trimmingCharacters(in: .whitespaces).isEmpty { j += 1 }
                    guard j < lines.count, let next = Self.listItem(lines[j]) else { break }
                    // Bullets and then numbers, or the other way round, are two lists.
                    if let outer = indents.first, let first = items.first, next.indent <= outer,
                       (next.number == nil) != (first.number == nil) { break }
                    i = j
                } else if !items.isEmpty, Self.startsBlock(line) == false {
                    // A line carried on from the item above.
                    items[items.count - 1].text += "\n" + line.trimmingCharacters(in: .whitespaces)
                    i += 1
                } else {
                    break
                }
            }
            out.append(.list(items))
        }

        // MARK: Quotes and paragraphs

        static func quoteText(_ line: String) -> String? {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix(">") else { return nil }
            let rest = t.dropFirst()
            return String(rest.first == " " ? rest.dropFirst() : rest)
        }

        mutating func quote() {
            var body: [String] = []
            while i < lines.count, let text = Self.quoteText(lines[i]) {
                body.append(text)
                i += 1
            }
            out.append(.quote(body.joined(separator: "\n")))
        }

        static func startsBlock(_ line: String) -> Bool {
            fence(line) != nil || heading(line) != nil || isRule(line) || listItem(line) != nil || quoteText(line) != nil
        }

        mutating func paragraph() {
            var body: [String] = []
            while i < lines.count {
                let line = lines[i]
                if line.trimmingCharacters(in: .whitespaces).isEmpty { break }
                if !body.isEmpty, Self.startsBlock(line) || isTableStart(at: i) { break }
                body.append(line.trimmingCharacters(in: .whitespaces))
                i += 1
            }
            out.append(.paragraph(body.joined(separator: "\n")))
        }
    }
}

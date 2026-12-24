import Foundation

/// A list to tick off in a reply (kip#161): "- [ ] Headlamp". Ordinary bullets stay text.
public struct TickList: Hashable, Sendable {
    public struct Item: Identifiable, Hashable, Sendable {
        /// Its number among all the things to tick in the request's replies, from 0. The Mac
        /// counts the same way.
        public var id: Int
        public var text: String
        public var depth: Int
        /// As it was written. What you ticked since is kept apart.
        public var done: Bool
    }

    public struct Group: Hashable, Sendable {
        public var title: String?
        public var items: [Item]
    }

    public var name: String?
    public var groups: [Group]

    public var items: [Item] { groups.flatMap(\.items) }

    /// Things shown before Show All.
    public static let shown = 12

    /// The groups with only the first `count` things in them.
    public func first(_ count: Int) -> [Group] {
        var left = count
        return groups.compactMap { group in
            guard left > 0 else { return nil }
            let items = Array(group.items.prefix(left))
            left -= items.count
            return Group(title: group.title, items: items)
        }
    }

    /// The things you've ticked, with what you changed since laid over the list as written.
    public func done(with ticks: [Int: Bool]) -> Set<Int> {
        Set(items.filter { ticks[$0.id] ?? $0.done }.map(\.id))
    }

    /// The list as text, for Copy.
    public func text(with ticks: [Int: Bool]) -> String {
        let done = done(with: ticks)
        var lines: [String] = name.map { [$0] } ?? []
        for group in groups {
            if let title = group.title { lines.append(title) }
            lines += group.items.map { (done.contains($0.id) ? "\u{2713} " : "\u{25CB} ") + $0.text }
        }
        return lines.joined(separator: "\n")
    }
}

/// A story in a reply, which opens as a book (kip#164): a "# 📖 Title" line, then pages with a
/// "---" line between them. Any other app shows it as an ordinary reply.
public struct Story: Hashable, Sendable {
    public var title: String
    public var pages: [String]

    static let mark = "\u{1F4D6}"

    /// The story in `text` and the words before it, or nil when it holds none.
    static func find(in text: String) -> (before: String, story: Story)? {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var inCode = false
        guard let start = lines.firstIndex(where: { line in
            let bare = line.trimmingCharacters(in: .whitespaces)
            if bare.hasPrefix("```") { inCode.toggle() }
            return !inCode && title(in: bare) != nil
        }), let title = title(in: lines[start].trimmingCharacters(in: .whitespaces)) else { return nil }
        var pages: [String] = []
        var page: [String] = []
        func turn() {
            let words = page.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !words.isEmpty { pages.append(words) }
            page = []
        }
        for line in lines[(start + 1)...] {
            let bare = line.trimmingCharacters(in: .whitespaces)
            if bare.count >= 3, bare.allSatisfy({ $0 == "-" }) { turn() } else { page.append(line) }
        }
        turn()
        let before = lines[..<start].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (before, Story(title: title, pages: pages))
    }

    private static func title(in line: String) -> String? {
        guard line.hasPrefix("#") else { return nil }
        let words = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
        guard words.hasPrefix(mark) else { return nil }
        // Some models follow the emoji with a variation selector.
        let title = plain(String(words.dropFirst())).trimmingCharacters(in: CharacterSet(charactersIn: " *_\u{FE0F}"))
        return title.isEmpty ? nil : title
    }

    /// Without the Markdown, for Copy.
    public var plainText: String {
        ([title] + pages.map(Self.plain)).joined(separator: "\n\n")
    }

    /// A page's words with no Markdown in them.
    public static func plain(_ page: String) -> String { Markdown.plain(page) }

    /// Which of `count` covers it gets: always the same one for the same title.
    public func cover(of count: Int) -> Int {
        guard count > 0 else { return 0 }
        // Not `hashValue`, which differs each time the app starts.
        let sum = title.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) ^ $1.value }
        return Int(sum % UInt32(count))
    }
}

/// A reply split into what it holds: words, a list to tick, a few picks, a story.
public enum ReplyPart: Hashable, Sendable {
    case words([MarkdownBlock])
    case ticks(TickList)
    case picks(PickList)
    case story(Story)

    /// `firstItem` is how many things there were to tick in the request's earlier replies.
    /// Without `ticks`, a list to tick stays with the words. While the reply `isStreaming`, its
    /// last line is left out for as long as it could still become part of a card, so nothing
    /// shows as text first.
    public static func parts(of text: String, firstItem: Int = 0, ticks: Bool = true, isStreaming: Bool = false) -> [ReplyPart] {
        func words(_ text: String) -> [ReplyPart] {
            if text.isEmpty { return [] }
            var blocks = Markdown.blocks(text)
            if isStreaming { blocks = settled(blocks) }
            return parts(ofWords: blocks, firstItem: firstItem, ticks: ticks, isStreaming: isStreaming)
        }
        if let found = Story.find(in: text) {
            return words(found.before) + [.story(found.story)]
        }
        return words(text)
    }

    /// Whether it's words alone, with nothing to tick, pick or open.
    public static func isWords(_ parts: [ReplyPart]) -> Bool {
        parts.allSatisfy { if case .words = $0 { return true } else { return false } }
    }

    /// The blocks of a reply that's still being written, without a last line that may yet turn
    /// into something else: a bullet with nothing after it, the first letters of a pick or a box,
    /// or the heading of what comes next.
    static func settled(_ blocks: [MarkdownBlock]) -> [MarkdownBlock] {
        var blocks = blocks
        guard let end = blocks.last else { return blocks }
        switch end {
        case .list(var items):
            guard let last = items.last else { return blocks }
            if let line = last.text.range(of: "\n", options: .backwards), isOnlyAMarker(String(last.text[line.upperBound...])) {
                // The next item's bullet, which reads as more of this one until its first letter.
                items[items.count - 1].text = String(last.text[..<line.lowerBound])
                blocks[blocks.count - 1] = .list(items)
                return blocks
            }
            guard mayChange(last, after: items.dropLast()) else { return blocks }
            items.removeLast()
            blocks.removeLast()
            if !items.isEmpty {
                blocks.append(.list(items))
                return blocks
            }
        case .paragraph(let text):
            var lines = text.components(separatedBy: "\n")
            guard let last = lines.last, isOnlyAMarker(last) else { break }
            lines.removeLast()
            blocks.removeLast()
            if !lines.isEmpty { blocks.append(.paragraph(lines.joined(separator: "\n"))) }
        default:
            break
        }
        while let last = blocks.last, title(of: last) != nil { blocks.removeLast() }
        return blocks
    }

    private static func mayChange(_ item: MarkdownListItem, after others: ArraySlice<MarkdownListItem>) -> Bool {
        if item.text.isEmpty, item.checked == nil { return true }
        if others.allSatisfy({ $0.checked != nil }), item.checked == nil, ["[", "[ ", "[ ]", "[x", "[x]"].contains(item.text) { return true }
        return PickList.Pick(item.text) == nil && PickList.Pick.couldBecomeOne(item.text)
            && others.allSatisfy { PickList.Pick($0.text) != nil }
    }

    /// "-", "1." or "##" with nothing after it yet.
    private static func isOnlyAMarker(_ line: String) -> Bool {
        if ["-", "*", "+"].contains(line) { return true }
        if !line.isEmpty, line.count <= 6, line.allSatisfy({ $0 == "#" }) { return true }
        let number = line.hasSuffix(".") ? line.dropLast() : line[...]
        return (1...2).contains(number.count) && number.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// How many things to tick a text holds.
    public static func itemCount(in text: String) -> Int {
        // The quick look keeps long ordinary replies cheap.
        guard text.contains("[") else { return 0 }
        return Markdown.blocks(text).reduce(0) { sum, block in
            guard case .list(let items) = block else { return sum }
            return sum + items.filter { $0.checked != nil }.count
        }
    }

    private static func parts(ofWords blocks: [MarkdownBlock], firstItem: Int, ticks: Bool, isStreaming: Bool) -> [ReplyPart] {
        var parts: [ReplyPart] = []
        var words: [MarkdownBlock] = []
        var next = firstItem
        var i = 0
        while i < blocks.count {
            if let (list, end) = picks(in: blocks, from: i, title: words.last.flatMap(title(of:)), isStreaming: isStreaming) {
                if list.groups[0].title != nil { words.removeLast() }
                if !words.isEmpty { parts.append(.words(words)) }
                words = []
                parts.append(.picks(list))
                i = end
                continue
            }
            guard ticks, let items = boxes(in: blocks[i]) else {
                words.append(blocks[i])
                i += 1
                continue
            }
            // The headings right above the list are its name and its first group's.
            let titles = trailingTitles(of: words, most: 2)
            words.removeLast(titles.count)
            var list = TickList(name: titles.count == 2 ? titles[0] : nil,
                                groups: groups(of: items, title: titles.last, next: &next))
            i += 1
            // Lists that follow, each under its own heading, are more of the same list.
            while i < blocks.count {
                if let more = boxes(in: blocks[i]) {
                    list.groups += groups(of: more, title: nil, next: &next)
                    i += 1
                } else if let title = title(of: blocks[i]), i + 1 < blocks.count, let more = boxes(in: blocks[i + 1]) {
                    list.groups += groups(of: more, title: title, next: &next)
                    i += 2
                } else {
                    break
                }
            }
            if list.name == nil, list.groups.count == 1 {
                list.name = list.groups[0].title
                list.groups[0].title = nil
            }
            if !words.isEmpty { parts.append(.words(words)) }
            words = []
            parts.append(.ticks(list))
        }
        if !words.isEmpty { parts.append(.words(words)) }
        return parts
    }

    /// The picks from block `start` on, with those under headings of their own right after them,
    /// and the block they end before. nil when they don't make a card.
    private static func picks(in blocks: [MarkdownBlock], from start: Int, title: String?, isStreaming: Bool) -> (list: PickList, end: Int)? {
        func group(at i: Int, title: String?) -> PickList.Group? {
            guard i < blocks.count, case .list(let items) = blocks[i], let picks = PickList.picks(in: items) else { return nil }
            return PickList.Group(title: title, picks: picks)
        }
        guard let first = group(at: start, title: title) else { return nil }
        var list = PickList(groups: [first])
        var end = start + 1
        while end < blocks.count, let title = Self.title(of: blocks[end]), let next = group(at: end + 1, title: title) {
            list.groups.append(next)
            end += 2
        }
        // The first of them shows as soon as it's written, if others may follow it.
        let isUnfinished = isStreaming && end == blocks.count && list.picks.count <= PickList.count.upperBound
        return list.isCard || isUnfinished ? (list, end) : nil
    }

    /// The items of a list that has something to tick.
    private static func boxes(in block: MarkdownBlock) -> [MarkdownListItem]? {
        guard case .list(let items) = block, items.contains(where: { $0.checked != nil }) else { return nil }
        return items
    }

    /// Up to `most` headings in a row at the end of the words before a list.
    private static func trailingTitles(of words: [MarkdownBlock], most: Int) -> [String] {
        words.reversed().prefix(most).prefix { title(of: $0) != nil }.compactMap { title(of: $0) }.reversed()
    }

    /// A heading, or a short line that's all bold, which is how many models write one.
    static func title(of block: MarkdownBlock) -> String? {
        switch block {
        case .heading(_, let text):
            return plainTitle(text)
        case .paragraph(let text):
            guard text.count < 60, !text.contains("\n"), text.hasPrefix("**"),
                  text.hasSuffix("**") || text.hasSuffix("**:"),
                  text.components(separatedBy: "**").count == 3 else { return nil }
            return plainTitle(text)
        default:
            return nil
        }
    }

    private static func plainTitle(_ text: String) -> String {
        Story.plain(text).trimmingCharacters(in: CharacterSet(charactersIn: " :*"))
    }

    /// Items with no box in between ("Clothes") name the ones after them.
    private static func groups(of items: [MarkdownListItem], title: String?, next: inout Int) -> [TickList.Group] {
        var groups = [TickList.Group(title: title, items: [])]
        for item in items {
            if let checked = item.checked {
                groups[groups.count - 1].items.append(TickList.Item(id: next, text: item.text, depth: item.depth, done: checked))
                next += 1
            } else {
                groups.append(TickList.Group(title: plainTitle(item.text), items: []))
            }
        }
        return groups.filter { !$0.items.isEmpty }
    }
}

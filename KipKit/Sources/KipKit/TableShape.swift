import CoreGraphics
import Foundation

/// How a table in a reply is laid out (kip#228): which columns are numbers, whether its last row
/// is a total, and how wide each column gets.
public struct TableShape: Hashable, Sendable {
    public var header: [String]
    /// As many cells in each as there are headers.
    public var rows: [[String]]
    public var alignments: [MarkdownAlignment]
    public var hasTotal: Bool

    public init(header: [String], rows: [[String]], alignments: [MarkdownAlignment]) {
        self.header = header
        let rows = rows.map { row in header.indices.map { $0 < row.count ? row[$0] : "" } }
        self.rows = rows
        self.alignments = header.indices.map { column in
            // The first column names the rows.
            if column > 0, Self.isNumbers(rows.map { $0[column] }) { return .trailing }
            return column < alignments.count ? alignments[column] : .leading
        }
        hasTotal = rows.count > 1 && Self.isTotal(rows.last?.first ?? "")
    }

    /// The header and the rows under it.
    public var lines: [[String]] { [header] + rows }

    // MARK: What's in it

    /// "207", "$1,240.50", "~15%", "3 h", "+2" or "-". An empty cell says nothing either way.
    static func isNumbers(_ cells: [String]) -> Bool {
        let cells = cells.map { Markdown.plain($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let dashes: Set<String> = ["-", "\u{2013}", "\u{2014}", "n/a", "N/A"]
        guard cells.contains(where: { !dashes.contains($0) }) else { return false }
        return cells.allSatisfy { dashes.contains($0) || isNumber($0) }
    }

    /// A number with a sign or a currency before it, and a short unit after it.
    private static func isNumber(_ cell: String) -> Bool {
        cell.range(of: #"^[~\x{2248}<>+\x{2212}-]?\s?(\p{Sc}|[A-Z]{1,3}(\p{Sc}|\s))?\s?[\x{2212}-]?\d[\d.,\x{202F}\x{00A0} ]*(\s?[\x{2013}-]\s?\p{Sc}?\d[\d.,]*)?\s?(%|\p{Sc}|\p{L}{1,4}\.?)?$"#,
                   options: .regularExpression) != nil
    }

    private static func isTotal(_ cell: String) -> Bool {
        let words = Markdown.plain(cell).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " :"))
        return ["total", "totals", "grand total", "sum", "all", "together", "gesamt", "summe", "totaal", "totale", "somme", "suma", "\u{5408}\u{8BA1}", "\u{5408}\u{8A08}"].contains(words)
            || words.hasPrefix("total ")
    }

    // MARK: Widths

    /// The space between two columns.
    public static let gap: CGFloat = 12
    /// The share the first column asks for, with two or more numbers beside it.
    static let firstShare: CGFloat = 0.46

    /// Each column's width when they all fit in `width`, sharing all of it. nil when they can't:
    /// a column is never narrower than its longest word.
    /// - Parameters:
    ///   - least: the longest word in each column.
    ///   - most: the longest cell in each column, on one line.
    public static func fit(least: [CGFloat], most: [CGFloat], in width: CGFloat) -> [CGFloat]? {
        let count = least.count
        guard count > 0, count == most.count else { return nil }
        let room = width - gap * CGFloat(count - 1)
        guard least.reduce(0, +) <= room + 0.5 else { return nil }
        guard count > 1 else { return [room] }
        // One line for every cell, if there's room for that; otherwise the longest wrap.
        let fitsOnALine = most.reduce(0, +) <= room
        let floor = fitsOnALine ? most : least
        let first = count > 2 ? firstShare : 0.5
        let shares: [CGFloat]
        if fitsOnALine {
            shares = [first] + Array(repeating: (1 - first) / CGFloat(count - 1), count: count - 1)
        } else {
            // A column with more to say gets more of the room.
            let sizes = most.map { max($0, 1).squareRoot() }
            let all = sizes.reduce(0, +)
            shares = sizes.map { $0 / all }
        }
        var widths = zip(shares, floor).map { max($0 * room, $1) }
        // What the wide ones needed comes from those that have more than they need.
        let over = widths.reduce(0, +) - room
        let spare = zip(widths, floor).map { $0 - $1 }
        let allSpare = spare.reduce(0, +)
        if over > 0, allSpare > 0 {
            widths = zip(widths, spare).map { $0 - $1 / allSpare * over }
        }
        return widths
    }

    /// Each column's width when the table scrolls beside its first column: one line where that
    /// isn't too long, and set so the card's right edge cuts a column in half. That shows
    /// there's more.
    public static func scrolling(least: [CGFloat], most: [CGFloat], in width: CGFloat) -> [CGFloat] {
        guard least.count > 1, least.count == most.count else { return most }
        let longest = max(width * 0.42, 60)
        var widths = zip(least, most).map { max(min($1, longest), min($0, longest)) }
        /// What's seen of the other columns.
        let seen = width - widths[0]
        var start: CGFloat = 0
        // The last column the edge can cut, by making the ones before it a little wider.
        var cut: (column: Int, extra: CGFloat)?
        for column in 1..<widths.count {
            start += gap
            let extra = seen - (start + widths[column] / 2)
            if extra < 0 { break }
            cut = (column, extra)
            start += widths[column]
        }
        guard let cut, cut.column > 1 else { return widths }
        for column in 1..<cut.column { widths[column] += cut.extra / CGFloat(cut.column - 1) }
        return widths
    }
}

import KipKit
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A table in a reply, on a card as wide as the chat (kip#228). Its columns share the width. When
/// they can't, the first one stays put and the others scroll beside it.
struct TableCard: View {
    private let shape: TableShape
    @ScaledMetric(relativeTo: .subheadline) private var size = TableCard.textSize
    @ScaledMetric(relativeTo: .caption) private var headerSize = TableCard.headerTextSize

    init(header: [String], rows: [[String]], alignments: [MarkdownAlignment]) {
        shape = TableShape(header: header, rows: rows, alignments: alignments)
    }

    #if os(macOS)
    private static let textSize: CGFloat = 13
    private static let headerTextSize: CGFloat = 11
    #else
    private static let textSize: CGFloat = 14
    private static let headerTextSize: CGFloat = 12
    #endif
    private static let side: CGFloat = 14
    private static let radius: CGFloat = 14

    var body: some View {
        let widths = Widths(shape, size: size, headerSize: headerSize)
        // The first of the two that fits: the whole table says how much room it needs at least.
        ViewThatFits(in: .horizontal) {
            grid(.sharing(least: widths.least, most: widths.most))
                .padding(.horizontal, Self.side)
            ScrollingTable(widths: widths, side: Self.side) { grid($0) }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background)
        .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .strokeBorder(.separator, lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tableCard")
    }

    private func grid(_ columns: TableGrid.Columns) -> some View {
        let lines = shape.lines
        return TableGrid(columns: columns, count: shape.header.count) {
            ForEach(lines.indices, id: \.self) { line in
                ForEach(shape.header.indices, id: \.self) { column in
                    cell(lines[line][column], line: line, column: column)
                }
                // Under the last row there's the card's edge.
                Rectangle()
                    .fill(.separator)
                    .frame(height: line == lines.count - 1 ? 0 : 0.5)
                    .accessibilityHidden(true)
            }
        }
    }

    private func cell(_ text: String, line: Int, column: Int) -> some View {
        let isHeader = line == 0
        let isTotal = shape.hasTotal && line == shape.lines.count - 1
        let alignment = shape.alignments[column]
        return Text(RichText.inline(text))
            .font(.system(size: isHeader ? headerSize : size, weight: isTotal ? .semibold : .regular))
            .monospacedDigit()
            .foregroundStyle(isHeader ? .secondary : .primary)
            .multilineTextAlignment(alignment.text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: alignment.frame)
            .padding(.vertical, 8)
            .accessibilityAddTraits(isHeader ? .isHeader : [])
            #if os(macOS)
            .textSelection(.enabled)
            #endif
    }

    /// How wide each column's longest word and longest cell are.
    struct Widths {
        var least: [CGFloat]
        var most: [CGFloat]

        init(_ shape: TableShape, size: CGFloat, headerSize: CGFloat) {
            // As wide as the text ever gets, so a word is never broken.
            let font = Self.font(size), headerFont = Self.font(headerSize)
            func width(_ text: String, _ font: NSObject) -> CGFloat {
                ceil((text as NSString).size(withAttributes: [.font: font]).width) + 1
            }
            func longestWord(_ text: String, _ font: NSObject) -> CGFloat {
                text.split(whereSeparator: \.isWhitespace).map { width(String($0), font) }.max() ?? 0
            }
            least = []
            most = []
            for column in shape.header.indices {
                let title = Markdown.plain(shape.header[column])
                let cells = shape.rows.map { Markdown.plain($0[column]) }
                let word = longestWord(title, headerFont)
                least.append(cells.map { longestWord($0, font) }.reduce(word, max))
                // A title over numbers wraps before it takes room from the names.
                let whole = shape.alignments[column] == .trailing ? word : width(title, headerFont)
                most.append(cells.flatMap { $0.components(separatedBy: "\n") }.map { width($0, font) }.reduce(whole, max))
            }
        }

        #if os(macOS)
        private static func font(_ size: CGFloat) -> NSObject { NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold) }
        #else
        private static func font(_ size: CGFloat) -> NSObject { UIFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold) }
        #endif
    }
}

private extension MarkdownAlignment {
    var frame: Alignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    var text: TextAlignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

/// The table when it's wider than the card: the first column over the start of the same table,
/// which scrolls under it. Both lay out every cell, so their rows are equally tall.
private struct ScrollingTable<Grid: View>: View {
    let widths: TableCard.Widths
    let side: CGFloat
    @ViewBuilder let grid: (TableGrid.Columns) -> Grid

    /// How much of the table shows. Until it's known the columns have their own widths, and
    /// after that only a little more, so the card keeps its height.
    @State private var room: CGFloat = 0

    private static var fade: CGFloat { 28 }

    var body: some View {
        let columns = TableShape.scrolling(least: widths.least, most: widths.most, in: max(room - side, 0))
        ZStack(alignment: .topLeading) {
            ScrollView(.horizontal, showsIndicators: false) {
                grid(.fixed(columns))
                    .padding(.leading, side)
                    // The last column can come out from under the fade.
                    .padding(.trailing, Self.fade)
            }
            .mask {
                HStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Self.fade)
                }
            }
            grid(.fixed(columns))
                .padding(.leading, side)
                .frame(width: side + (columns.first ?? 0) + TableShape.gap / 2, alignment: .leading)
                .clipped()
                .background(.background)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onChange(of: geometry.size.width, initial: true) { _, now in room = now }
            }
        }
    }
}

/// Rows of cells with a thin line after each row: `count` cells, then the line.
struct TableGrid: Layout {
    enum Columns {
        /// Sharing the width there is.
        case sharing(least: [CGFloat], most: [CGFloat])
        case fixed([CGFloat])
    }

    let columns: Columns
    let count: Int

    struct Cache {
        var widths: [CGFloat] = []
        var heights: [CGFloat] = []
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        cache = measure(proposal.width, subviews: subviews)
        return CGSize(width: total(cache.widths), height: cache.heights.reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        cache = measure(bounds.width, subviews: subviews)
        var y = bounds.minY
        for (row, start) in stride(from: 0, to: subviews.count, by: count + 1).enumerated() {
            let height = cache.heights[row]
            var x = bounds.minX
            for column in 0..<count where start + column < subviews.count {
                subviews[start + column].place(at: CGPoint(x: x, y: y + height / 2), anchor: .leading,
                                               proposal: ProposedViewSize(width: cache.widths[column], height: height))
                x += cache.widths[column] + TableShape.gap
            }
            if start + count < subviews.count {
                subviews[start + count].place(at: CGPoint(x: bounds.minX, y: y + height), anchor: .bottomLeading,
                                              proposal: ProposedViewSize(width: total(cache.widths), height: nil))
            }
            y += height
        }
    }

    private func measure(_ width: CGFloat?, subviews: Subviews) -> Cache {
        let widths: [CGFloat]
        switch columns {
        case .fixed(let fixed):
            widths = fixed
        case .sharing(let least, let most):
            // Asked how wide it wants to be, it says how narrow it can get.
            widths = width.flatMap { $0.isFinite ? TableShape.fit(least: least, most: most, in: $0) : nil } ?? least
        }
        var heights: [CGFloat] = []
        for start in stride(from: 0, to: subviews.count, by: count + 1) {
            var height: CGFloat = 0
            for column in 0..<count where start + column < subviews.count {
                height = max(height, subviews[start + column].sizeThatFits(ProposedViewSize(width: widths[column], height: nil)).height)
            }
            heights.append(height)
        }
        return Cache(widths: widths, heights: heights)
    }

    private func total(_ widths: [CGFloat]) -> CGFloat {
        widths.reduce(0, +) + TableShape.gap * CGFloat(max(count - 1, 0))
    }
}

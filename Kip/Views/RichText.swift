import KipKit
import SwiftUI

/// A reply from Kip laid out the way it was written: headings, lists, quotes, tables and code
/// blocks, with bold, italics, links and `code` inside them. Uses the system's own text styles,
/// so it reads like Notes rather than a terminal.
struct RichText: View {
    let blocks: [MarkdownBlock]
    /// Only as wide as its words, with this much free space beside it that a table or code may
    /// use. nil: the whole width.
    var reach: CGFloat?

    init(text: String) { blocks = Markdown.blocks(text) }
    init(blocks: [MarkdownBlock], reach: CGFloat? = nil) {
        self.blocks = blocks
        self.reach = reach
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                BlockView(block: block, isFirst: index == 0)
                    .padding(.trailing, block.isWide ? -(reach ?? 0) : 0)
            }
        }
        .frame(maxWidth: reach == nil ? .infinity : nil, alignment: .leading)
    }

    /// Bold, italics, code and links; line breaks kept as written.
    static func inline(_ text: String) -> AttributedString { Markdown.inline(text) }
}

private extension MarkdownBlock {
    /// Scrolls sideways when it doesn't fit, so it takes what room there is.
    var isWide: Bool {
        switch self {
        case .table, .code: true
        default: false
        }
    }
}

private struct BlockView: View {
    let block: MarkdownBlock
    let isFirst: Bool

    var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(RichText.inline(text))
                .font(font(for: level))
                .padding(.top, isFirst ? 0 : 6)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            Text(RichText.inline(text))
                .fixedSize(horizontal: false, vertical: true)
        case .list(let items):
            ListBlock(items: items)
        case .quote(let text):
            HStack(alignment: .top, spacing: 10) {
                Capsule()
                    .fill(.tertiary)
                    .frame(width: 3)
                Text(RichText.inline(text))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .code(let language, let text):
            CodeBlock(language: language, code: text)
        case .table(let header, let rows, let alignments):
            TableBlock(header: header, rows: rows, alignments: alignments)
        case .rule:
            Divider()
                .padding(.vertical, 4)
        }
    }

    private func font(for level: Int) -> Font {
        switch level {
        case 1: return .title2.weight(.bold)
        case 2: return .title3.weight(.semibold)
        default: return .headline
        }
    }
}

/// Bullets, numbers or ticks, with each item's text hanging clear of its marker.
private struct ListBlock: View {
    let items: [MarkdownListItem]
    @ScaledMetric(relativeTo: .body) private var indent: CGFloat = 18
    @ScaledMetric(relativeTo: .body) private var markerWidth: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    marker(item)
                        .frame(minWidth: markerWidth, alignment: .trailing)
                    Text(RichText.inline(item.text))
                        .foregroundStyle(item.checked == true ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, CGFloat(item.depth) * indent)
            }
        }
    }

    @ViewBuilder
    private func marker(_ item: MarkdownListItem) -> some View {
        if let checked = item.checked {
            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(checked ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .accessibilityLabel(checked ? Text("Done") : Text("Not done"))
        } else if let number = item.number {
            Text("\(number).")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        } else {
            Text(item.depth == 0 ? "\u{2022}" : "\u{25E6}")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }
}

/// The one place Kip shows a fixed-width font: code the agent wrote, with a Copy button.
private struct CodeBlock: View {
    let language: String?
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                if let language {
                    Text(language)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Clipboard.copy(code)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.callout.monospaced())
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                    #if os(macOS)
                    .textSelection(.enabled)
                    #endif
            }
        }
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// A table as a grid that scrolls sideways when it's wider than the reply.
private struct TableBlock: View {
    let header: [String]
    let rows: [[String]]
    let alignments: [MarkdownAlignment]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    ForEach(header.indices, id: \.self) { column in
                        cell(header[column], column: column)
                            .font(.subheadline.weight(.semibold))
                    }
                }
                Divider()
                ForEach(rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(header.indices, id: \.self) { column in
                            cell(column < rows[row].count ? rows[row][column] : "", column: column)
                                .font(.subheadline)
                        }
                    }
                    if row < rows.count - 1 {
                        Divider().opacity(0.5)
                    }
                }
            }
            .padding(12)
        }
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func cell(_ text: String, column: Int) -> some View {
        let alignment: HorizontalAlignment
        switch column < alignments.count ? alignments[column] : .leading {
        case .leading: alignment = .leading
        case .center: alignment = .center
        case .trailing: alignment = .trailing
        }
        return Text(RichText.inline(text))
            .frame(maxWidth: 280, alignment: Alignment(horizontal: alignment, vertical: .center))
            .fixedSize(horizontal: false, vertical: true)
            .gridColumnAlignment(alignment)
    }
}

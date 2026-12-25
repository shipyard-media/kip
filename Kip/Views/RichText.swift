import KipKit
import SwiftUI

/// A reply from Kip laid out the way it was written: headings, lists, quotes, tables and code
/// blocks, with bold, italics, links and `code` inside them. Uses the system's own text styles,
/// so it reads like Notes rather than a terminal.
struct RichText: View {
    let blocks: [MarkdownBlock]
    /// Only as wide as its words, as in a bubble. Otherwise the whole width.
    var hugs = false
    /// Laid out to read at length: larger headings, and more room between the lines.
    var isDocument = false

    init(text: String, isDocument: Bool = false) {
        blocks = Markdown.blocks(text)
        self.isDocument = isDocument
    }

    init(blocks: [MarkdownBlock], hugs: Bool = false) {
        self.blocks = blocks
        self.hugs = hugs
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isDocument ? 14 : 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                BlockView(block: block, isFirst: index == 0, isDocument: isDocument)
            }
        }
        .lineSpacing(isDocument ? 4 : 0)
        .frame(maxWidth: hugs ? nil : .infinity, alignment: .leading)
    }

    /// Bold, italics, code and links; line breaks kept as written.
    static func inline(_ text: String) -> AttributedString { Markdown.inline(text) }
}

private struct BlockView: View {
    let block: MarkdownBlock
    let isFirst: Bool
    let isDocument: Bool
    @ScaledMetric(relativeTo: .title3) private var documentHeading: CGFloat = 20

    var body: some View {
        switch block {
        case .heading(let level, let text):
            Text(RichText.inline(text))
                .font(font(for: level))
                .padding(.top, isFirst ? 0 : isDocument ? 12 : 6)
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
            CodeCard(language: language, code: text)
        case .table(let header, let rows, let alignments):
            TableCard(header: header, rows: rows, alignments: alignments)
        case .rule:
            Divider()
                .padding(.vertical, 4)
        }
    }

    private func font(for level: Int) -> Font {
        if isDocument, level < 3 { return .system(size: documentHeading, weight: .semibold) }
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
struct CodeCard: View {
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
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.callout.monospaced())
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                    #if os(macOS)
                    .textSelection(.enabled)
                    #endif
            }
        }
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.separator, lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
    }
}

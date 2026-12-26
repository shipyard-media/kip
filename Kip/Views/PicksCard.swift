import KipKit
import SwiftUI

/// A few things to choose from, Kip's own pick first (kip#224): a row for each with its name,
/// who or what it's for, and its price. The words above say which one Kip would take.
struct PicksCard: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.openURL) private var openURL
    let list: PickList

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(list.groups.enumerated()), id: \.offset) { index, group in
                if index > 0 { Divider() }
                if let title = group.title {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Self.side)
                        .padding(.top, 10)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(Array(group.picks.enumerated()), id: \.offset) { index, pick in
                    if index > 0 {
                        Divider()
                            .padding(.leading, textSize.isAccessibilitySize ? Self.side : Self.side + Self.symbolWidth + Self.gap)
                    }
                    row(pick)
                }
            }
        }
        .background(.background.secondary)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6))
        }
        .frame(maxWidth: 560, alignment: .leading)
        .contextMenu {
            Button("Copy List", systemImage: "doc.on.doc") { Clipboard.copy(list.text) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("picksCard")
    }

    private static let side: CGFloat = 14
    private static let symbolWidth: CGFloat = 26
    private static let gap: CGFloat = 12

    #if os(iOS)
    private static let detailFont = Font.footnote
    /// A longer price or fact goes under the name, where it has room.
    private static let shortFact = 14
    #else
    private static let detailFont = Font.callout
    private static let shortFact = 24
    #endif

    /// Only a row that opens something is a button, with a chevron.
    @ViewBuilder
    private func row(_ pick: PickList.Pick) -> some View {
        if let url = pick.url {
            Button { openURL(url) } label: { content(pick) }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isLink)
                .help(url.host() ?? "")
        } else {
            content(pick)
        }
    }

    private func content(_ pick: PickList.Pick) -> some View {
        let fact = pick.fact.map(RichText.inline)
        let isBeside = !textSize.isAccessibilitySize && (fact?.characters.count ?? 0) <= Self.shortFact
        return HStack(alignment: .center, spacing: Self.gap) {
            // At the largest sizes the words need the room.
            if !textSize.isAccessibilitySize {
                Image(systemName: pick.symbol)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: Self.symbolWidth)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(pick.name)
                    .font(.body.weight(.semibold))
                if let fact, !isBeside {
                    Text(fact)
                        .font(.body)
                        .monospacedDigit()
                }
                if let detail = pick.detail {
                    Text(RichText.inline(detail))
                        .font(Self.detailFont)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let fact, isBeside {
                Text(fact)
                    .font(.body)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }
            if pick.url != nil {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(.primary)
        .multilineTextAlignment(.leading)
        .padding(.horizontal, Self.side)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

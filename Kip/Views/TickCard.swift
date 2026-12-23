import KipKit
import SwiftUI

/// A list to tick off, on every device (kip#161): its name, how far you are, and a row for each
/// thing. The whole row is the target.
struct TickCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let list: TickList
    /// What you changed since it was written.
    let ticks: [Int: Bool]
    /// nil while Kip is still writing, or from a Mac too old to keep ticks.
    var onTick: ((_ item: Int, _ done: Bool) -> Void)?

    @State private var showsAll = false
    @State private var taps = 0

    var body: some View {
        let done = list.done(with: ticks)
        let items = list.items
        // One more than fits is shown instead of a button for it.
        let folds = !showsAll && items.count > TickList.shown + 1
        VStack(alignment: .leading, spacing: 0) {
            header(done: done.count, of: items.count)
            ForEach(Array((folds ? list.first(TickList.shown) : list.groups).enumerated()), id: \.offset) { _, group in
                if let title = group.title {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                        .padding(.bottom, 2)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(group.items) { item in
                    row(item, done: done.contains(item.id))
                }
            }
            if folds {
                Button("Show All \(items.count)") {
                    withAnimation(reduceMotion ? nil : .snappy) { showsAll = true }
                }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
                .contentShape(Rectangle())
                .padding(.leading, 46)
            }
        }
        .padding(.bottom, 6)
        .background(.background.secondary)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6))
        }
        .frame(maxWidth: 560, alignment: .leading)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .contextMenu {
            Button("Copy List", systemImage: "doc.on.doc") {
                Clipboard.copy(list.text(with: ticks))
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func header(done: Int, of count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                if let name = list.name {
                    Text(name)
                        .font(.headline)
                } else {
                    Text("List")
                        .font(.headline)
                }
                Spacer(minLength: 8)
                Text(done == count ? "All done" : "\(done) of \(count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText())
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ProgressView(value: Double(done), total: Double(max(count, 1)))
                .progressViewStyle(.linear)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .animation(reduceMotion ? nil : .snappy, value: done)
    }

    #if os(iOS)
    private static let rowHeight: CGFloat = 44
    #else
    private static let rowHeight: CGFloat = 30
    #endif

    private func row(_ item: TickList.Item, done: Bool) -> some View {
        Button {
            taps += 1
            onTick?(item.id, !done)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(done ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .frame(width: 22)
                Text(RichText.inline(item.text))
                    .foregroundStyle(done ? .secondary : .primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.leading, 14 + CGFloat(min(item.depth, 3)) * 20)
            .padding(.trailing, 14)
            .padding(.vertical, 4)
            .frame(minHeight: Self.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: done)
        // Not `disabled`, which would gray out a list Kip is still writing.
        .allowsHitTesting(onTick != nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(RichText.inline(item.text)))
        .accessibilityValue(done ? Text("Ticked") : Text("Not ticked"))
        .accessibilityAddTraits(.isToggle)
        .accessibilityAction { onTick?(item.id, !done) }
    }
}

import KipKit
import SwiftUI

/// The picture on the New Message screen while conversations are busy (kip#165): a boat for each,
/// with its name. It sails while Kip works, raises a flag when it needs you, and ties up at the
/// pier once it's done. Tap one to go there.
struct HarborView: View {
    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let harbor: Harbor

    @ScaledMetric(relativeTo: .caption) private var nameHeight: CGFloat = 16

    var body: some View {
        let sails = harbor.boats.contains { $0.state == .working }
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(harbor.boats) { boat in
                    Button { navigator.show(.conversation(boat.id)) } label: { berth(boat) }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(spoken(boat)))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { navigator.show(.conversation(boat.id)) }
                        .transition(.opacity)
                }
                pier
            }
            .background(alignment: .bottom) {
                Sea(moves: sails && !reduceMotion)
                    .padding(.bottom, nameHeight + 6)
            }
            if harbor.more > 0 {
                Text("\(harbor.more) more")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: 440)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: harbor)
    }

    private func berth(_ boat: Harbor.Boat) -> some View {
        VStack(spacing: 6) {
            KipMark(size: 62, mood: boat.state == .working ? .working : .resting, showsTile: false)
                // The clip leaves clear space under the hull, so it sits a little low.
                .offset(y: 8)
                .overlay(alignment: .topTrailing) { mark(boat.state) }
            Text(boat.name)
                .font(.caption)
                .foregroundStyle(boat.state == .needsYou ? .primary : .secondary)
                .fontWeight(boat.state == .needsYou ? .semibold : .regular)
                .lineLimit(1)
                .frame(height: nameHeight)
        }
        .frame(minWidth: 44, maxWidth: .infinity)
        .contentShape(Rectangle())
        #if os(macOS)
        .help(spoken(boat))
        #endif
    }

    @ViewBuilder
    private func mark(_ state: Harbor.Boat.State) -> some View {
        switch state {
        case .needsYou:
            Image(systemName: "flag.fill")
                .foregroundStyle(Color("Sunset"))
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .working:
            EmptyView()
        }
    }

    /// Two posts and a deck, at the right where finished boats are.
    private var pier: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(.brown.opacity(0.7))
                .frame(width: 34, height: 5)
            HStack(spacing: 14) {
                ForEach(0..<2, id: \.self) { _ in
                    Rectangle().fill(.brown.opacity(0.5)).frame(width: 4, height: 14)
                }
            }
        }
        .padding(.bottom, nameHeight + 6)
        .accessibilityHidden(true)
    }

    private func spoken(_ boat: Harbor.Boat) -> String {
        switch boat.state {
        case .needsYou: return String(localized: "\(boat.name), needs you")
        case .working: return String(localized: "\(boat.name), working")
        case .done: return String(localized: "\(boat.name), done")
        }
    }
}

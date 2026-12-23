import KipKit
import SwiftUI

/// Kip's offer to change some of its settings, after you asked in the conversation: each
/// setting with what it is now and what it becomes. Nothing changes until you tap Change.
struct SettingsOfferCard: View {
    @Environment(ChatStore.self) private var store
    let offer: SettingsOffer

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: offer.state == .changed ? "checkmark.circle.fill" : "gearshape")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(offer.state == .changed ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))

            VStack(alignment: .leading, spacing: 8) {
                ForEach(offer.changes) { change in
                    SettingsChangeRow(change: change, changed: offer.state == .changed,
                                      landed: offer.landed.contains(change.setting))
                }
            }

            if case .failed(let why) = offer.state {
                Text(why)
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case .unavailable(let why) = offer.state {
                Text(why)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            buttons
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settingsOfferCard")
    }

    private var title: String {
        let one = offer.changes.count == 1
        if offer.state == .changed {
            return one ? String(localized: "Setting Changed") : String(localized: "Settings Changed")
        }
        return one ? String(localized: "Change a Setting") : String(localized: "Change Settings")
    }

    @ViewBuilder
    private var buttons: some View {
        if offer.isSettled {
            Button {
                Task { await store.dismiss(offer) }
            } label: {
                Text("Done").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        } else {
            HStack(spacing: 10) {
                Button {
                    Task { await store.dismiss(offer) }
                } label: {
                    Text("Not Now").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    Task { await store.accept(offer) }
                } label: {
                    if offer.state == .changing {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if offer.state == .waiting {
                        Text("Change").frame(maxWidth: .infinity)
                    } else {
                        Text("Try Again").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            .disabled(offer.state == .changing)
            .accessibilityIdentifier("settingsOfferButtons")
        }
    }
}

/// One setting on the card: its name, then "2M tokens → 3M tokens".
private struct SettingsChangeRow: View {
    let change: SettingsChange
    let changed: Bool
    /// Changed already, on a card that stopped part way.
    var landed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(change.label)
                    .font(.headline)
                if landed && !changed {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.subheadline)
                        .accessibilityLabel(Text("Changed"))
                }
            }
            if changed || landed {
                Text(change.to)
                    .font(.subheadline)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(change.from)
                        .foregroundStyle(.secondary)
                    Image(systemName: "arrow.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(change.to)
                }
                .font(.subheadline)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(changed || landed
            ? String(localized: "\(change.label): \(change.to)")
            : String(localized: "\(change.label), from \(change.from) to \(change.to)"))
    }
}

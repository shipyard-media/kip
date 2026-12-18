import KipKit
import SwiftUI

/// The model a conversation answers with, shown under its title. Tap it to pick another model
/// for this conversation, or Use Default to follow the one in Settings. The pick applies from
/// the next message.
struct ModelMenu: View {
    @Environment(ChatStore.self) private var store
    let conv: String?

    var body: some View {
        if let current = store.model(for: conv) {
            Menu {
                Picker("Model", selection: selection) {
                    if let fallback = store.defaultModel {
                        Text("Use Default (\(fallback.name))").tag(String?.none)
                    }
                    ForEach(choices) { model in
                        ModelRow(model: model).tag(Optional(model.alias))
                    }
                }
                .pickerStyle(.inline)
            } label: {
                label(current)
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Model")
            .accessibilityValue(current.name)
            .accessibilityHint("Picks the model for this conversation.")
            .help("The model for this conversation")
        }
    }

    @ViewBuilder
    private func label(_ model: AgentModel) -> some View {
        #if os(macOS)
        Label(model.name, systemImage: "cpu")
            .labelStyle(.titleAndIcon)
        #else
        HStack(spacing: 3) {
            Text(model.name)
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
                .imageScale(.small)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .contentShape(Rectangle())
        #endif
    }

    /// The models that can answer now, plus this conversation's own if it can't right now, so
    /// the check mark has somewhere to go.
    private var choices: [AgentModel] {
        let own = store.ownModel(of: conv)
        return store.modelList.models.filter { $0.available || $0.alias == own?.alias }
    }

    /// The conversation's own model; nil while it follows the default.
    private var selection: Binding<String?> {
        Binding {
            store.ownModel(of: conv)?.alias
        } set: { alias in
            Task { await store.setModel(alias, for: conv) }
        }
    }
}

/// A model's name, with who serves it under it the way menus show a subtitle.
private struct ModelRow: View {
    let model: AgentModel

    var body: some View {
        if let provider = model.provider, !provider.isEmpty {
            VStack(alignment: .leading) {
                Text(model.name)
                Text(provider)
            }
        } else {
            Text(model.name)
        }
    }
}

/// The conversation's title with its model under it, in the middle of the navigation bar on
/// iPhone and iPad.
/// The title is a menu with Rename and Delete, like the system title it stands in for.
struct ConversationTitle: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    let title: String
    let conv: String?

    /// A bar's middle item gets all the width it asks for, so it's held to the room between
    /// the back button and the buttons on the right, as the system's own title is.
    private var maxWidth: CGFloat {
        #if os(iOS)
        sizeClass == .compact ? 210 : 420
        #else
        420
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            if let conv {
                Menu {
                    Button("Rename…", systemImage: "pencil") {
                        navigator.rename(conv, in: store)
                    }
                    Divider()
                    Button("Delete Conversation…", systemImage: "trash", role: .destructive) {
                        navigator.delete(conv, in: store)
                    }
                } label: {
                    heading
                }
                .menuIndicator(.hidden)
                .accessibilityHint("Renames or deletes this conversation.")
            } else {
                heading
            }
            ModelMenu(conv: conv)
        }
        .frame(maxWidth: maxWidth)
    }

    private var heading: some View {
        HStack(spacing: 3) {
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
            if conv != nil {
                Image(systemName: "chevron.down.circle.fill")
                    .symbolRenderingMode(.hierarchical)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .font(.headline)
        .foregroundStyle(.primary)
        .frame(maxWidth: maxWidth)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The agent's offer to move this conversation to another model, after you asked for one.
/// Nothing changes until you tap Switch.
struct ModelOfferCard: View {
    @Environment(ChatStore.self) private var store
    let offer: ModelOffer

    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Switch models", systemImage: "cpu")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text("Use \(offer.name) for this conversation?")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            HStack(spacing: 10) {
                Button {
                    store.dismiss(offer)
                } label: {
                    Text("Not Now").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    working = true
                    Task {
                        await store.accept(offer)
                        working = false
                    }
                } label: {
                    Text("Switch").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            .disabled(working)
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6))
        }
    }

    private var subtitle: String {
        if let current = store.model(for: offer.conv), current.alias != offer.alias {
            return String(localized: "It answers from your next message. This conversation uses \(current.name) now.")
        }
        return String(localized: "It answers from your next message.")
    }
}

/// Settings › Model: the model new conversations start with, on every paired device.
struct DefaultModelSection: View {
    @Environment(ChatStore.self) private var store

    var body: some View {
        if store.canChooseModels {
            Section {
                Picker("Default Model", selection: selection) {
                    ForEach(store.modelList.models.filter { $0.available || $0.alias == store.defaultModel?.alias }) { model in
                        ModelRow(model: model).tag(Optional(model.alias))
                    }
                }
            } header: {
                Text("Model")
            } footer: {
                Text("New conversations start with this model. To use another model in one conversation, tap the model's name under its title.")
            }
        }
    }

    private var selection: Binding<String?> {
        Binding {
            store.defaultModel?.alias
        } set: { alias in
            guard let alias else { return }
            Task { await store.setDefaultModel(alias) }
        }
    }
}

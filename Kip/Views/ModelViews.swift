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
                if let fallback = store.defaultModel {
                    Button {
                        Task { await store.setModel(nil, for: conv) }
                    } label: {
                        ModelMenuItemLabel(
                            title: String(localized: "Use Default (\(fallback.name))"),
                            subtitle: nil,
                            selected: store.ownModel(of: conv) == nil
                        )
                    }
                }
                ForEach(store.modelList.groups) { group in
                    Section(group.title) {
                        ForEach(group.models) { model in
                            Button {
                                guard model.available else { return }
                                Task { await store.setModel(model.alias, for: conv) }
                            } label: {
                                ModelMenuItemLabel(
                                    title: model.name,
                                    subtitle: model.available ? model.provider : model.unavailableReason,
                                    selected: store.ownModel(of: conv)?.alias == model.alias
                                )
                            }
                            .disabled(!model.available)
                        }
                    }
                }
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
}

/// A menu item showing a model's name, subtitle (provider or unavailable reason), and checkmark
/// when selected.
private struct ModelMenuItemLabel: View {
    let title: String
    let subtitle: String?
    let selected: Bool

    var body: some View {
        if selected {
            Label {
                text
            } icon: {
                Image(systemName: "checkmark")
            }
        } else {
            text
        }
    }

    @ViewBuilder
    private var text: some View {
        if let subtitle, !subtitle.isEmpty {
            VStack(alignment: .leading) {
                Text(title)
                Text(subtitle)
            }
        } else {
            Text(title)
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
                #if os(macOS)
                LabeledContent("Default Model") {
                    Menu {
                        ForEach(store.modelList.groups) { group in
                            Section(group.title) {
                                ForEach(group.models) { model in
                                    Button {
                                        guard model.available else { return }
                                        Task { await store.setDefaultModel(model.alias) }
                                    } label: {
                                        ModelMenuItemLabel(
                                            title: model.name,
                                            subtitle: model.available ? model.provider : model.unavailableReason,
                                            selected: store.defaultModel?.alias == model.alias
                                        )
                                    }
                                    .disabled(!model.available)
                                }
                            }
                        }
                    } label: {
                        Text(store.defaultModel?.name ?? String(localized: "Choose a Model"))
                    }
                    .accessibilityLabel("Default Model")
                    .accessibilityValue(store.defaultModel?.name ?? "")
                }

                if let current = store.defaultModel, !current.available, let reason = current.unavailableReason {
                    Label(reason, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                let unavailable = store.modelList.models.filter { !$0.available }
                if !unavailable.isEmpty {
                    DisclosureGroup("Unavailable Models (\(unavailable.count))") {
                        ForEach(unavailable) { model in
                            UnavailableModelRow(model: model)
                        }
                    }
                }
                #else
                NavigationLink {
                    DefaultModelListView()
                } label: {
                    LabeledContent("Default Model") {
                        Text(store.defaultModel?.name ?? String(localized: "Choose"))
                            .foregroundStyle(.secondary)
                    }
                }
                #endif
            } header: {
                Text("Model")
            } footer: {
                Text("New conversations start with this model. To use another model in one conversation, tap the model's name under its title.")
            }
        }
    }
}

/// Full grouped picker shown from iOS Settings › General › Default Model.
private struct DefaultModelListView: View {
    @Environment(ChatStore.self) private var store

    var body: some View {
        Form {
            ForEach(store.modelList.groups) { group in
                Section(group.title) {
                    ForEach(group.models) { model in
                        if model.available {
                            Button {
                                Task { await store.setDefaultModel(model.alias) }
                            } label: {
                                HStack(alignment: .center, spacing: 12) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(model.name)
                                            .foregroundStyle(.primary)
                                        if let provider = model.provider, !provider.isEmpty {
                                            Text(provider)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if store.defaultModel?.alias == model.alias {
                                        Image(systemName: "checkmark")
                                            .fontWeight(.semibold)
                                            .foregroundStyle(.tint)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(store.defaultModel?.alias == model.alias ? .isSelected : [])
                        } else {
                            UnavailableModelRow(
                                model: model,
                                selected: store.defaultModel?.alias == model.alias
                            )
                        }
                    }
                }
            }
        }
        .navigationTitle("Default Model")
    }
}

/// A dimmed, non-selectable row explaining why a model isn't available right now.
private struct UnavailableModelRow: View {
    let model: AgentModel
    var selected: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(model.name)
                        .foregroundStyle(.secondary)
                    if let provider = model.provider, !provider.isEmpty {
                        Text(provider)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                if let reason = model.unavailableReason {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if selected {
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Unavailable")
    }
}

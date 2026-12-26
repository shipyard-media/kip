import KipKit
import SwiftUI

/// Opens the model picker for one conversation. The pick applies from the next message; Use
/// Default follows the one in Settings again.
private struct ConversationModelPicker: ViewModifier {
    @Environment(ChatStore.self) private var store
    let conv: String?
    @Binding var isPresented: Bool
    /// The demo opens one picker by itself, and only the conversation's own menu is it.
    var opensForDemo = true

    func body(content: Content) -> some View {
        content.modifier(ModelPickerPresenter(
            isPresented: $isPresented,
            models: store.modelList.models,
            selectedAlias: store.ownModel(of: conv)?.alias,
            fallback: store.defaultModel,
            demoScreen: opensForDemo && conv == "conv_demo_weather" ? DemoScreen(environment: ProcessInfo.processInfo.environment) : nil
        ) { alias in
            Task { await store.setModel(alias, for: conv) }
        })
    }
}

/// The conversation's model by name, only when it's worth saying: it isn't the default, or it
/// can't be reached. Tap it to pick another. Otherwise the picker is in the conversation's menu.
struct ModelBadge: View {
    @Environment(ChatStore.self) private var store
    let conv: String?
    let pick: () -> Void

    var body: some View {
        if store.canChooseModels, let current = store.modelWorthShowing(in: conv) {
            Button(action: pick) { label(current) }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityIdentifier("modelPickerButton")
                .accessibilityLabel("Model")
                .accessibilityValue(current.displayName)
                .accessibilityHint("Picks the model for this conversation.")
                .help(current.unavailableReason ?? String(localized: "The model for this conversation"))
        }
    }

    @ViewBuilder
    private func label(_ model: AgentModel) -> some View {
        #if os(macOS)
        // The button is plain, so the toolbar's capsule hugs the label; pad it so the chip and
        // the end of a long name like "Gemini Neon (Medium)" don't crowd the capsule's edges.
        Label(model.displayName, systemImage: model.effectiveAvailable ? "cpu" : "exclamationmark.triangle")
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        #else
        HStack(spacing: 3) {
            if !model.effectiveAvailable {
                Image(systemName: "exclamationmark.triangle").imageScale(.small)
            }
            Text(model.displayName)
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

/// The top of the inspector: the model this conversation uses, and whether that's the default.
/// Choosing the row opens the picker, where Use Default follows Settings again (kip#207).
///
/// The whole row is one button, and the picker hangs from it: on iPhone the inspector is a sheet
/// itself, and only something inside it can open another one over it.
struct ConversationModelRow: View {
    @Environment(ChatStore.self) private var store
    let conv: String

    @State private var pickingModel = false

    var body: some View {
        if store.canChooseModels {
            let own = store.ownModel(of: conv)
            let current = store.model(for: conv)
            let isDefault = own == nil || own?.alias == store.defaultModel?.alias
            Button { pickingModel = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: current?.effectiveAvailable == false ? "exclamationmark.triangle" : "cpu")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(current?.displayName ?? String(localized: "Choose a Model"))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(isDefault ? "Model, the default" : "Model, for this conversation")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("inspectorModelRow")
            .accessibilityLabel("Model")
            .accessibilityValue(current?.displayName ?? "")
            .accessibilityHint("Picks the model for this conversation.")
            .help(current?.unavailableReason ?? String(localized: "The model for this conversation"))
            .modifier(ConversationModelPicker(conv: conv, isPresented: $pickingModel, opensForDemo: false))
        }
    }
}

#if os(macOS)
/// The conversation's menu in the toolbar on the Mac: its model, Rename and Delete.
struct ConversationMenu: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    let conv: String?

    @State private var pickingModel = false

    var body: some View {
        HStack(spacing: 4) {
            ModelBadge(conv: conv) { pickingModel = true }
            Menu {
                if store.canChooseModels {
                    Button("Model…", systemImage: "cpu") { open() }
                }
                if let conv {
                    Divider()
                    if store.commandsAllowed.contains(conv) {
                        Button("Ask About Commands Again", systemImage: "hand.raised") {
                            Task { await store.askAboutCommands(in: conv) }
                        }
                    }
                    Button("Rename…", systemImage: "pencil") {
                        navigator.rename(conv, in: store)
                    }
                    Button("Delete Conversation…", systemImage: "trash", role: .destructive) {
                        navigator.delete(conv, in: store)
                    }
                }
            } label: {
                Label("Conversation Options", systemImage: "ellipsis")
            }
            .menuIndicator(.hidden)
            .accessibilityIdentifier("conversationMenu")
            .help("This conversation\u{2019}s model, name and more")
        }
        .modifier(ConversationModelPicker(conv: conv, isPresented: $pickingModel))
    }

    /// Once the menu has closed: a popover opened while it closes is dismissed with it.
    private func open() {
        DispatchQueue.main.async { pickingModel = true }
    }
}
#endif

/// The conversation's title in the middle of the navigation bar on iPhone and iPad, with its
/// model under it only when that's worth saying.
/// The title is a menu with Model, Rename and Delete, like the system title it stands in for.
struct ConversationTitle: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    let title: String
    let conv: String?

    @State private var pickingModel = false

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
            if hasMenu {
                Menu {
                    if store.canChooseModels {
                        Button("Model…", systemImage: "cpu") { pickingModel = true }
                    }
                    if let conv {
                        if store.commandsAllowed.contains(conv) {
                            Button("Ask About Commands Again", systemImage: "hand.raised") {
                                Task { await store.askAboutCommands(in: conv) }
                            }
                        }
                        Button("Rename…", systemImage: "pencil") {
                            navigator.rename(conv, in: store)
                        }
                        Divider()
                        Button("Delete Conversation…", systemImage: "trash", role: .destructive) {
                            navigator.delete(conv, in: store)
                        }
                    }
                } label: {
                    heading
                }
                .menuIndicator(.hidden)
                .accessibilityIdentifier("conversationMenu")
                .accessibilityHint(conv == nil ? "Picks the model for this conversation." : "Changes this conversation\u{2019}s model or name, or deletes it.")
            } else {
                heading
            }
            ModelBadge(conv: conv) { pickingModel = true }
        }
        .frame(maxWidth: maxWidth)
        .modifier(ConversationModelPicker(conv: conv, isPresented: $pickingModel))
    }

    /// A new message has nothing to rename or delete yet, only a model to pick.
    private var hasMenu: Bool { conv != nil || store.canChooseModels }

    private var heading: some View {
        HStack(spacing: 3) {
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
            if hasMenu {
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

/// The agent's offer to move this conversation to another model, after you asked for one or
/// when one you have suits it better.
/// Nothing changes until you tap Switch.
struct ModelOfferCard: View {
    @Environment(ChatStore.self) private var store
    let offer: ModelOffer

    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(offer.suggestion == nil ? LocalizedStringKey("Switch models") : LocalizedStringKey("A better fit"), systemImage: "cpu")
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
        if let suggestion = offer.suggestion { return suggestion.words }
        if let current = store.model(for: offer.conv), current.alias != offer.alias {
            return String(localized: "It answers from your next message. This conversation uses \(current.displayName) now.")
        }
        return String(localized: "It answers from your next message.")
    }
}

/// Settings › Models: the model new conversations start with, on every paired device.
struct DefaultModelSection: View {
    @Environment(ChatStore.self) private var store
    #if os(macOS)
    private struct SignInTarget: Identifiable {
        let agent: String
        var id: String { agent }
    }

    @State private var signingIn: SignInTarget?
    #endif

    private var defaultModelButton: some View {
        ModelPickerButton(models: store.modelList.models, selectedAlias: store.defaultModel?.alias) { alias in
            if let alias { Task { await store.setDefaultModel(alias) } }
        } label: {
            HStack(spacing: 4) {
                Text(store.defaultModel?.displayName ?? String(localized: "Choose a Model"))
                Image(systemName: "chevron.down").font(.caption2)
            }
        }
        .accessibilityLabel("Default Model")
        .accessibilityValue(store.defaultModel?.displayName ?? "")
    }

    var body: some View {
        if store.canChooseModels {
            Section {
                #if os(macOS)
                LabeledContent("Default Model") { defaultModelButton }
                // Here, not on the warning: the warning goes away once the sign-in is done.
                .sheet(item: $signingIn) { target in
                    SignInSheet(
                        agentID: target.agent,
                        preferredMethod: SubscriptionSignInRequirement.preferredMethodID(for: target.agent),
                        onSignedIn: { Task { await store.refreshModels() } }
                    )
                    .environment(store)
                }
                #else
                // Not LabeledContent: on iPhone and iPad a picker opened from inside it never shows.
                HStack {
                    Text("Default Model")
                    Spacer()
                    defaultModelButton.foregroundStyle(.secondary)
                }
                #endif
                if let reason = store.defaultModel?.unavailableReason {
                    HStack {
                        Label(reason, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        #if os(macOS)
                        if let agent = store.defaultModel?.signInAgentID {
                            Spacer()
                            Button("Sign In…") { signingIn = SignInTarget(agent: agent) }
                                .accessibilityIdentifier("defaultModelSignInButton")
                        }
                        #endif
                    }
                }
            } header: {
                Text("Model")
            } footer: {
                #if os(macOS)
                Text("New conversations start with this model. To use another model in one conversation, choose Model in its ••• menu.")
                #else
                Text("New conversations start with this model. To use another model in one conversation, tap its title and choose Model.")
                #endif
            }
        }
    }
}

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
            ModelPickerButton(models: store.modelList.models, selectedAlias: store.ownModel(of: conv)?.alias,
                              fallback: store.defaultModel, conversation: true,
                              demoScreen: conv == "conv_demo_weather" ? DemoScreen(environment: ProcessInfo.processInfo.environment) : nil) { alias in
                Task { await store.setModel(alias, for: conv) }
            } label: {
                label(current)
            }
            .fixedSize()
            .accessibilityLabel("Model")
            .accessibilityValue(current.displayName)
            .accessibilityHint("Picks the model for this conversation.")
            .help("The model for this conversation")
        }
    }

    @ViewBuilder
    private func label(_ model: AgentModel) -> some View {
        #if os(macOS)
        // The button is plain, so the toolbar's capsule hugs the label; pad it so the chip and
        // the end of a long name like "Gemini Neon (Medium)" don't crowd the capsule's edges.
        Label(model.displayName, systemImage: "cpu")
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        #else
        HStack(spacing: 3) {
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

/// Settings › Model: the model new conversations start with, on every paired device.
struct DefaultModelSection: View {
    @Environment(ChatStore.self) private var store
    #if os(macOS)
    private struct SignInTarget: Identifiable {
        let agent: String
        var id: String { agent }
    }

    @State private var signingIn: SignInTarget?
    #endif

    var body: some View {
        if store.canChooseModels {
            Section {
                LabeledContent("Default Model") {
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
                #if os(macOS)
                // Here, not on the warning: the warning goes away once the sign-in is done.
                .sheet(item: $signingIn) { target in
                    SignInSheet(
                        agentID: target.agent,
                        preferredMethod: SubscriptionSignInRequirement.preferredMethodID(for: target.agent),
                        onSignedIn: { Task { await store.refreshModels() } }
                    )
                    .environment(store)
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
                Text("New conversations start with this model. To use another model in one conversation, click the model's name in the toolbar.")
                #else
                Text("New conversations start with this model. To use another model in one conversation, tap the model's name under its title.")
                #endif
            }
        }
    }
}

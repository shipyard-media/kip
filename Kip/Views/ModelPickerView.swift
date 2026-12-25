import KipKit
import SwiftUI

/// Shows the model picker over a view: a popover on the Mac, a sheet on iPhone and iPad. A
/// button and a menu item both open it this way.
struct ModelPickerPresenter: ViewModifier {
    @Environment(ChatStore.self) private var store
    #if os(macOS)
    private struct SignInTarget: Identifiable {
        let agent: String
        var id: String { agent }
    }

    @State private var signingInTarget: SignInTarget?
    #endif
    @Environment(ChatStore.self) private var store

    @Binding var isPresented: Bool
    let models: [AgentModel]
    let selectedAlias: String?
    var fallback: AgentModel?
    var demoScreen: DemoScreen?
    let select: (String?) -> Void

    @State private var searchText = ""
    @State private var openedDemo = false

    func body(content: Content) -> some View {
        content
        .onChange(of: isPresented) { _, shown in
            // Each time it opens, it starts with every model again.
            if !shown { searchText = "" }
            // And with what your Mac's services offer today, which may be more than when Kip
            // connected.
            if shown { Task { await store.refreshModels() } }
        }
        #if os(macOS)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            picker.frame(width: 340, height: 440)
        }
        .sheet(item: $signingInTarget) { target in
            SignInSheet(
                agentID: target.agent,
                preferredMethod: SubscriptionSignInRequirement.preferredMethodID(for: target.agent),
                onSignedIn: {
                    Task { await store.refreshModels() }
                }
            )
            .environment(store)
        }
        #else
        .sheet(isPresented: $isPresented) {
            picker.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
        #endif
        .task {
            guard !openedDemo, demoScreen == .modelPicker || demoScreen == .modelPickerSearch else { return }
            // Wait until the conversation toolbar is attached to its presentation window.
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            openedDemo = true
            searchText = demoScreen == .modelPickerSearch ? "opus" : ""
            isPresented = true
        }
    }

    private var picker: some View {
        ModelPickerView(
            catalog: ModelPickerCatalog(models: models, selectedAlias: selectedAlias),
            selectedAlias: selectedAlias,
            fallback: fallback,
            select: select,
            onSignInSubscription: { agent in
                #if os(macOS)
                isPresented = false
                DispatchQueue.main.async {
                    signingInTarget = SignInTarget(agent: agent)
                }
                #endif
            },
            searchText: $searchText
        )
    }
}

struct ModelPickerButton<Label: View>: View {
    let models: [AgentModel]
    let selectedAlias: String?
    var fallback: AgentModel?
    var id = "defaultModelPickerButton"
    let select: (String?) -> Void
    @ViewBuilder let label: () -> Label

    @State private var isPresented = false

    var body: some View {
        Button { isPresented = true } label: { label() }
            .buttonStyle(.plain)
            .accessibilityIdentifier(id)
            .modifier(ModelPickerPresenter(isPresented: $isPresented, models: models, selectedAlias: selectedAlias,
                                           fallback: fallback, select: select))
    }
}

private struct ModelPickerView: View {
    enum Choice: Hashable {
        case useDefault
        case model(String)

        var alias: String? {
            if case .model(let alias) = self { return alias }
            return nil
        }
    }

    let catalog: ModelPickerCatalog
    let selectedAlias: String?
    let fallback: AgentModel?
    let select: (String?) -> Void
    var onSignInSubscription: (String) -> Void = { _ in }

    @Binding var searchText: String
    @State private var expanded = false
    @State private var highlighted: Choice?
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searchFocused: Bool

    private var browsing: Bool { searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var sections: [ModelPickerSection] { catalog.matching(searchText) }
    private var olderCount: Int { catalog.olderSections.reduce(0) { $0 + $1.models.count } }

    private var defaultTitle: String? {
        guard let fallback else { return nil }
        let title = String(localized: "Use Default (\(fallback.displayName))")
        return searchText.split(whereSeparator: \.isWhitespace).allSatisfy { title.localizedCaseInsensitiveContains($0) } ? title : nil
    }

    var body: some View {
        #if os(macOS)
        VStack(spacing: 6) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search models…", text: $searchText)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit { confirm() }
                    // Handle arrows, Return and Escape here too: while the field has focus its
                    // field editor can swallow key presses before the popover's own handlers see them.
                    .onKeyPress(.downArrow) { move(1); return .handled }
                    .onKeyPress(.upArrow) { move(-1); return .handled }
                    .onKeyPress(.return) { confirm(); return .handled }
                    .onKeyPress(.escape) { dismiss(); return .handled }
                if !searchText.isEmpty {
                    Button("Clear search", systemImage: "xmark.circle.fill") {
                        searchText = ""
                        searchFocused = true
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) { contents }
                }
                .onChange(of: highlighted) { _, choice in
                    if let choice { proxy.scrollTo(choice) }
                }
            }
        }
        .padding(10)
        .onAppear { searchFocused = true }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.return) { confirm(); return .handled }
        .onExitCommand { dismiss() }
        .onChange(of: searchText) { highlighted = nil }
        #else
        NavigationStack {
            List { contents }
                .listStyle(.insetGrouped)
                .navigationTitle("Choose a Model")
                .navigationBarTitleDisplayMode(.inline)
                .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search models")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #endif
    }

    @ViewBuilder private var contents: some View {
        if let defaultTitle { row(.useDefault, title: defaultTitle) }
        groups(sections)
        if browsing && olderCount > 0 {
            DisclosureGroup("Older models (\(olderCount))", isExpanded: $expanded) {
                groups(catalog.olderSections)
            }
            .accessibilityIdentifier("olderModelsDisclosure")
            #if os(macOS)
            .padding(.horizontal, 6)
            #endif
        }
        if sections.isEmpty && defaultTitle == nil {
            ContentUnavailableView("No matching models", systemImage: "magnifyingglass")
        }
    }

    private func groups(_ sections: [ModelPickerSection]) -> some View {
        ForEach(sections) { section in
            Section {
                ForEach(section.models) { model in
                    row(.model(model.alias), title: model.displayName, model: model)
                }
            } header: {
                HStack(spacing: 6) {
                    Text(section.title)
                    Spacer()
                    Text(section.kind.badgeTitle)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.tertiary)
                }
                .textCase(nil)
                #if os(macOS)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.top, 8)
                #endif
            }
        }
    }

    private func row(_ choice: Choice, title: String, model: AgentModel? = nil) -> some View {
        let available = model?.effectiveAvailable ?? true
        return HStack(spacing: 8) {
            Button {
                choose(choice)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(title)
                            // Only the model new conversations start with is called Default; a
                            // subscription's own default isn't tagged, or several rows would say it (#143).
                            if let model, let fallback, model.alias == fallback.alias {
                                Text("Default").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if let reason = model?.unavailableReason {
                            Text(reason).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if choice.alias == selectedAlias {
                        Image(systemName: "checkmark").foregroundStyle(.tint)
                    }
                }
                #if os(macOS)
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(highlighted == choice ? Color.accentColor.opacity(0.16) : .clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                #endif
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!available)
            .accessibilityAddTraits(choice.alias == selectedAlias ? .isSelected : [])
            #if os(macOS)
            if let agent = model?.signInAgentID {
                Button("Sign In…") {
                    dismiss()
                    onSignInSubscription(agent)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            #endif
        }
        .id(choice)
        #if os(macOS)
        .onHover { inside in
            if inside && available { highlighted = choice }
        }
        #endif
    }

    private func choose(_ choice: Choice) {
        select(choice.alias)
        dismiss()
    }

    #if os(macOS)
    private var choices: [Choice] {
        let visible = sections + (expanded && browsing ? catalog.olderSections : [])
        return (defaultTitle == nil ? [] : [.useDefault]) +
            visible.flatMap(\.models).filter(\.effectiveAvailable).map { .model($0.alias) }
    }

    private func move(_ offset: Int) {
        let choices = choices
        guard !choices.isEmpty else { return }
        let index = highlighted.flatMap { choices.firstIndex(of: $0) } ?? (offset > 0 ? -1 : choices.count)
        highlighted = choices[min(max(index + offset, 0), choices.count - 1)]
    }

    private func confirm() {
        let choices = choices
        if let highlighted, choices.contains(highlighted) { choose(highlighted) }
        else if let first = choices.first { choose(first) }
    }
    #endif
}

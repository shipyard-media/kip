import KipKit
import SwiftUI

/// Settings › Models › Your Plans on an iPhone or iPad, and in the Kip of someone in the family:
/// their own plans, signed in to and out of right here (kip#137).
struct OwnPlansSection: View {
    @Environment(ChatStore.self) private var store
    var agents: CodingAgentList?
    @State private var signingIn: ModelPlan?
    @State private var problem: String?

    var body: some View {
        Section {
            ForEach(OwnPlan.listed(store.ownPlans ?? [])) { plan in
                row(plan)
            }
        } header: {
            Text("Your Plans")
        } footer: {
            if let problem {
                Text(problem).foregroundStyle(.red)
            } else {
                Text(note)
            }
        }
        .planSignIn($signingIn)
        .task(id: store.isConnected) {
            guard store.isConnected else { return }
            await store.loadOwnPlans()
            // Something is downloading: look again every few seconds.
            while !Task.isCancelled, store.ownPlans?.contains(where: { $0.state == .adding }) == true {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                await store.loadOwnPlans()
            }
        }
    }

    private var note: String {
        if store.isMacOwner { return store.plansAndKeys(agents: agents).plansNote }
        return OwnPlan.note(store.ownPlans ?? []) ?? String(localized: "Kip can use a plan you already pay for, up to the plan\u{2019}s own limits.")
    }

    @ViewBuilder
    private func row(_ plan: OwnPlan) -> some View {
        switch plan.state {
        case .ready:
            #if os(iOS)
            NavigationLink {
                SignedInPlanPage(plan: plan)
            } label: {
                HStack {
                    name(plan)
                    Spacer()
                    Text("Signed In").foregroundStyle(.green)
                }
            }
            #else
            HStack {
                name(plan)
                Spacer()
                Menu("Signed In") {
                    Button("Sign Out", role: .destructive) { signOut(plan) }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("\(plan.name) options")
            }
            #endif
        case .adding:
            HStack {
                name(plan)
                Spacer()
                ProgressView().controlSize(.small)
                Text("Getting ready…").foregroundStyle(.secondary)
            }
        case .signIn, .signInAgain, .notAdded, .unavailable:
            Button {
                signingIn = ModelPlan.plan(plan.id)
            } label: {
                HStack {
                    name(plan).foregroundStyle(Color.primary)
                    Spacer()
                    Text(plan.state == .signInAgain ? "Sign In Again…" : "Sign In…")
                        .foregroundStyle(.tint)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("plan-\(plan.id)")
        }
    }

    #if os(macOS)
    private func signOut(_ plan: OwnPlan) {
        problem = nil
        Task {
            do {
                try await store.signOutOfPlan(plan.id)
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
    #endif

    private func name(_ plan: OwnPlan) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(plan.name)
            Text(plan.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

#if os(iOS)
/// A plan you're signed in to: one button.
private struct SignedInPlanPage: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let plan: OwnPlan
    @State private var asking = false
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                Button("Sign Out", role: .destructive) { asking = true }
                    .disabled(working)
            } footer: {
                if let problem { Text(problem).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(plan.name)
        .confirmationDialog("Sign out of \(plan.name)?", isPresented: $asking, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive, action: signOut)
            Button("Cancel", role: .cancel) {}
        }
    }

    private func signOut() {
        working = true
        problem = nil
        Task {
            do {
                try await store.signOutOfPlan(plan.id)
                dismiss()
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }
}

#endif

/// The plans to choose from, as rows that open a sign-in.
struct PlanChoices: View {
    @Environment(ChatStore.self) private var store
    var choose: (ModelPlan) -> Void

    var body: some View {
        VStack(spacing: 0) {
            let plans = OwnPlan.listed(store.ownPlans ?? []).compactMap { ModelPlan.plan($0.id) }
            ForEach(plans) { plan in
                Button { choose(plan) } label: {
                    HStack {
                        Text(plan.name)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("choosePlan-\(plan.id)")
                if plan.id != plans.last?.id { Divider().padding(.leading, 14) }
            }
        }
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// "Choose a Plan…" on the offer: the plans, then the sign-in.
struct ChoosePlanSheet: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var signingIn: ModelPlan?
    @State private var signedIn = false

    var body: some View {
        NavigationStack {
            ScrollView {
                PlanChoices { signingIn = $0 }
                    .padding(20)
            }
            .navigationTitle("Choose a Plan")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(width: 400, height: 320)
        #endif
        .planSignIn($signingIn, signedIn: { signedIn = true }, chooseAnother: {})
        .onChange(of: signingIn) { _, now in
            if now == nil, signedIn { dismiss() }
        }
        .task { await store.loadOwnPlans() }
    }
}

/// The first time in for someone in the family, when nothing on the Mac can answer them yet: a
/// plan of their own is enough (kip#137). Goes away by itself once something can answer.
struct HowShouldKipAnswerView: View {
    @Environment(ChatStore.self) private var store
    @State private var signingIn: ModelPlan?
    @State private var hasNoPlan = false
    @ScaledMetric(relativeTo: .largeTitle) private var markSize: CGFloat = 76

    var body: some View {
        Group {
            if hasNoPlan || (store.ownPlans?.isEmpty ?? true) {
                VStack(spacing: 4) {
                    KipAlmostReadyView()
                    if hasNoPlan, store.ownPlans != nil {
                        Button("Choose a Plan…") { hasNoPlan = false }
                            .buttonStyle(.borderless)
                    }
                }
            } else {
                ScrollView {
                    VStack(spacing: 18) {
                        KipMark(size: markSize)
                        VStack(spacing: 6) {
                            Text("How Should Kip Answer?")
                                .font(.title2.weight(.bold))
                            Text("If you have one of these plans, sign in and you\u{2019}re ready.")
                                .foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        PlanChoices { signingIn = $0 }
                        Button("I Don\u{2019}t Have a Plan") { hasNoPlan = true }
                            .buttonStyle(.borderless)
                    }
                    .padding(24)
                    .frame(maxWidth: 420)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(.center)
                .task(id: store.isConnected) { await store.waitUntilSomethingCanAnswer() }
            }
        }
        .planSignIn($signingIn, chooseAnother: {})
        .task(id: store.isConnected) { await store.loadOwnPlans() }
        .accessibilityIdentifier("howShouldKipAnswer")
    }
}

extension ChatStore {
    /// Looks every ten seconds whether the Mac has something to answer with, until it does.
    func waitUntilSomethingCanAnswer() async {
        while !Task.isCancelled, isConnected, waitsForTheMacsOwner {
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled else { return }
            await refreshMe()
            if !waitsForTheMacsOwner { await refreshModels() }
        }
    }
}

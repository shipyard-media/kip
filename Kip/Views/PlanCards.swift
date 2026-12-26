import KipKit
import SwiftUI

/// A card in a conversation about someone's plan: what happened, and two buttons.
private struct PlanCard<Buttons: View>: View {
    let title: LocalizedStringKey
    let detail: String
    var problem: String?
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.semibold)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            if let problem {
                Text(problem).font(.footnote).foregroundStyle(.red)
            }
            // One above the other when large text leaves no room.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons() }
                VStack(spacing: 8) { buttons() }
            }
            .controlSize(.large)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

private struct PlanCardButton: View {
    let title: LocalizedStringKey
    var isMain = false
    var working = false
    let action: () -> Void

    var body: some View {
        if isMain {
            Button(action: action) { label }
                .buttonStyle(.borderedProminent)
                .disabled(working)
        } else {
            Button(action: action) { label }
                .buttonStyle(.bordered)
                .disabled(working)
        }
    }

    private var label: some View {
        HStack(spacing: 6) {
            Text(title).lineLimit(1)
            if working { ProgressView().controlSize(.mini) }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Once, under the answer to a job a plan would suit: the offer to sign in to one. Only for
/// someone in the family; the Mac's owner was asked the first time Kip opened (kip#137).
struct PlanOfferCard: View {
    @Environment(ChatStore.self) private var store
    @State private var choosing = false

    var body: some View {
        PlanCard(title: "Have a Plan of Your Own?", detail: detail) {
            PlanCardButton(title: "Not Now") { store.answerPlanOffer() }
            PlanCardButton(title: "Choose a Plan…", isMain: true) { choosing = true }
        }
        .accessibilityIdentifier("planOfferCard")
        .sheet(isPresented: $choosing) {
            ChoosePlanSheet().environment(store)
        }
    }

    /// Only the plans whose sign-in works.
    private var detail: String {
        let names = ModelPlan.all.filter(\.canBeOffered).map(\.name).formatted(.list(type: .or))
        return String(localized: "Kip can use your \(names) plan for jobs like this one.")
    }
}

/// A plan's sign-in ended, and Kip answered this one without the plan. Said once: after Not Now,
/// only the row in Settings says it.
struct PlanSignInEndedCard: View {
    @Environment(ChatStore.self) private var store
    let plan: ModelPlan
    let conv: String
    @State private var signingIn: ModelPlan?

    var body: some View {
        PlanCard(title: "Sign In to \(plan.name) Again",
                 detail: String(localized: "Your sign-in ended, so Kip answered this one without your plan.")) {
            PlanCardButton(title: "Not Now") { store.dismissEndedSignIn(in: conv) }
            PlanCardButton(title: "Sign In…", isMain: true) { signingIn = plan }
        }
        .accessibilityIdentifier("planSignInEndedCard")
        .planSignIn($signingIn, signedIn: { store.dismissEndedSignIn(in: conv) })
    }
}

/// A sign-in ended and nothing else can answer: the request waits, and goes out again by itself
/// once you're signed in.
struct PlanSignInNeededCard: View {
    @Environment(ChatStore.self) private var store
    let plan: ModelPlan
    let conv: String
    @State private var signingIn: ModelPlan?
    @State private var retrying = false

    var body: some View {
        PlanCard(title: "Sign In to \(plan.name) Again",
                 detail: String(localized: "Your sign-in ended. Sign in and Kip picks up where it stopped.")) {
            PlanCardButton(title: "Not Now") { store.dismissReauth(in: conv) }
            PlanCardButton(title: "Sign In…", isMain: true, working: retrying) { signingIn = plan }
        }
        .accessibilityIdentifier("subscriptionReauthCard")
        .planSignIn($signingIn, signedIn: {
            retrying = true
            Task {
                await store.retryAfterReauth(in: conv)
                retrying = false
            }
        })
    }
}

/// A plan reached its limit and nothing else can answer: Kip can do it when the plan is ready.
struct PlanAtItsLimitCard: View {
    @Environment(ChatStore.self) private var store
    let limit: PlanLimit
    let conv: String
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        PlanCard(title: "Your \(limit.planName) Plan Is at Its Limit", detail: detail, problem: problem) {
            PlanCardButton(title: "Not Now") { store.dismissLimit(limit) }
            if let when, limit.answersWith == nil {
                PlanCardButton(title: "Do It at \(when)", isMain: true, working: working, action: later)
            } else {
                PlanCardButton(title: "Try Again", isMain: true, working: working, action: again)
            }
        }
        .accessibilityIdentifier("planAtItsLimitCard")
    }

    /// nil when the service gave no time, or it has passed.
    private var when: String? {
        guard let until = limit.until, until > Date() else { return nil }
        return PlanLimit.when(until)
    }

    private var detail: String {
        // Something else can answer from the next message on; this one was already under way.
        if let note = limit.note(isOwner: store.isMacOwner) { return note }
        if let when { return String(localized: "It\u{2019}s ready again at \(when). Kip can do this then.") }
        return limit.until == nil
            ? String(localized: "Your \(limit.planName) plan is at its limit for now.")
            : String(localized: "It\u{2019}s ready again now.")
    }

    private func later() {
        working = true
        problem = nil
        Task {
            do {
                try await store.doItLater(limit, in: conv)
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }

    private func again() {
        working = true
        Task {
            store.dismissLimit(limit)
            await store.tryAgain(run: limit.run, in: conv)
            working = false
        }
    }
}

import KipKit
import SwiftUI

/// Inline card shown under a conversation when a turn stops because a coding agent
/// subscription needs to be signed in again.
struct SubscriptionReauthCard: View {
    @Environment(ChatStore.self) private var store
    let requirement: SubscriptionSignInRequirement
    let conv: String

    #if os(macOS)
    @State private var showingSignIn = false
    #endif
    @State private var retrying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "person.badge.key.fill")
                    .foregroundStyle(Color("Sunset"))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sign in to \(requirement.agentDisplayName) to continue")
                        .font(.subheadline.weight(.semibold))
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                #if os(macOS)
                Button {
                    showingSignIn = true
                } label: {
                    HStack(spacing: 6) {
                        Text("Sign in again")
                        if retrying { ProgressView().controlSize(.mini) }
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(retrying)
                .accessibilityIdentifier("reauthSignInButton")
                #else
                Button {
                    retry()
                } label: {
                    HStack(spacing: 6) {
                        Text("Try Again")
                        if retrying { ProgressView().controlSize(.mini) }
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(retrying)
                .accessibilityIdentifier("reauthTryAgainButton")
                #endif
            }
            .padding(.leading, 28)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("subscriptionReauthCard")
        #if os(macOS)
        .sheet(isPresented: $showingSignIn) {
            SignInSheet(
                agentID: requirement.agent,
                agentName: requirement.agentDisplayName,
                preferredMethod: requirement.preferredMethodID,
                refused: true,
                onSignedIn: { retry() }
            )
            .environment(store)
        }
        #endif
    }

    private var subtitle: String {
        #if os(macOS)
        String(localized: "Your \(requirement.agentDisplayName) subscription session expired or isn’t signed in. Sign in to retry automatically.")
        #else
        String(localized: "Sign in to \(requirement.agentDisplayName) in Kip on your Mac, then tap Try Again.")
        #endif
    }

    private func retry() {
        guard !retrying else { return }
        retrying = true
        Task {
            await store.retryAfterReauth(in: conv)
            retrying = false
        }
    }
}

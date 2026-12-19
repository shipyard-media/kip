import KipKit
import SwiftUI

/// What the agent would open on GitHub, on its approval card: the title, the two branches and
/// the start of the description.
struct PullRequestPreview: View {
    let proposal: PullRequestProposal

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: proposal.title.isEmpty ? String(localized: "Untitled") : proposal.title)
                    .font(.callout.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if proposal.draft {
                    Spacer(minLength: 4)
                    Text("Draft")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            if !proposal.head.isEmpty {
                BranchLine(head: proposal.head, base: proposal.base)
            }
            if !proposal.body.isEmpty {
                Text(verbatim: proposal.body)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(6)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// `feature → main`, the way GitHub reads it.
private struct BranchLine: View {
    let head: String
    let base: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.triangle.branch")
            Text(verbatim: head)
                .lineLimit(1)
                .truncationMode(.middle)
            if !base.isEmpty {
                Image(systemName: "arrow.right")
                Text(verbatim: base)
                    .lineLimit(1)
            }
        }
        .font(.caption.monospaced())
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(base.isEmpty ? Text(verbatim: head) : Text("\(head) into \(base)"))
    }
}

/// A pull request the agent linked to: where it stands, its checks, and Merge when it's ready.
/// Nothing merges until you tap Merge and confirm.
struct PullRequestCard: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.openURL) private var openURL
    let ref: PullRequestRef

    @State private var status: PullRequestStatus?
    /// Your Mac can't show it (no GitHub connection, or a Mac from before connections).
    @State private var unavailable = false
    @State private var reviewed: PullRequestStatus?
    @State private var confirming = false
    @State private var merging = false
    @State private var problem: String?

    var body: some View {
        if unavailable {
            EmptyView()
        } else {
            card
                .task(id: ref) { await load() }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label("Pull Request", systemImage: "arrow.triangle.pull")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(verbatim: "\(ref.fullName) #\(ref.number)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            if let status {
                Text(verbatim: status.title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                if !status.head.isEmpty {
                    BranchLine(head: status.head, base: status.base)
                }
                StateLine(status: status)
            } else {
                ProgressView().controlSize(.small)
            }

            if let problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            HStack(spacing: 10) {
                Button {
                    openURL(ref.url)
                } label: {
                    Text("Open on GitHub").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                if let status, status.isOpen {
                    Button {
                        reviewed = status
                        confirming = true
                    } label: {
                        HStack {
                            Text("Merge")
                            if merging { ProgressView().controlSize(.small) }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!status.canMerge || merging)
                }
            }
            .controlSize(.large)
        }
        .padding(14)
        .frame(maxWidth: 560, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .confirmationDialog("Merge this pull request?", isPresented: $confirming, titleVisibility: .visible, presenting: reviewed) { review in
            if let sha = review.headSHA {
                Button("Merge into \(review.base.isEmpty ? String(localized: "the main branch") : review.base)") { merge(sha: sha) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { review in
            Text("Merge commit \(review.headSHA?.prefix(12) ?? "") into \(ref.fullName) on GitHub.")
        }
    }

    private func load() async {
        do {
            status = try await store.pullRequest(ref)
            problem = nil
        } catch let error as AgentError {
            switch error {
            case .server(let code, _) where code == 404:
                unavailable = true
            case .notAllowed, .notConnected:
                unavailable = true
            default:
                problem = error.localizedDescription
            }
        } catch {
            problem = error.localizedDescription
        }
    }

    private func merge(sha: String) {
        merging = true
        problem = nil
        Task {
            do {
                try await store.merge(ref, sha: sha)
                await load()
            } catch {
                await load()
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            merging = false
        }
    }
}

/// Open, merged or closed, and how the checks went.
private struct StateLine: View {
    let status: PullRequestStatus

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(color)
            Text(words)
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        if status.merged { return "checkmark.circle.fill" }
        if !status.isOpen { return "xmark.circle.fill" }
        if status.checks.failed > 0 { return "xmark.octagon.fill" }
        if status.checks.running > 0 { return "clock.fill" }
        return "circle.fill"
    }

    private var color: Color {
        if status.merged { return .purple }
        if !status.isOpen { return .secondary }
        if status.checks.failed > 0 { return .red }
        if status.checks.running > 0 { return .orange }
        return .green
    }

    private var words: String {
        if status.merged { return String(localized: "Merged") }
        if !status.isOpen { return String(localized: "Closed") }
        let c = status.checks
        if c.failed > 0 { return String(localized: "\(c.failed) of \(c.total) checks failed") }
        if c.running > 0 { return String(localized: "Checks running (\(c.passed) of \(c.total) done)") }
        if status.draft { return String(localized: "Draft") }
        if status.mergeable == false { return String(localized: "Has conflicts with \(status.base)") }
        if status.headSHA == nil { return AgentError.missingHeadCommit.localizedDescription }
        if c.total > 0 { return String(localized: "All checks passed") }
        return String(localized: "Ready to merge")
    }
}

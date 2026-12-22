import KipKit
import SwiftUI

/// What Kip did for one reply, folded into a single line above it: "Read 4 files and ran a
/// command". While Kip works, the line says what it's doing right now ("Reading README.md")
/// next to its boat puffing smoke. Tap it to see every step, and what you allowed.
struct WorkLine: View {
    @Environment(ChatStore.self) private var store
    let conv: String
    let run: String?
    /// What became of things Kip asked your OK for during this reply.
    var records: [Record] = []

    @State private var expanded = false

    /// Kip's boat beside the line: larger than the old 24 pt tile, so its rocking and smoke
    /// are easy to see. The clip is 288 px square, so it stays crisp at 3x.
    static let markSize: CGFloat = 40

    private var steps: [WorkStep] {
        run.map { store.work(in: conv, run: $0) } ?? []
    }
    private var isLive: Bool {
        run.map { store.activeRuns[conv] == $0 } ?? store.optimisticWorkingConversations.contains(conv)
    }
    private var isCancelling: Bool {
        run.map { store.cancellingRuns.contains($0) } ?? false
    }

    var body: some View {
        let steps = self.steps
        // Nothing to show yet (Kip has just started and hasn't done anything): the line isn't a
        // button. It used to be a disabled button, and a disabled button fades its whole label,
        // which made the boat beside "Kip is on it" look dim, most of all in dark mode.
        let canExpand = !(steps.isEmpty && records.isEmpty)
        VStack(alignment: .leading, spacing: 0) {
            if canExpand {
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    summary(steps)
                }
                .buttonStyle(.plain)
                .accessibilityHint(expanded ? Text("Hides the steps") : Text("Shows each step"))
            } else {
                summary(steps)
            }

            if expanded {
                StepList(steps: steps, records: records)
                    .padding(.leading, Self.markSize + 10)
                    .padding(.top, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func summary(_ steps: [WorkStep]) -> some View {
        HStack(spacing: 10) {
            KipMark(size: Self.markSize, mood: isLive ? .working : .resting, showsTile: false)
            if isLive {
                LiveWorkText(text: liveText)
            } else {
                // The finished line stays small and quiet, with no trace of the shimmer: the
                // live text (and its TimelineView) is gone from the view once Kip finishes.
                Text(doneText(steps))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if !steps.isEmpty || !records.isEmpty {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private var liveText: String {
        WorkSummary.liveStatus(
            isCancelling: isCancelling,
            currentStep: run != nil ? store.currentStep(in: conv) : nil,
            activity: run != nil ? store.activity[conv] : nil,
            activityAgent: run != nil ? store.activityAgent[conv] : nil
        )
    }

    private func doneText(_ steps: [WorkStep]) -> String {
        var parts: [String] = []
        if let text = WorkSummary.text(for: steps) { parts.append(text) }
        if let failures = WorkSummary.failures(in: steps) { parts.append(failures) }
        let allowed = records.filter { $0.outcome == .allowed }.count
        let refused = records.count - allowed
        if allowed > 0 {
            parts.append(allowed == 1 ? String(localized: "you allowed 1 thing") : String(localized: "you allowed \(allowed) things"))
        }
        if refused > 0 {
            parts.append(refused == 1 ? String(localized: "1 thing didn\u{2019}t go ahead") : String(localized: "\(refused) things didn\u{2019}t go ahead"))
        }
        guard !parts.isEmpty else { return String(localized: "Thought it over") }
        let text = parts.joined(separator: " \u{00B7} ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

/// What Kip is doing right now ("Kip is on it", "Reading README.md"), beside its working boat
/// (#90). Larger and a little heavier than the finished line, so it reads at a glance next to
/// the 40 pt boat, with a soft band of light sweeping across it while Kip works.
///
/// The sweep runs on a TimelineView, so it stops by itself when the line goes away (Kip
/// finishes and the work line swaps in its plain summary) or scrolls off screen: there's no
/// timer to leak. With Reduce Motion on there's no sweep, only the text in the primary color.
/// It's still just Text, so VoiceOver reads it as it is.
private struct LiveWorkText: View {
    let text: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let shimmer = Shimmer()
    /// Between sweeps, and outside the band, the text is as strong as secondary text...
    private static let base = Color.primary.opacity(0.6)
    /// ...and at the band's center it's full primary, which keeps contrast in light and dark.
    private static let highlight = Color.primary

    var body: some View {
        if reduceMotion {
            label.foregroundStyle(.primary)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                label.foregroundStyle(gradient(at: context.date))
            }
        }
    }

    private var label: some View {
        Text(text)
            .font(.body.weight(.medium))
            .lineLimit(1)
            .contentTransition(.opacity)
            .animation(.easeInOut(duration: 0.2), value: text)
    }

    private func gradient(at date: Date) -> LinearGradient {
        let band = Self.shimmer.band(at: date.timeIntervalSinceReferenceDate)
        // Past either end of the band the gradient holds its end color, the plain base.
        return LinearGradient(
            colors: [Self.base, Self.highlight, Self.base],
            startPoint: UnitPoint(x: band.start, y: 0.5),
            endPoint: UnitPoint(x: band.end, y: 0.5))
    }
}

/// The steps behind a work line, each with its symbol, and what it was about.
private struct StepList: View {
    let steps: [WorkStep]
    let records: [Record]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(steps) { step in
                Label {
                    HStack(spacing: 6) {
                        Text(step.finished ? past(step) : step.present)
                            .lineLimit(2)
                            .truncationMode(.middle)
                        if step.ok == false {
                            Text("Didn\u{2019}t work")
                                .foregroundStyle(Color("Sunset"))
                        }
                    }
                } icon: {
                    Image(systemName: step.kind.symbol)
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                }
            }
            ForEach(Array(records.enumerated()), id: \.offset) { _, record in
                RecordLine(record: record, leading: true)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    /// A finished step, named by what it was about when there's something to name.
    private func past(_ step: WorkStep) -> String {
        guard let target = step.target, !target.isEmpty else { return ToolLabel.describe(step.tool) }
        return "\(ToolLabel.describe(step.tool)): \(target)"
    }
}

import KipKit
import SwiftUI

/// What Kip did for one reply, as a single line above it: "Worked for 40 seconds · 4 steps".
/// While Kip works, the line says what it's doing right now ("Reading README.md") next to its
/// boat puffing smoke, and nothing Kip writes for itself shows as if it were the reply. Tap it
/// to see every step in order, with Kip's notes and what you allowed.
struct WorkLine: View {
    @Environment(ChatStore.self) private var store
    let conv: String
    let run: String?
    /// What became of things Kip asked your OK for during this reply.
    var records: [DatedRecord] = []

    @State private var expanded = false

    /// The same boat, in the same place, as beside a reply with no work line.
    static let markSize = ChatColumn.mark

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
        let rows = WorkOutline.rows(steps, records: records)
        // Nothing to show yet (Kip has just started and hasn't done anything): the line isn't a
        // button. It used to be a disabled button, and a disabled button fades its whole label,
        // which made the boat beside "Kip is on it" look dim, most of all in dark mode.
        VStack(alignment: .leading, spacing: 0) {
            if !rows.isEmpty {
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    summary(rows, steps: steps)
                }
                .buttonStyle(.plain)
                .accessibilityHint(expanded ? Text("Hides the steps") : Text("Shows each step"))
            } else {
                summary(rows, steps: steps)
            }

            if expanded, !rows.isEmpty {
                StepList(rows: rows, run: run)
                    .padding(.leading, Self.markSize + ChatColumn.gap)
                    .padding(.top, 8)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func summary(_ rows: [WorkOutline.Row], steps: [WorkStep]) -> some View {
        HStack(spacing: ChatColumn.gap) {
            KipMark(size: Self.markSize, mood: isLive ? .working : .resting, showsTile: false)
            if isLive {
                LiveWorkText(text: liveText)
            } else {
                // The finished line stays small and quiet, with no trace of the shimmer: the
                // live text (and its TimelineView) is gone from the view once Kip finishes.
                let words = FinishedWork.text(rows: rows, steps: steps, time: run.flatMap { store.runTimes[$0] })
                    ?? String(localized: "Thought it over")
                // Never wraps: with large text on an iPhone, only its first part stays.
                ViewThatFits(in: .horizontal) {
                    Text(words)
                    Text(words.components(separatedBy: " \u{00B7} ").first ?? words)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
            }
            if !rows.isEmpty {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
        }
        #if os(iOS)
        .frame(minHeight: 44)
        #endif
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

/// The steps behind a work line, in order: each with its symbol and what it was about, what
/// happened inside a stage lined up under it, and the words behind a note or a thought.
private struct StepList: View {
    @Environment(ChatStore.self) private var store
    let rows: [WorkOutline.Row]
    let run: String?

    /// How many steps have words to load, so a new one is fetched while Kip is still working.
    private var wordy: Int {
        rows.reduce(0) { $0 + ([$1] + $1.children).filter { $0.step?.hasText == true }.count }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(rows) { row in
                StepRow(row: row, run: run)
                if !row.children.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(row.children) { child in
                            StepRow(row: child, run: run)
                        }
                    }
                    .padding(.leading, 26)
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Asked again when Kip writes more, and once your Mac is back in reach.
        .task(id: "\(wordy)|\(store.isConnected)") {
            guard let run, wordy > 0, store.isConnected else { return }
            await store.loadStepTexts(run: run)
        }
    }
}

private struct StepRow: View {
    let row: WorkOutline.Row
    let run: String?

    var body: some View {
        switch row.content {
        case .record(let record):
            RecordLine(record: record, leading: true)
        case .words(let step):
            StepWords(row: row, step: step, run: run)
        case .steps:
            Label {
                HStack(spacing: 6) {
                    Text(row.title)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    if row.failed {
                        Text("Didn\u{2019}t work")
                            .foregroundStyle(Color("Sunset"))
                    }
                }
            } icon: {
                Image(systemName: row.symbol)
                    .foregroundStyle(row.isOpen ? .primary : .secondary)
                    .frame(width: 18)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// A note Kip wrote for itself, such as its plan, or a thought: its first two lines, and the
/// rest when you tap it. Lighter than the reply, because it isn't one.
private struct StepWords: View {
    @Environment(ChatStore.self) private var store
    let row: WorkOutline.Row
    let step: WorkStep
    let run: String?

    @State private var open = false

    private var words: String? {
        run.flatMap { store.stepTexts[$0]?[step.id] }
    }

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                if let words {
                    Button {
                        withAnimation(.snappy) { open.toggle() }
                    } label: {
                        Text(open ? words : PlainText.preview(words))
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(open ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(open ? Text("Shows less") : Text("Shows all of it"))
                } else if !store.isConnected {
                    Text("Kip will show this once it reaches your Mac.")
                        .foregroundStyle(.tertiary)
                }
            }
        } icon: {
            Image(systemName: row.symbol)
                .frame(width: 18)
        }
    }
}

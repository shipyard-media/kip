import KipKit
import SwiftUI

/// What Kip did for one reply, as a single line above it: "Worked for 40 seconds · 4 steps".
/// Tap it to see every step in order, with Kip's notes and what you allowed. While Kip works,
/// the water above the message field says what it's doing instead (`WaterlineView`).
struct WorkLine: View {
    @Environment(ChatStore.self) private var store
    let conv: String
    let run: String
    /// What became of things Kip asked your OK for during this reply.
    var records: [DatedRecord] = []

    @State private var expanded = false

    /// The same boat, in the same place, as beside a reply with no work line.
    static let markSize = ChatColumn.mark

    var body: some View {
        let steps = store.work(in: conv, run: run)
        let rows = WorkOutline.rows(steps, records: records)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                summary(rows, steps: steps)
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? Text("Hides the steps") : Text("Shows each step"))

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
            KipMark(size: Self.markSize, showsTile: false)
            let words = FinishedWork.text(rows: rows, steps: steps, time: store.runTimes[run])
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
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(expanded ? 90 : 0))
                .accessibilityHidden(true)
            Spacer(minLength: 0)
        }
        #if os(iOS)
        .frame(minHeight: 44)
        #endif
        .contentShape(Rectangle())
    }
}

/// The steps behind a work line, or opened from the water, in order: each with its symbol and
/// what it was about, what happened inside a stage lined up under it, and the words behind a
/// note or a thought.
struct StepList: View {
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

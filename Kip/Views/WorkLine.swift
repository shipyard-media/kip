import KipKit
import SwiftUI

/// What Kip did for one reply, folded into a single line above it: "Read 4 files and ran a
/// command". While Kip works, the line says what it's doing right now ("Reading README.md")
/// next to its boat puffing smoke. Tap it to see every step, and what you allowed.
struct WorkLine: View {
    @Environment(ChatStore.self) private var store
    let conv: String
    let run: String
    /// What became of things Kip asked your OK for during this reply.
    var records: [Record] = []

    @State private var expanded = false

    /// Kip's boat beside the line: larger than the old 24 pt tile, so its rocking and smoke
    /// are easy to see. The clip is 288 px square, so it stays crisp at 3x.
    static let markSize: CGFloat = 40

    private var steps: [WorkStep] { store.work(in: conv, run: run) }
    private var isLive: Bool { store.activeRuns[conv] == run }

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
            Group {
                if isLive {
                    Text(liveText)
                        .contentTransition(.opacity)
                        .animation(.easeInOut(duration: 0.2), value: liveText)
                } else {
                    Text(doneText(steps))
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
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
        if let step = store.currentStep(in: conv) { return step.present }
        if let tool = store.activity[conv] { return ToolLabel.describe(tool, agent: store.activityAgent[conv]) }
        return String(localized: "Kip is on it")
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

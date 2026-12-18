import KipKit
import SwiftUI

/// The steps the agent is working through for your latest request, pinned under the
/// conversation's title. Folded, it's one line: a ring that fills as steps get done, the step
/// it's on, and how many are done. Tap it to see every step, ticked off as the agent goes.
///
/// It shows while the agent works on a request it broke into steps, and stays afterwards only
/// if some are left undone. One-step answers and finished tasks don't get one: the reply says it.
struct PlanBar: View {
    @Environment(ChatStore.self) private var store
    let conv: String

    @State private var expanded = false

    var body: some View {
        let plan = store.visiblePlan(in: conv)
        VStack(spacing: 0) {
            if let plan {
                card(plan, working: store.isWorking(in: conv))
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .padding(.bottom, 4)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: plan)
        .onChange(of: conv) { expanded = false }
    }

    private func card(_ plan: AgentPlan, working: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                summary(plan, working: working)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilitySummary(plan, working: working))
            .accessibilityHint(expanded ? Text("Hides the steps") : Text("Shows every step"))

            if expanded {
                Divider()
                    .padding(.leading, 44)
                list(plan, working: working)
                    .transition(.opacity)
            }
        }
        .modifier(PlanCardBackground())
    }

    /// The folded line.
    private func summary(_ plan: AgentPlan, working: Bool) -> some View {
        HStack(spacing: 12) {
            ProgressRing(done: plan.doneCount, total: plan.steps.count)
            VStack(alignment: .leading, spacing: 1) {
                Text(plan.current?.text ?? "")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(expanded ? 3 : 1)
                Text(progress(plan, working: working))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(expanded ? 180 : 0))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    /// Every step, ticked off as the agent goes. A long list scrolls inside the card so the
    /// conversation stays in view.
    @ViewBuilder
    private func list(_ plan: AgentPlan, working: Bool) -> some View {
        let rows = VStack(alignment: .leading, spacing: 10) {
            ForEach(plan.steps) { step in
                StepRow(step: step, working: working)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)

        if plan.steps.count > 7 {
            ScrollView {
                rows
            }
            .frame(maxHeight: 280)
        } else {
            rows
        }
    }

    private func progress(_ plan: AgentPlan, working: Bool) -> String {
        String(localized: "\(plan.doneCount) of \(plan.steps.count) done")
    }

    private func accessibilitySummary(_ plan: AgentPlan, working: Bool) -> Text {
        let now = plan.current?.text ?? ""
        return Text("Steps: \(progress(plan, working: working)). \(working ? String(localized: "Now") : String(localized: "Next")): \(now)")
    }
}

/// One step: a filled check when it's done, a spinner on the one the agent is on, an empty
/// circle for the rest, as Reminders draws a list.
private struct StepRow: View {
    let step: AgentPlan.Step
    let working: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            icon
                .frame(width: 20)
            Text(step.text)
                .font(.subheadline)
                .foregroundStyle(step.state == .done ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(step.text), \(stateWords)"))
    }

    private var isActive: Bool { step.state == .active && working }

    @ViewBuilder
    private var icon: some View {
        if step.state == .done {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.tint)
                .imageScale(.medium)
        } else if isActive {
            ProgressView()
                .controlSize(.small)
                #if os(macOS)
                .scaleEffect(0.8)
                #endif
        } else {
            Image(systemName: "circle")
                .foregroundStyle(.tertiary)
                .imageScale(.medium)
        }
    }

    private var stateWords: String {
        if step.state == .done { return String(localized: "done") }
        if isActive { return String(localized: "in progress") }
        return String(localized: "not done yet")
    }
}

/// A small ring that fills as steps get done, with a check once they all are.
private struct ProgressRing: View {
    let done: Int
    let total: Int

    private var fraction: Double { total > 0 ? Double(done) / Double(total) : 0 }

    var body: some View {
        ZStack {
            Circle()
                .stroke(.quaternary, lineWidth: 3)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if total > 0, done == total {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.tint)
            }
        }
        .frame(width: 22, height: 22)
        .animation(.smooth, value: fraction)
        .accessibilityHidden(true)
    }
}

/// Liquid Glass where the OS has it, as the message field has; a material card before that.
private struct PlanCardBackground: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, macOS 26, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: 14))
        } else {
            material(content)
        }
        #else
        material(content)
        #endif
    }

    private func material(_ content: Content) -> some View {
        content
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
    }
}

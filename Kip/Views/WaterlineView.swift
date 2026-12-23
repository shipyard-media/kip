import KipKit
import SwiftUI

/// A faint waterline above the message field, with Kip's boat on it (kip#156). It rests at the
/// left. While Kip works it drifts past a dot for each step it knows of, with one line saying
/// what it's doing, and only then does the water move. When it needs you it stops and says so.
/// Tap the water to see the steps.
///
/// This is the only place that says what Kip is doing now: once it's done, the line that stays
/// is in the conversation, above the reply (`WorkLine`).
struct WaterlineView: View {
    @Environment(ChatStore.self) private var store
    let conv: String?
    /// One line of text tall: the keyboard is up, or there's little room.
    let isStrip: Bool
    /// Takes you to the card that waits, when you've scrolled away from it.
    let onShow: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var expanded = false
    /// Just finished: the boat goes to the far side, then back to rest.
    @State private var arrived = false

    var body: some View {
        let water = store.waterline(in: conv)
        VStack(spacing: 0) {
            if expanded, let conv, hasSteps(water) {
                CourseSteps(conv: conv)
                    .chatColumn()
                    .transition(.opacity)
            }
            line(water)
        }
        .onChange(of: conv) {
            expanded = false
            arrived = false
        }
        .onChange(of: water.state) { old, new in
            if new != .working { withAnimation(.snappy) { expanded = expanded && hasSteps(water) } }
            arrived = old == .working && new == .resting && !reduceMotion
        }
        .task(id: arrived) {
            guard arrived else { return }
            try? await Task.sleep(for: .seconds(2.6))
            if !Task.isCancelled { arrived = false }
        }
    }

    /// Whether tapping has anything to show.
    private func hasSteps(_ water: Waterline) -> Bool {
        guard let conv else { return false }
        if store.visiblePlan(in: conv) != nil { return true }
        guard let run = store.activeRuns[conv] else { return false }
        return !WorkOutline.rows(store.work(in: conv, run: run)).isEmpty
    }

    private func hint(_ opens: Bool) -> String {
        guard opens else { return "" }
        return expanded ? String(localized: "Hides the steps") : String(localized: "Shows every step")
    }

    private func line(_ water: Waterline) -> some View {
        let opens = hasSteps(water)
        // Nothing moves while Kip rests, or while nobody is looking.
        let moves = water.state == .working && !reduceMotion && scenePhase != .background
        return HStack(spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy) { expanded.toggle() }
            } label: {
                Water(
                    water: water, at: arrived ? Waterline.arrival : water.position,
                    opens: opens, isOpen: expanded, isStrip: isStrip, moves: moves
                )
            }
            .buttonStyle(.plain)
            .allowsHitTesting(opens)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(water.spoken))
            .accessibilityAction {
                if opens { expanded.toggle() }
            }
            .accessibilityRemoveTraits(opens ? [] : .isButton)
            .accessibilityHint(Text(hint(opens)))
            .accessibilityAddTraits(water.state == .working ? .updatesFrequently : [])
            if water.state == .needsYou, let onShow {
                Button("Show", action: onShow)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .chatColumn(margin: 0)
        .background(alignment: .bottom) { Sea(moves: moves) }
    }
}

/// The boat, its dots and its words.
private struct Water: View {
    let water: Waterline
    let at: Double
    let opens: Bool
    let isOpen: Bool
    let isStrip: Bool
    let moves: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var boat: CGFloat { isStrip ? 26 : 38 }
    /// At rest it's little more than the line and the boat.
    private var height: CGFloat { max(isStrip ? 26 : 36, line + Sea.depth + 2) }
    /// The words' own height, which grows with larger text.
    @ScaledMetric(relativeTo: .subheadline) private var line: CGFloat = 17

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let x = max(boat / 2, min(width - boat / 2, width * at))
            ZStack(alignment: .bottomLeading) {
                course(width: width)
                words(width: width, x: x)
                KipMark(size: boat, mood: water.state == .working ? .working : .resting, showsTile: false)
                    .rotationEffect(.degrees(water.state == .stuck ? -14 : 0), anchor: .bottom)
                    // The clip leaves clear space under the hull, so it sits a little low.
                    .offset(x: x - boat / 2, y: boat * 0.14)
            }
            .frame(width: width, height: geometry.size.height, alignment: .bottomLeading)
            .animation(reduceMotion ? nil : .easeInOut(duration: 1.4), value: at)
            .animation(reduceMotion ? nil : .snappy, value: water.state)
        }
        .frame(height: height)
        .contentShape(Rectangle())
    }

    /// Dots for the steps, or a thin line that fills when there are many.
    @ViewBuilder
    private func course(width: CGFloat) -> some View {
        if let course = water.course {
            if course.showsDots {
                ForEach(0..<course.count, id: \.self) { i in
                    let done = i < course.done
                    Circle()
                        .fill(done ? AnyShapeStyle(.tint) : AnyShapeStyle(.background))
                        .overlay { Circle().strokeBorder(done ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary), lineWidth: 1.5) }
                        .frame(width: 7, height: 7)
                        .offset(x: width * Waterline.dot(i, of: course.count) - 3.5, y: 3.5 - Sea.surface)
                }
            } else {
                Capsule()
                    .fill(.quaternary)
                    .frame(width: width * 0.6, height: 3)
                    .overlay(alignment: .leading) {
                        Capsule().fill(.tint).frame(width: width * 0.6 * course.fraction)
                    }
                    .offset(x: width * 0.2, y: 1.5 - Sea.surface)
            }
        }
    }

    /// On the side of the boat with more room, so a phone always fits a few words.
    @ViewBuilder
    private func words(width: CGFloat, x: CGFloat) -> some View {
        if let text = water.words {
            let right = x < width / 2
            let room = max(0, (right ? width - x : x) - boat / 2 - 6)
            HStack(spacing: 5) {
                if water.state == .working {
                    LiveWorkText(text: text, moves: moves)
                } else {
                    Text(text)
                        .font(.subheadline.weight(water.state == .needsYou ? .semibold : .regular))
                        .foregroundStyle(water.state == .needsYou ? .primary : .secondary)
                        .lineLimit(1)
                }
                if opens {
                    Image(systemName: "chevron.up")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
            }
            .minimumScaleFactor(0.8)
            .frame(width: room, alignment: right ? .leading : .trailing)
            .offset(x: right ? x + boat / 2 + 6 : 0, y: -Sea.depth - 2)
        }
    }
}

/// The water itself, edge to edge: a thin wave with the faintest blue under it, down behind the
/// message field. It's still unless Kip is working.
struct Sea: View {
    let moves: Bool

    /// How far below the wave the boat's row ends.
    static let depth: CGFloat = 7
    /// The middle of the wave, up from there. Dots float on it.
    static let surface: CGFloat = depth - 1.6

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !moves)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 9) / 9
            Wave(phase: phase)
                .stroke(Color.accentColor.opacity(contrast == .increased ? 0.8 : 0.35), lineWidth: contrast == .increased ? 1.5 : 1)
        }
        .frame(height: Self.depth)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One low wave every 130 points, moved along by `phase` (0 to 1 is one wave).
private struct Wave: Shape {
    var phase: Double

    func path(in rect: CGRect) -> Path {
        let length = 130.0, height = 1.6
        var path = Path()
        var x = 0.0
        while x <= rect.width + 4 {
            let y = height + height * sin((x / length + phase) * 2 * .pi)
            if x == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
            x += 4
        }
        return path
    }
}

/// The steps, opened from the water: Kip's checklist when it made one, and what it did so far.
private struct CourseSteps: View {
    @Environment(ChatStore.self) private var store
    let conv: String

    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let plan = store.visiblePlan(in: conv) {
                    PlanSteps(plan: plan, working: store.isWorking(in: conv))
                }
                if let run = store.activeRuns[conv] {
                    let rows = WorkOutline.rows(store.work(in: conv, run: run))
                    if !rows.isEmpty {
                        if store.visiblePlan(in: conv) != nil { Divider() }
                        StepList(rows: rows, run: run)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: ContentHeight.self, value: geometry.size.height)
                }
            }
        }
        .onPreferenceChange(ContentHeight.self) { height = $0 }
        // As tall as the steps, up to a point: the conversation stays in view above them.
        .frame(height: min(max(height, 1), 260))
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private struct ContentHeight: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }
}

/// Kip's checklist for a bigger request, ticked off as it goes.
private struct PlanSteps: View {
    let plan: AgentPlan
    let working: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(plan.steps) { step in
                PlanStepRow(step: step, working: working)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One step: a filled check when it's done, a spinner on the one the agent is on, an empty
/// circle for the rest, as Reminders draws a list.
private struct PlanStepRow: View {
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

/// What Kip is doing right now ("Kip is on it", "Reading README.md"), beside its working boat
/// (#90), with a soft band of light sweeping across it while Kip works.
///
/// The sweep runs on a TimelineView, so it stops by itself when the words go away: there's no
/// timer to leak. With Reduce Motion on there's no sweep, only the text in the primary color.
/// It's still just Text, so VoiceOver reads it as it is.
private struct LiveWorkText: View {
    let text: String
    let moves: Bool

    private static let shimmer = Shimmer()
    /// Between sweeps, and outside the band, the text is as strong as secondary text...
    private static let base = Color.primary.opacity(0.6)
    /// ...and at the band's center it's full primary, which keeps contrast in light and dark.
    private static let highlight = Color.primary

    var body: some View {
        if moves {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                label.foregroundStyle(gradient(at: context.date))
            }
        } else {
            label.foregroundStyle(.primary)
        }
    }

    private var label: some View {
        Text(text)
            .font(.subheadline.weight(.medium))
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

/// What's behind the water and the message field: the conversation fades out as it goes under
/// the horizon, so words on the water are never drawn over words behind it.
struct SeaBackground: ViewModifier {
    func body(content: Content) -> some View {
        content.background {
            Rectangle()
                .fill(.background)
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                            .frame(height: 14)
                        Color.black
                    }
                }
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

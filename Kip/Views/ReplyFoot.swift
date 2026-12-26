import KipKit
import SwiftUI

/// What ends one of Kip's replies: its buttons, and nothing else (kip#231). They're what says that
/// Kip is done, so they take the boat's place: after its nod when the job was a longer one, else
/// at once. Only the newest reply shows them. An older one has them under your finger, or under
/// the pointer on the Mac.
struct ReplyFoot: View {
    @Environment(ChatStore.self) private var store
    @Environment(ReplyFocus.self) private var focus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let conv: String
    let run: String
    /// The reply's last words, for its buttons. Nil when it ended without any.
    let message: ChatMessage?
    /// The newest one, and Kip isn't working on the next.
    let isNewest: Bool
    /// The boat that has gone, by when it left: its fade starts here.
    @State private var gone: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if Self.hasRow(message: message, isNewest: isNewest) {
                row
                    .padding(.top, 4)
            }
            SearchOffLine(conv: conv, run: run, reply: message?.text ?? "", steps: store.work(in: conv, run: run))
            // A plan reached its limit here, and something else answered.
            if let note = store.planLimits[run]?.note(isOwner: store.isMacOwner) {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                    .accessibilityIdentifier("planLimitNote")
            }
        }
        // In line with the reply's words.
        .padding(.leading, ReplyLook.inset)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// On iPhone and iPad an older reply keeps no room for buttons: they come when you touch and
    /// hold its words. One without words has nothing to hold, so its button stays.
    static func hasRow(message: ChatMessage?, isNewest: Bool) -> Bool {
        #if os(macOS)
        return true
        #else
        return isNewest || message == nil
        #endif
    }

    private var isShown: Bool {
        #if os(macOS)
        isNewest || focus.pointed?.run == run || focus.steps?.run == run
        #else
        true
        #endif
    }

    /// The boat while it nods, then the buttons. The boat's own pictures decide nothing here: the
    /// buttons are there, and work, from the moment it goes.
    private var row: some View {
        let clock = isNewest && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled ? store.boats[conv] : nil
        let leaves = clock?.leavesAt
        let hasBoat = clock?.isLeaving(at: Date()) == true && gone != leaves
        return ZStack(alignment: .leading) {
            ReplyActions(message: message, conv: conv, run: run)
                .modifier(FootHeight())
                .opacity(isShown && !hasBoat ? 1 : 0)
                .allowsHitTesting(isShown && !hasBoat)
                .accessibilityHidden(hasBoat)
                .animation(.easeInOut(duration: 0.15), value: isShown)
            if hasBoat {
                FootBoat(clock: clock)
                    .transition(.opacity)
            }
        }
        .task(id: leaves) {
            guard let leaves else { return }
            let wait = leaves.timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: BoatClock.fade)) { gone = leaves }
        }
    }
}

/// Says that the reply wasn't checked online because search is off, with the way to turn it on
/// (kip#225). It goes by itself once search works.
private struct SearchOffLine: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif
    let conv: String
    let run: String
    let reply: String
    let steps: [WorkStep]

    var body: some View {
        let failed = steps.contains { $0.tool == "web.search" && $0.ok == false }
        // One view whether it says something or not, so the question to your Mac is asked once.
        VStack(alignment: .leading, spacing: 4) {
            if failed, let line {
                Text(line.words)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                #if os(macOS)
                if line.canTurnOn {
                    Button("Turn On Web Search") {
                        navigator.settingsTab = .connections
                        navigator.showsWebSearch = true
                        openSettings()
                    }
                    .controlSize(.small)
                }
                #endif
            }
        }
        .padding(.top, failed && line != nil ? 4 : 0)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("searchOffLine")
        .task(id: failed) {
            if failed { await store.loadSearchState() }
        }
    }

    private var line: SearchOff? {
        #if os(macOS)
        let isMac = true
        #else
        let isMac = false
        #endif
        return SearchOff.line(for: reply, steps: steps, state: store.searchState, isOwner: store.isMacOwner, isMac: isMac)
    }
}

/// The line at the end of the conversation while Kip works, with the boat: what it's doing now,
/// and the steps when you tap it. While a card waits for you, it says so and keeps still. Once Kip is done, `ReplyFoot` takes its place under the reply,
/// as tall as this one.
struct LiveFoot: View {
    @Environment(ChatStore.self) private var store
    let line: LiveLine
    let conv: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var expanded = false

    var body: some View {
        let run = store.activeRuns[conv]
        let rows = run.map { WorkOutline.rows(store.work(in: conv, run: $0)) } ?? []
        let plan = store.visiblePlan(in: conv)
        let opens = !rows.isEmpty || plan != nil
        VStack(alignment: .leading, spacing: 0) {
            if opens {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { expanded.toggle() }
                } label: {
                    words(opens: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(line.spoken))
                .accessibilityHint(expanded ? Text("Hides the steps") : Text("Shows each step"))
                .accessibilityAddTraits(.updatesFrequently)
            } else {
                words(opens: false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(line.spoken))
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if expanded, opens {
                StepsDone(plan: plan, isWorking: true, rows: rows, run: run)
                    .padding(.leading, FootBoat.indent)
            }
        }
        .padding(.leading, ReplyLook.inset)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The boat rocks and the words shimmer on one clock. It stops while nobody is looking, and
    /// with Reduce Motion.
    @ViewBuilder
    private func words(opens: Bool) -> some View {
        if !reduceMotion, scenePhase != .background, line.state == .working {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                words(opens: opens, at: context.date)
            }
        } else {
            words(opens: opens, at: nil)
        }
    }

    private func words(opens: Bool, at date: Date?) -> some View {
        HStack(spacing: FootBoat.gap) {
            FootBoat(clock: store.boats[conv], date: date)
            HStack(spacing: 5) {
                LiveWorkText(text: line.words, lines: line.isKipsWords ? 2 : 1, date: date)
                if let course = line.course {
                    Text("\(course.step) of \(course.count)")
                        .font(FootText.live)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                }
                if opens { FootChevron(isOpen: expanded) }
            }
        }
        .modifier(FootHeight())
        .contentShape(Rectangle())
    }
}

/// Kip's boat in a conversation: small, and only there while Kip works (kip#231). It rocks and
/// puffs, and after a longer job that went well it levels out and nods before it goes (kip#212).
/// It's still with Reduce Motion or in Low Power Mode.
private struct FootBoat: View {
    static let size: CGFloat = 24
    static let gap: CGFloat = 8
    /// Where the words beside it start.
    static let indent = size + gap

    /// When it rocks, from the store: whichever line has the boat next goes on where this one is.
    let clock: BoatClock?
    /// The moment to draw, from a line that keeps time already. Without one, the boat keeps its own
    /// until it's still.
    var date: Date?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        boat
            .frame(width: Self.size, height: Self.size)
            .accessibilityHidden(true)
            .task {
                for await _ in NotificationCenter.default.notifications(named: .NSProcessInfoPowerStateDidChange) {
                    savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                }
            }
    }

    @ViewBuilder
    private var boat: some View {
        if let clock, !reduceMotion, !savesPower {
            if let date {
                drawing(clock.pose(at: date))
            } else if let rests = clock.restsAt {
                TimelineView(UntilThen(end: rests)) { context in
                    drawing(clock.pose(at: context.date))
                }
            } else {
                KipMark(size: Self.size)
            }
        } else {
            KipMark(size: Self.size)
        }
    }

    private func drawing(_ pose: BoatPose) -> some View {
        ZStack {
            // Behind the boat, so they come out of the funnel. They rise past the top of its square.
            ForEach(Array(pose.puffs.enumerated()), id: \.offset) { _, puff in
                if let smoke = KipArt.work.picture("puff") {
                    BoatPicture(image: smoke)
                        .frame(width: Self.size * puff.size, height: Self.size * puff.size)
                        .opacity(puff.opacity)
                        .position(x: Self.size * puff.x, y: Self.size * puff.y)
                }
            }
            if let name = pose.picture.name, let picture = KipArt.work.picture(name) {
                BoatPicture(image: picture)
            } else {
                KipMark(size: Self.size)
            }
        }
        .frame(width: Self.size, height: Self.size)
    }
}

private enum FootText {
    #if os(macOS)
    static let live = Font.callout
    #else
    static let live = Font.footnote
    #endif
}

private struct FootChevron: View {
    let isOpen: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(isOpen ? 90 : 0))
            .accessibilityHidden(true)
    }
}

/// Easy to hit with a finger, and tighter for a pointer. The same while Kip works and once it's
/// done, so nothing moves in between.
private struct FootHeight: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content.frame(minHeight: 44)
        #else
        content.frame(minHeight: 28)
        #endif
    }
}

/// What the line, or a finished reply's menu, opens: Kip's checklist when it made one, and what it
/// did.
struct StepsDone: View {
    let plan: AgentPlan?
    let isWorking: Bool
    let rows: [WorkOutline.Row]
    let run: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let plan { PlanSteps(plan: plan, working: isWorking) }
            if plan != nil, !rows.isEmpty { Divider() }
            if !rows.isEmpty { StepList(rows: rows, run: run) }
        }
        .padding(.top, 4)
        .padding(.bottom, 8)
        .transition(.opacity)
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

/// What Kip is doing right now ("Kip is on it…", "Reading README.md…"), with a soft band of
/// light sweeping across it while Kip works (#90).
///
/// The line it's in keeps the time, on a TimelineView, so it stops by itself when the words go
/// away: there's no timer to leak. With no time to go by there's no sweep, only the text in the
/// primary color. It's still just Text, so VoiceOver reads it as it is.
private struct LiveWorkText: View {
    let text: String
    /// Kip's own words may need a second one.
    var lines = 1
    let date: Date?

    private static let shimmer = Shimmer()
    /// Between sweeps, and outside the band, the text is as strong as secondary text...
    private static let base = Color.primary.opacity(0.6)
    /// ...and at the band's center it's full primary, which keeps contrast in light and dark.
    private static let highlight = Color.primary

    var body: some View {
        if let date {
            label.foregroundStyle(gradient(at: date))
        } else {
            label.foregroundStyle(.primary)
        }
    }

    private var label: some View {
        Text(text)
            .font(FootText.live)
            .lineLimit(lines)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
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

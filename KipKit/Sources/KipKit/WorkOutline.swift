import Foundation

/// Something you decided while Kip worked, and when, so it can sit among the steps.
public struct DatedRecord: Hashable, Sendable {
    public var record: Record
    public var date: Date?
    /// The step it was about, when the agent asked in the middle of one.
    public var step: String?

    public init(_ record: Record, date: Date? = nil, step: String? = nil) {
        self.record = record
        self.date = date
        self.step = step
    }
}

/// What a work line opens to: the steps of one reply in order, as rows to read.
public enum WorkOutline {
    public struct Row: Identifiable, Hashable, Sendable {
        public enum Content: Hashable, Sendable {
            /// One step, or a few of the same kind in a row ("Read 4 files").
            case steps([WorkStep])
            /// Text Kip wrote for itself, or a thought.
            case words(WorkStep)
            /// What you allowed, or didn't.
            case record(Record)
        }

        public var id: String
        public var content: Content
        /// What happened inside a stage.
        public var children: [Row] = []

        /// The step this row is about; the first of a few.
        public var step: WorkStep? {
            switch content {
            case .steps(let steps): return steps.first
            case .words(let step): return step
            case .record: return nil
            }
        }

        /// "Read 4 files", or "Reading README.md" while it's going.
        public var title: String {
            switch content {
            case .record: return ""
            case .words(let step): return step.past
            case .steps(let steps):
                guard let first = steps.first else { return "" }
                if let open = steps.last(where: { !$0.finished }) { return open.present }
                guard steps.count > 1, let words = first.kind.past(steps.count) else { return first.past }
                return words.prefix(1).uppercased() + words.dropFirst()
            }
        }

        public var symbol: String {
            switch content {
            case .record: return "checkmark.circle"
            case .words(let step): return step.role == .thought ? "brain" : "text.alignleft"
            case .steps(let steps):
                if case .stage(let stage)? = steps.first?.role { return stage.symbol }
                return steps.first?.kind.symbol ?? "wrench.and.screwdriver"
            }
        }

        public var isOpen: Bool {
            if case .steps(let steps) = content { return steps.contains { !$0.finished } }
            return false
        }

        /// It didn't work. Not said of a stage: a check that finds something is doing its job.
        public var failed: Bool {
            guard case .steps(let steps) = content, steps.first?.role == .tool else { return false }
            return steps.allSatisfy { $0.ok == false }
        }

        /// Counted in "4 steps".
        var counts: Bool {
            switch content {
            case .steps: return true
            // A step you allowed, in the words for what it did.
            case .record(let record): return record.deed != nil && record.outcome == .allowed
            case .words: return false
            }
        }
    }

    public static func rows(_ steps: [WorkStep], records: [DatedRecord] = []) -> [Row] {
        let stages = Set(steps.compactMap { step -> String? in
            if case .stage = step.role { return step.id }
            return nil
        })
        // A step whose stage isn't here still shows, on its own.
        let parent = { (step: WorkStep) -> String? in step.parent.flatMap { stages.contains($0) ? $0 : nil } }

        // Each thing you decided goes after the last step that had started by then, inside the
        // stage that step belongs to. With no times to go by, it goes at the end.
        var decided: [String?: [Record]] = [:]
        // "Added "Book the campsite" to Reminders" says it all, so it stands in for its step.
        var asked: [String: Record] = [:]
        for item in records {
            if item.record.deed != nil, let id = item.step, let step = steps.first(where: { $0.id == id }) {
                var record = item.record
                record.worked = step.finished ? step.ok : nil
                asked[id] = record
                continue
            }
            let before = item.date.flatMap { date -> WorkStep? in steps.last { ($0.date).map { $0 <= date } ?? false } }
            decided[before?.id ?? (item.date == nil || steps.isEmpty ? nil : steps.first?.id), default: []].append(item.record)
        }

        func build(in stage: String?) -> [Row] {
            var rows: [Row] = []
            func add(_ records: [Record], after id: String) {
                for (i, record) in records.enumerated() {
                    rows.append(Row(id: "record-\(id)-\(i)", content: .record(record)))
                }
            }
            for step in steps where parent(step) == stage {
                switch step.role {
                case .stage:
                    var row = Row(id: step.id, content: .steps([step]), children: build(in: step.id))
                    row.children = row.children + (decided[step.id] ?? []).enumerated().map {
                        Row(id: "record-\(step.id)-\($0.offset)", content: .record($0.element))
                    }
                    rows.append(row)
                    continue
                case .note, .thought:
                    if step.hasText { rows.append(Row(id: step.id, content: .words(step))) }
                case .tool:
                    if let record = asked[step.id] {
                        rows.append(Row(id: step.id, content: .record(record)))
                    } else if case .steps(var same)? = rows.last?.content, let last = same.last, last.role == .tool,
                       last.kind == step.kind, step.kind != .other, step.agent == nil, last.agent == nil,
                       step.kind.past(2) != nil {
                        same.append(step)
                        rows[rows.count - 1].content = .steps(same)
                    } else {
                        rows.append(Row(id: step.id, content: .steps([step])))
                    }
                }
                add(decided[step.id] ?? [], after: step.id)
            }
            return rows
        }
        var rows = build(in: nil)
        for (i, record) in (decided[nil] ?? []).enumerated() {
            rows.append(Row(id: "record-end-\(i)", content: .record(record)))
        }
        return rows
    }
}

/// What a finished reply says about its work: "Worked for 40 seconds · 4 steps".
public enum FinishedWork {
    /// Nil when there's nothing to say: a quick answer gets no line, unless a coding agent gave
    /// it instead of the conversation's model.
    public static func text(rows: [WorkOutline.Row], steps: [WorkStep], time: RunTime?) -> String? {
        guard !rows.isEmpty || time?.by != nil else { return nil }
        let count = rows.filter(\.counts).count
        let onlyThought = count == 0 && rows.allSatisfy { $0.step?.role == .thought }
        guard let time, let seconds = time.seconds else {
            // An agent that doesn't say how long it took.
            var parts = [WorkSummary.text(for: steps), WorkSummary.failures(in: steps)].compactMap { $0 }
            if parts.isEmpty { parts = [allowed(rows) ?? String(localized: "Thought it over")] }
            return parts.joined(separator: " \u{00B7} ")
        }
        let long = duration(seconds)
        var parts: [String]
        if time.wasStopped {
            parts = [String(localized: "Stopped after \(long)")]
        } else if let by = time.by {
            parts = [String(localized: "\(by) worked for \(long)")]
        } else if onlyThought {
            parts = [String(localized: "Thought for \(long)")]
        } else {
            parts = [String(localized: "Worked for \(long)")]
        }
        if count > 0 { parts.append(count == 1 ? String(localized: "1 step") : String(localized: "\(count) steps")) }
        // A step that failed on the way to a good reply is only worth knowing if you look.
        if time.state != "success", !time.wasStopped, let failures = WorkSummary.failures(in: steps) { parts.append(failures) }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// The same for the reply's menu, "Worked for 8 seconds, 1 step", where a quick answer says its
    /// time too. A checklist with something left on it adds how far it got. Nil when nothing is
    /// known about it.
    public static func menuTitle(rows: [WorkOutline.Row], steps: [WorkStep], time: RunTime?, plan: AgentPlan? = nil) -> String? {
        var parts: [String] = []
        // A coding agent that did the work is named, also with no steps of its own (kip#220).
        if !rows.isEmpty || time?.by != nil {
            parts = text(rows: rows, steps: steps, time: time)?.components(separatedBy: " \u{00B7} ") ?? [String(localized: "Thought it over")]
        } else if let time, let seconds = time.seconds {
            let long = duration(seconds)
            parts = [time.wasStopped ? String(localized: "Stopped after \(long)") : String(localized: "Worked for \(long)")]
        }
        if let plan { parts.append(String(localized: "\(plan.doneCount) of \(plan.steps.count) done")) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private static func allowed(_ rows: [WorkOutline.Row]) -> String? {
        let records = rows.compactMap { row -> Record? in
            if case .record(let record) = row.content { return record }
            return nil
        }
        guard !records.isEmpty else { return nil }
        let yes = records.filter { $0.outcome == .allowed }.count
        guard yes == records.count else {
            return records.count == 1 ? String(localized: "1 thing didn\u{2019}t go ahead") : String(localized: "\(records.count - yes) things didn\u{2019}t go ahead")
        }
        return yes == 1 ? String(localized: "You allowed 1 thing") : String(localized: "You allowed \(yes) things")
    }

    /// "a moment", "40 seconds", "3 minutes", "1 hour 5 minutes".
    static func duration(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        if whole < 1 { return String(localized: "a moment") }
        if whole == 1 { return String(localized: "1 second") }
        if whole < 60 { return String(localized: "\(whole) seconds") }
        let minutes = Int((seconds / 60).rounded())
        if minutes == 1 { return String(localized: "1 minute") }
        if minutes < 60 { return String(localized: "\(minutes) minutes") }
        let hours = minutes / 60, rest = minutes % 60
        let long = hours == 1 ? String(localized: "1 hour") : String(localized: "\(hours) hours")
        guard rest > 0 else { return long }
        return rest == 1 ? String(localized: "\(long) 1 minute") : String(localized: "\(long) \(rest) minutes")
    }
}

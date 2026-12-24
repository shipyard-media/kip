import Foundation
import os

/// What a closed iPhone or iPad hears about (kip#134): Kip needs an answer, is done, or couldn't
/// finish. It says only that much. What the conversation is about never leaves your Mac this
/// way, so nothing private is on a lock screen or passes through Apple.
public struct Notice: Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
        case approval, question, finished, failed
    }

    public var kind: Kind
    /// The conversation a tap opens. nil when Kip can't say which one is asking: then a tap
    /// opens Approvals.
    public var conv: String?
    /// What it's about: the request's own id, or the run that ended. One notice for each.
    public var about: String

    /// nil when an id couldn't be part of a name in iCloud.
    public init?(kind: Kind, conv: String?, about: String) {
        guard Self.isPlain(about), conv.map(Self.isPlain) ?? true else { return nil }
        self.kind = kind
        self.conv = conv
        self.about = about
    }

    /// Something waiting for you.
    public init?(_ approval: Approval) {
        self.init(kind: approval.kind == .question ? .question : .approval, conv: approval.conv, about: approval.id)
    }

    /// A run that ended by itself. One you stopped is no news.
    public init?(_ run: RunInfo) {
        switch run.state {
        case "success": self.init(kind: .finished, conv: run.conv, about: run.id)
        case "error", "limit": self.init(kind: .failed, conv: run.conv, about: run.id)
        default: return nil
        }
    }

    public var needsAnswer: Bool { kind == .approval || kind == .question }

    /// Its name in iCloud, which a tap on the notification gives back. The same on every Mac
    /// that hears the same thing, so two Macs can't ring twice.
    public var name: String { "\(kind.rawValue).\(conv ?? "").\(about)" }

    public init?(name: String) {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let kind = Kind(rawValue: parts[0]) else { return nil }
        self.init(kind: kind, conv: parts[1].isEmpty ? nil : parts[1], about: parts[2])
    }

    private static func isPlain(_ id: String) -> Bool {
        (1...80).contains(id.utf8.count) && id.unicodeScalars.allSatisfy {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-")
        }
    }

    public var title: String {
        switch kind {
        case .approval: return String(localized: "Kip would like your OK")
        case .question: return String(localized: "Kip has a question")
        case .finished: return String(localized: "Kip is done")
        case .failed: return String(localized: "Kip couldn\u{2019}t finish")
        }
    }

    public var body: String {
        switch kind {
        case .approval: return String(localized: "Open Kip to see what it\u{2019}s for.")
        case .question: return String(localized: "Open Kip to answer.")
        case .finished: return String(localized: "Open Kip to see how it went.")
        case .failed: return String(localized: "Open Kip to see what happened.")
        }
    }

    /// The conversation an event has news in, so a device showing it can say it's been seen.
    public static func conversation(withNewsIn event: AgentEvent) -> String? {
        switch event {
        case .approval(let approval) where approval.isPending: return approval.conv
        case .run(let run) where Notice(run) != nil: return run.conv
        default: return nil
        }
    }
}

/// Takes a notice to your other devices, and back. The app's goes through your own iCloud.
@MainActor
public protocol NoticeCarrier: AnyObject {
    /// Returns once it's on its way. Sending one that was already sent is fine.
    func send(_ notice: Notice) async throws
    /// Takes it off the devices that still show it. One that's already gone is fine.
    func takeBack(_ notice: Notice) async throws
}

/// On the Mac: decides what your other devices hear about, and when that's over.
///
/// It waits a few seconds first. A device that shows the conversation says so in that time
/// (`seen`), and then nothing rings. Each request and each finished run is told at most once,
/// also after Kip or the Mac restarts.
@MainActor
public final class NoticeDesk {
    /// How long a device that's showing the conversation has to say so.
    public static let grace: Duration = .seconds(4)
    /// When iCloud can't be reached: tried again after each of these.
    static let retries: [Duration] = [.seconds(5), .seconds(30), .seconds(120)]
    /// After this long nobody needs it any more, on a lock screen or in iCloud.
    static let kept: TimeInterval = 2 * 24 * 60 * 60

    private static let log = Logger(subsystem: "com.toddw.Kip", category: "notices")
    private static let key = "notices.sent"

    struct Entry: Codable, Equatable {
        enum State: String, Codable {
            /// In iCloud, and on your devices.
            case sent
            /// In iCloud, and to be taken back.
            case leaving
            /// Over: seen, answered or taken back. Never told again.
            case over
        }
        var state: State
        var date: Date
    }

    private let carrier: any NoticeCarrier
    private let defaults: UserDefaults
    private let now: () -> Date
    private let wait: @Sendable (Duration) async throws -> Void
    /// By the notice's name. Kept, so a restart doesn't tell you twice.
    private(set) var entries: [String: Entry] {
        didSet { save() }
    }
    /// Waiting to be sent, or for another try.
    private var waiting: [String: Task<Void, Never>] = [:]
    /// On its way to iCloud right now, where stopping halfway would leave it unclear.
    private var sending: Set<String> = []

    public init(carrier: any NoticeCarrier, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init,
                wait: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.carrier = carrier
        self.defaults = defaults
        self.now = now
        self.wait = wait
        entries = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(entries), forKey: Self.key)
    }

    // MARK: What happens in Kip

    public func hear(_ event: AgentEvent) {
        switch event {
        case .run(let run):
            if let notice = Notice(run) {
                tell(notice)
            } else if run.isRunning {
                // You asked for something more, or a queued message is next: what ended before
                // it is no news by now.
                settle { $0.conv == run.conv && !$0.needsAnswer }
            }
        case .approval(let approval):
            if approval.isPending {
                if let notice = Notice(approval) { tell(notice) }
            } else {
                // Answered on any device, or out of time.
                settle { $0.needsAnswer && $0.about == approval.id }
            }
        case .seen(let conv), .conversationDeleted(let conv):
            settle { $0.conv == conv }
        default:
            break
        }
    }

    /// Everything that waits for you now, read again after Kip was out of touch with the agent.
    public func reread(_ approvals: [Approval]) {
        tidy()
        let pending = approvals.filter(\.isPending)
        let ids = Set(pending.map(\.id))
        settle { $0.needsAnswer && !ids.contains($0.about) }
        for approval in pending {
            if let notice = Notice(approval) { tell(notice) }
        }
    }

    /// Takes back what should have gone and couldn't, and what's too old to matter.
    public func tidy() {
        let old = now().addingTimeInterval(-Self.kept)
        for (name, entry) in entries where !sending.contains(name) {
            switch entry.state {
            case .over where entry.date < old: entries[name] = nil
            case .sent where entry.date < old: leave(name)
            case .leaving: leave(name)
            default: break
            }
        }
    }

    // MARK: Telling, and taking back

    private func tell(_ notice: Notice) {
        let name = notice.name
        guard entries[name] == nil, waiting[name] == nil, !sending.contains(name) else { return }
        // The same request, first heard of without its conversation, or the other way round.
        if notice.needsAnswer, isTold(about: notice.about) { return }
        waiting[name] = Task { [weak self, wait] in
            for pause in [Self.grace] + Self.retries {
                do { try await wait(pause) } catch { return }
                guard let self, !Task.isCancelled else { return }
                if await self.send(notice) { return }
            }
            // Never sent, so there's nothing to take back.
            self?.waiting[name] = nil
        }
    }

    private func isTold(about id: String) -> Bool {
        (Array(entries.keys) + Array(waiting.keys) + Array(sending)).contains {
            guard let known = Notice(name: $0) else { return false }
            return known.needsAnswer && known.about == id
        }
    }

    /// True when it needs no other try.
    private func send(_ notice: Notice) async -> Bool {
        let name = notice.name
        sending.insert(name)
        do {
            try await carrier.send(notice)
        } catch {
            sending.remove(name)
            Self.log.error("Couldn't send a notice: \(String(describing: error), privacy: .public)")
            // Settled meanwhile: it never went.
            guard entries[name] == nil else {
                waiting[name] = nil
                entries[name]?.state = .over
                return true
            }
            return false
        }
        sending.remove(name)
        waiting[name] = nil
        if entries[name] == nil {
            entries[name] = Entry(state: .sent, date: now())
            Self.log.info("Sent a notice: \(notice.kind.rawValue, privacy: .public)")
        } else {
            // Settled while it was on its way.
            leave(name)
        }
        return true
    }

    private func settle(_ isOver: (Notice) -> Bool) {
        for name in Set(entries.keys).union(waiting.keys).union(sending) {
            guard let notice = Notice(name: name), isOver(notice) else { continue }
            if sending.contains(name) {
                // `send` sees this when it's through, and takes it back.
                if entries[name] == nil { entries[name] = Entry(state: .leaving, date: now()) }
            } else if let task = waiting.removeValue(forKey: name) {
                task.cancel()
                entries[name] = Entry(state: .over, date: now())
            } else if entries[name]?.state == .sent {
                leave(name)
            }
        }
    }

    private func leave(_ name: String) {
        guard let notice = Notice(name: name) else {
            entries[name] = nil
            return
        }
        entries[name] = Entry(state: .leaving, date: entries[name]?.date ?? now())
        Task { [weak self, carrier] in
            do {
                try await carrier.takeBack(notice)
                self?.entries[name]?.state = .over
            } catch {
                // It stays `leaving`, and goes with the next `tidy`.
                Self.log.error("Couldn't take back a notice: \(String(describing: error), privacy: .public)")
            }
        }
    }
}

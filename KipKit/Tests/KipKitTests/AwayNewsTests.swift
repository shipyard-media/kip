import XCTest
@testable import KipKit

/// "While you were away" (kip#160).
@MainActor
final class AwayNewsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }

    private func news(_ conversations: [ConversationSummary], approvals: [Approval] = [], scheduled: [ScheduledItem] = [],
                      working: Set<String> = [], open: String? = nil) -> AwayNews? {
        AwayNews(since: ago(4), conversations: conversations, approvals: approvals, scheduled: scheduled,
                 working: working, open: open) { "Chat \($0)" }
    }

    func testNothingNewIsNoCard() {
        XCTAssertNil(news([ConversationSummary(id: "a", title: nil, updated: ago(5))]))
        XCTAssertNil(news([ConversationSummary(id: "a", title: nil, updated: ago(1))], working: ["a"]))
        XCTAssertNil(news([ConversationSummary(id: "a", title: nil, updated: ago(1))], open: "a"))
        XCTAssertNil(news([ConversationSummary(id: "a", title: nil, lastState: "cancelled", updated: ago(1))]))
    }

    func testWhatNeedsYouComesFirst() {
        let reminder = ScheduledItem(id: "sch", conv: "d", kind: .reminder, text: "Stretch", state: .done, lastFired: ago(0.5), rang: ago(0.5))
        let found = news([
            ConversationSummary(id: "a", title: nil, lastState: "success", updated: ago(1)),
            ConversationSummary(id: "b", title: nil, lastState: "error", updated: ago(2)),
            ConversationSummary(id: "c", title: nil, updated: ago(3)),
        ], approvals: [Approval(id: "tc", kind: .tool, title: "Send an email", conv: "c")], scheduled: [reminder])
        XCTAssertEqual(found?.rows.map(\.kind), [.needsYou, .unfinished, .finished, .reminder])
        XCTAssertEqual(found?.rows.map(\.conv), ["c", "b", "a", "d"], "each conversation once")
        XCTAssertEqual(found?.rows.first?.ask, "Send an email")
    }

    func testAReminderDoneElsewhereIsNoNews() {
        let done = ScheduledItem(id: "sch", conv: "d", kind: .reminder, text: "Stretch", state: .done, lastFired: ago(1), checked: ago(0.5))
        XCTAssertNil(news([], scheduled: [done]))
    }

    func testFiveRowsThenHowManyMore() throws {
        func many(_ count: Int) throws -> AwayNews {
            try XCTUnwrap(news((0..<count).map { ConversationSummary(id: "c\($0)", title: nil, updated: ago(Double($0) / 10)) }))
        }
        XCTAssertEqual(try many(7).page(all: false).rows.count, 5)
        XCTAssertEqual(try many(7).page(all: false).more, 2)
        XCTAssertEqual(try many(6).page(all: false).more, 0, "one more is shown, not counted")
        XCTAssertEqual(try many(7).page(all: true).rows.count, 7)
    }

    func testTheHeadingSaysSinceWhen() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let locale = Locale(identifier: "en_US")
        let noon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12))!
        func moment(_ hours: Double) -> String {
            AwayNews.moment(noon.addingTimeInterval(-hours * 3600), now: noon, calendar: calendar, locale: locale)
                .replacingOccurrences(of: "\u{202F}", with: " ")
        }
        XCTAssertEqual(moment(3), "9:00 AM")
        XCTAssertEqual(moment(15), "yesterday at 9:00 PM")
        XCTAssertEqual(moment(72), "Saturday")
        XCTAssertEqual(moment(24 * 10), "December 12")
    }

    private func watch(lastLooked: Date?) -> AwayWatch {
        let name = "AwayNewsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        if let lastLooked { defaults.set(lastLooked, forKey: "lastLooked") }
        return AwayWatch(defaults: defaults)
    }

    func testTheCardIsDueAfterTwoHoursAndNotTheFirstTime() async {
        let first = watch(lastLooked: nil)
        await first.returned(at: now)
        XCTAssertNil(first.since)
        let soon = watch(lastLooked: ago(1))
        await soon.returned(at: now)
        XCTAssertNil(soon.since)
        let later = watch(lastLooked: ago(3))
        await later.returned(at: now)
        XCTAssertEqual(later.since, ago(3))
    }

    func testWhatYouReadOnYourPhoneIsNoNewsOnYourMac() async {
        let mac = watch(lastLooked: ago(9))
        await mac.returned(at: now) { self.ago(1) }
        XCTAssertNil(mac.since)
        let other = watch(lastLooked: ago(9))
        await other.returned(at: now) { self.ago(5) }
        XCTAssertEqual(other.since, ago(5))
    }

    func testItWaitsUntilYouOpenSomethingOrCloseIt() async {
        let watch = watch(lastLooked: ago(9))
        var told = 0
        watch.onLooked = { told += 1 }
        await watch.returned(at: ago(3))
        watch.left(at: ago(2.9))
        await watch.returned(at: now)
        XCTAssertEqual(watch.since, ago(9), "leaving without looking keeps it")
        XCTAssertEqual(told, 0)
        watch.seen(at: now)
        XCTAssertNil(watch.since)
        XCTAssertEqual(told, 1)
        await watch.returned(at: now.addingTimeInterval(60))
        XCTAssertNil(watch.since, "the same things don't come back")
    }
}

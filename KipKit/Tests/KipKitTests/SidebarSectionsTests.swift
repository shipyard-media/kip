import XCTest
@testable import KipKit

final class SidebarSectionsTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    /// Tuesday, 22 December 2026, 3:43 PM in Los Angeles.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 15, minute: 43))!
    }

    private func chat(_ id: String, _ title: String? = nil, day: Int = 22, hour: Int = 12, renamed: Bool = false) -> ConversationSummary {
        ConversationSummary(id: id, title: title ?? id, renamed: renamed,
                            updated: calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)))
    }

    private func sections(_ conversations: [ConversationSummary], needsYou: Set<String> = [],
                          working: Set<String> = [], pinned: [String] = []) -> [SidebarSection] {
        SidebarSection.sections(of: conversations, needsYou: needsYou, working: working, pinned: pinned,
                                now: now, calendar: calendar)
    }

    private func ids(_ section: SidebarSection?) -> [String] {
        section?.entries.flatMap(\.conversations).map(\.id) ?? []
    }

    func testGroupsByDayNewestFirst() {
        let result = sections([
            chat("old", day: 1), chat("noon", hour: 12), chat("week", day: 15), chat("one", hour: 13),
            chat("yesterday", day: 21, hour: 23), chat("sunday", day: 20),
        ])
        XCTAssertEqual(result.map(\.kind), [.today, .yesterday, .previousWeek, .earlier])
        XCTAssertEqual(result.map(ids), [["one", "noon"], ["yesterday"], ["sunday", "week"], ["old"]])
    }

    func testOnlyYesterdaysHeadingReplacesTheDateOnItsRows() {
        XCTAssertEqual(SidebarSection.Kind.allCases.filter(\.saysTheDay), [.yesterday])
    }

    func testDaysFollowTheCalendarNotTwentyFourHours() {
        // 11 PM yesterday is under 17 hours ago, and still yesterday.
        XCTAssertEqual(sections([chat("late", day: 21, hour: 23)]).map(\.kind), [.yesterday])
        XCTAssertEqual(sections([chat("midnight", day: 22, hour: 0)]).map(\.kind), [.today])
    }

    func testNoDateIsEarlierAndAheadOfTheClockIsToday() {
        let undated = ConversationSummary(id: "undated", title: "undated")
        XCTAssertEqual(sections([undated]).map(\.kind), [.earlier])
        XCTAssertEqual(sections([chat("ahead", day: 23, hour: 1)]).map(\.kind), [.today])
    }

    func testEachConversationIsInOneSection() {
        let result = sections([chat("a"), chat("b"), chat("c"), chat("d")],
                              needsYou: ["a", "c"], working: ["a", "b", "c"], pinned: ["c", "b"])
        XCTAssertEqual(result.map(\.kind), [.needsYou, .pinned, .today])
        XCTAssertEqual(result.map(ids), [["a", "c"], ["b"], ["d"]])
    }

    func testWorkingComesBeforePinnedAndDays() {
        let result = sections([chat("a"), chat("b"), chat("c")], working: ["b"], pinned: ["c"])
        XCTAssertEqual(result.map(\.kind), [.working, .pinned, .today])
    }

    /// The Mac's list: a new chat is under Today from its first message on, and a pinned one stays
    /// where it is, so the same sections are there before, during and after a reply (kip#170).
    func testWithoutGatheringAConversationKeepsItsPlaceWhileKipWorks() {
        let all = [chat("new", hour: 15), chat("noon", hour: 12), chat("pin", day: 21), chat("old", day: 21)]
        func list(working: Set<String>) -> [SidebarSection] {
            SidebarSection.sections(of: all, working: working, gathersWorking: false, pinned: ["pin"],
                                    now: now, calendar: calendar)
        }
        let quiet = list(working: [])
        XCTAssertEqual(quiet.map(\.kind), [.pinned, .today, .yesterday])
        XCTAssertEqual(quiet.map(ids), [["pin"], ["new", "noon"], ["old"]])
        XCTAssertEqual(list(working: ["new"]), quiet)
        XCTAssertEqual(list(working: ["pin"]).map(ids), quiet.map(ids))
    }

    /// While it's being answered, the agent's list can have no date for a new chat, or the day
    /// you last used an old one.
    func testWithoutGatheringOneKipWorksInIsUnderToday() {
        let undated = ConversationSummary(id: "new", title: "new")
        let result = SidebarSection.sections(of: [chat("noon"), undated, chat("old", day: 2)], working: ["new", "old"],
                                             gathersWorking: false, now: now, calendar: calendar)
        XCTAssertEqual(result.map(\.kind), [.today])
        XCTAssertEqual(result.map(ids), [["new", "old", "noon"]])
    }

    func testWithoutGatheringOneThatNeedsYouStillComesFirst() {
        let result = SidebarSection.sections(of: [chat("a"), chat("b")], needsYou: ["b"], working: ["a", "b"],
                                             gathersWorking: false, now: now, calendar: calendar)
        XCTAssertEqual(result.map(\.kind), [.needsYou, .today])
        XCTAssertEqual(result.map(ids), [["b"], ["a"]])
    }

    func testPinnedKeepYourOrder() {
        let result = sections([chat("new", hour: 15), chat("mid", hour: 14), chat("old", day: 2)], pinned: ["old", "gone", "new"])
        XCTAssertEqual(ids(result.first), ["old", "new"])
    }

    func testSameNamesFoldWhereTheNewestIs() {
        let result = sections([
            chat("h1", "Hello, is this thing on?", hour: 9), chat("sky", hour: 10),
            chat("h2", "hello, is this thing on? ", hour: 11), chat("page", hour: 12),
        ])
        XCTAssertEqual(result.count, 1)
        let entries = result[0].entries
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0].id, "page")
        guard case .stack(_, let title, let same) = entries[1] else { return XCTFail("Not folded") }
        XCTAssertEqual(title, "hello, is this thing on?")
        XCTAssertEqual(same.map(\.id), ["h2", "h1"])
        XCTAssertEqual(entries[2].id, "sky")
    }

    func testNamesDontFoldAcrossDaysOrWhenYouNamedThem() {
        let days = sections([chat("a", "Hi"), chat("b", "Hi", day: 21)])
        XCTAssertEqual(days.map(ids), [["a"], ["b"]])
        let named = sections([chat("a", "Hi", hour: 9), chat("b", "Hi", hour: 10, renamed: true)])
        XCTAssertEqual(named[0].entries.map(\.id), ["b", "a"])
    }

    func testUnnamedConversationsDontFold() {
        let blank = [ConversationSummary(id: "a", title: nil, updated: now), ConversationSummary(id: "b", title: " ", updated: now),
                     ConversationSummary(id: "c", title: nil, updated: now)]
        XCTAssertEqual(sections(blank)[0].entries.map(\.id), ["a", "b", "c"])
    }

    func testStacksOfTheSameNameOnTwoDaysHaveTheirOwnIDs() {
        let result = sections([chat("a", "Hi"), chat("b", "Hi"), chat("c", "Hi", day: 21), chat("d", "Hi", day: 21)])
        let stacks = result.flatMap(\.entries).map(\.id)
        XCTAssertEqual(stacks.count, 2)
        XCTAssertEqual(Set(stacks).count, 2)
    }

    func testEmpty() {
        XCTAssertEqual(sections([]), [])
    }
}

final class PinnedConversationsTests: XCTestCase {
    func testRoundTripDropsRepeatsAndBlanks() {
        let pins = PinnedConversations(rawValue: "a\n\nb\na")
        XCTAssertEqual(pins.ids, ["a", "b"])
        XCTAssertEqual(PinnedConversations(rawValue: pins.rawValue), pins)
        XCTAssertEqual(PinnedConversations(rawValue: "").ids, [])
    }

    func testToggle() {
        var pins = PinnedConversations()
        pins.toggle("a")
        pins.toggle("b")
        XCTAssertEqual(pins.ids, ["a", "b"])
        XCTAssertTrue(pins.contains("a"))
        pins.toggle("a")
        XCTAssertEqual(pins.ids, ["b"])
    }

    func testMoveMatchesOnMove() {
        var pins = PinnedConversations(ids: ["a", "b", "c"])
        pins.move(shown: ["a", "b", "c"], fromOffsets: IndexSet(integer: 0), toOffset: 3)
        XCTAssertEqual(pins.ids, ["b", "c", "a"])
        pins.move(shown: ["b", "c", "a"], fromOffsets: IndexSet(integer: 2), toOffset: 1)
        XCTAssertEqual(pins.ids, ["b", "a", "c"])
    }

    func testMoveKeepsPinsThatArentShown() {
        var pins = PinnedConversations(ids: ["a", "away", "b"])
        pins.move(shown: ["a", "b"], fromOffsets: IndexSet(integer: 1), toOffset: 0)
        XCTAssertEqual(pins.ids, ["b", "a", "away"])
        pins.move(shown: ["b", "a"], fromOffsets: IndexSet(integer: 5), toOffset: 0)
        XCTAssertEqual(pins.ids, ["b", "a", "away"])
    }
}

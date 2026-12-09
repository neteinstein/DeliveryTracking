import XCTest
@testable import DeliveryHubCore

final class DeliveryPlannerTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Lisbon")!
        return calendar
    }()
    private let today = DayStamp(year: 2026, month: 12, day: 9)

    private func delivery(_ title: String, _ from: Int? = nil, _ to: Int? = nil, delivered: Date? = nil,
                          status: TrackingStatus? = nil) -> Delivery {
        let expected = from.map { ExpectedDate(from: today.adding(days: $0, calendar: calendar),
                                               to: today.adding(days: to ?? $0, calendar: calendar)) }
        return Delivery(title: title, expected: expected, deliveredAt: delivered,
                        createdAt: Date(timeIntervalSince1970: 0),
                        tracking: status.map { TrackingRecord(status: $0) })
    }

    private func section(_ delivery: Delivery) -> DeliverySection {
        DeliveryPlanner.section(for: delivery, today: today, calendar: calendar)
    }

    // MARK: - DayStamp

    func testDayStampReadsAndWritesItsText() {
        XCTAssertEqual(DayStamp("2026-12-09"), today)
        XCTAssertEqual(today.description, "2026-12-09")
        XCTAssertEqual(DayStamp(year: 987, month: 1, day: 2).description, "0987-01-02")
        XCTAssertNil(DayStamp("2026-13-01"))
        XCTAssertNil(DayStamp("2026-12"))
        XCTAssertNil(DayStamp("yesterday"))
    }

    func testDayStampOrdersAndRollsOver() {
        XCTAssertLessThan(DayStamp(year: 2026, month: 12, day: 31), DayStamp(year: 2027, month: 1, day: 1))
        XCTAssertEqual(DayStamp(year: 2026, month: 12, day: 31).adding(days: 1, calendar: calendar), DayStamp(year: 2027, month: 1, day: 1))
        XCTAssertEqual(DayStamp(year: 2027, month: 3, day: 1).adding(days: -1, calendar: calendar), DayStamp(year: 2027, month: 2, day: 28))
        XCTAssertEqual(today.days(until: DayStamp(year: 2026, month: 12, day: 16), calendar: calendar), 7)
        XCTAssertEqual(today.days(until: DayStamp(year: 2026, month: 12, day: 2), calendar: calendar), -7)
    }

    func testDayStampCountsDaysAcrossAClockChange() {
        // Clocks go forward in Lisbon on 28 March 2027.
        let before = DayStamp(year: 2027, month: 3, day: 27)
        XCTAssertEqual(before.adding(days: 2, calendar: calendar), DayStamp(year: 2027, month: 3, day: 29))
        XCTAssertEqual(before.days(until: DayStamp(year: 2027, month: 3, day: 29), calendar: calendar), 2)
    }

    func testDayStampIsSavedAsText() throws {
        let data = try JSONEncoder().encode([today])
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"["2026-12-09"]"#)
        XCTAssertEqual(try JSONDecoder().decode([DayStamp].self, from: data), [today])
        XCTAssertThrowsError(try JSONDecoder().decode([DayStamp].self, from: Data(#"["soon"]"#.utf8)))
    }

    // MARK: - Sections

    func testSectionsByExpectedDay() {
        XCTAssertEqual(section(delivery("a", -1)), .overdue)
        XCTAssertEqual(section(delivery("a", 0)), .today)
        XCTAssertEqual(section(delivery("a", 1)), .tomorrow)
        XCTAssertEqual(section(delivery("a", 2)), .thisWeek)
        XCTAssertEqual(section(delivery("a", 7)), .thisWeek)
        XCTAssertEqual(section(delivery("a", 8)), .later)
        XCTAssertEqual(section(delivery("a")), .noDate)
    }

    func testARangeIsTodayWhileTodayIsInsideItAndOverdueAfterItsLastDay() {
        XCTAssertEqual(section(delivery("a", -2, 3)), .today)
        XCTAssertEqual(section(delivery("a", -5, -1)), .overdue)
        XCTAssertEqual(section(delivery("a", -5, 0)), .today)
        XCTAssertEqual(section(delivery("a", 1, 9)), .tomorrow)
        XCTAssertEqual(section(delivery("a", 3, 20)), .thisWeek)
    }

    func testDeliveredAndImminentOnesIgnoreTheDate() {
        XCTAssertEqual(section(delivery("a", -3, delivered: Date())), .delivered)
        XCTAssertEqual(section(delivery("a", 5, status: .outForDelivery)), .today)
        XCTAssertEqual(section(delivery("a", status: .readyForPickup)), .today)
        XCTAssertEqual(section(delivery("a", -3, status: .inTransit)), .overdue)
        XCTAssertEqual(section(delivery("a", 5, delivered: Date(), status: .outForDelivery)), .delivered)
    }

    func testGroupsAreInOrderSortedAndWithoutEmptySections() {
        let old = Date(timeIntervalSince1970: 1_000)
        let new = Date(timeIntervalSince1970: 2_000)
        let groups = DeliveryPlanner.groups([
            delivery("later b", 12), delivery("zebra", 0), delivery("apple", 0), delivery("no date"),
            delivery("first delivered", delivered: old), delivery("last delivered", delivered: new),
            delivery("range", 3, 6), delivery("day", 3), delivery("later a", 10),
        ], today: today, calendar: calendar)
        XCTAssertEqual(groups.map(\.section), [.today, .thisWeek, .later, .noDate, .delivered])
        XCTAssertEqual(groups[0].deliveries.map(\.title), ["apple", "zebra"])
        XCTAssertEqual(groups[1].deliveries.map(\.title), ["day", "range"])
        XCTAssertEqual(groups[2].deliveries.map(\.title), ["later a", "later b"])
        XCTAssertEqual(groups[4].deliveries.map(\.title), ["last delivered", "first delivered"])
    }

    func testUpcomingLeavesOutDeliveredAndPutsUndatedLast() {
        let upcoming = DeliveryPlanner.upcoming([delivery("none"), delivery("soon", 1), delivery("done", 0, delivered: Date()), delivery("late", -2)])
        XCTAssertEqual(upcoming.map(\.title), ["late", "soon", "none"])
    }

    func testSummaryCountsWhatTheMenuBarShows() {
        let summary = DeliveryPlanner.summary([
            delivery("overdue", -1), delivery("today", 0), delivery("out", 4, status: .outForDelivery),
            delivery("later", 5), delivery("none"), delivery("done", 0, delivered: Date()),
        ], today: today, calendar: calendar)
        XCTAssertEqual(summary.active, 5)
        XCTAssertEqual(summary.today, 2)
        XCTAssertEqual(summary.overdue, 1)
        XCTAssertEqual(summary.next, today)
        XCTAssertTrue(summary.needsAttention)

        let quiet = DeliveryPlanner.summary([delivery("later", 5), delivery("range", -1, 3)], today: today, calendar: calendar)
        XCTAssertEqual(quiet.next, today, "a range that started counts from today")
        XCTAssertFalse(quiet.needsAttention)
        XCTAssertTrue(DeliveryPlanner.summary([delivery("x", 5, status: .exception)], today: today, calendar: calendar).needsAttention)
        XCTAssertEqual(DeliveryPlanner.summary([], today: today, calendar: calendar), DeliveryPlanner.Summary())
    }

    // MARK: - Retention

    func testRetentionDropsOnlyDeliveriesThatArrivedLongAgo() {
        let now = Date(timeIntervalSince1970: 100 * 86_400)
        let items = [
            delivery("on its way", -40),
            delivery("yesterday", delivered: now.addingTimeInterval(-86_400)),
            delivery("last month", delivered: now.addingTimeInterval(-30 * 86_400)),
        ]
        XCTAssertEqual(Retention.prune(items, now: now, keepDays: 14).map(\.title), ["on its way", "yesterday"])
        XCTAssertEqual(Retention.prune(items, now: now, keepDays: nil).count, 3)
        XCTAssertEqual(Retention.prune(items, now: now, keepDays: 0).map(\.title), ["on its way"])
    }

    // MARK: - Texts

    func testExpectedDateTexts() {
        let locale = Locale(identifier: "en_GB")
        let day = ExpectedDate(today)
        XCTAssertEqual(DeliveryFormatting.text(for: day, calendar: calendar, locale: locale), "9 Dec")
        let range = ExpectedDate(from: today, to: today.adding(days: 3, calendar: calendar))
        XCTAssertEqual(DeliveryFormatting.text(for: range, calendar: calendar, locale: locale), "9–12 Dec")
        let across = ExpectedDate(from: DayStamp(year: 2026, month: 12, day: 28), to: DayStamp(year: 2027, month: 1, day: 3))
        XCTAssertEqual(DeliveryFormatting.text(for: across, calendar: calendar, locale: locale), "28 Dec – 3 Jan")
    }

    func testExpectedDateKeepsItsDaysInOrder() {
        let range = ExpectedDate(from: today.adding(days: 3, calendar: calendar), to: today)
        XCTAssertEqual(range.from, today)
        XCTAssertTrue(range.isRange)
        XCTAssertFalse(ExpectedDate(today).isRange)
    }

    func testAgoAndRedaction() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(DeliveryFormatting.ago(now.addingTimeInterval(-30), now: now), "just now")
        XCTAssertEqual(DeliveryFormatting.ago(now.addingTimeInterval(-12 * 60), now: now), "12 min ago")
        XCTAssertEqual(DeliveryFormatting.ago(now.addingTimeInterval(-3 * 3600), now: now), "3 h ago")
        XCTAssertEqual(DeliveryFormatting.ago(now.addingTimeInterval(-86_400), now: now), "yesterday")
        XCTAssertEqual(DeliveryFormatting.ago(now.addingTimeInterval(-2 * 86_400), now: now), "2 days ago")
        XCTAssertEqual(DeliveryFormatting.redacted("DA123456785PT"), "DA…5PT")
        XCTAssertEqual(DeliveryFormatting.redacted("1234"), "…")
    }

    func testDisplayTitleFallsBackToShopThenNumber() {
        XCTAssertEqual(Delivery(title: " Keyboard ").displayTitle(originName: "Amazon"), "Keyboard")
        XCTAssertEqual(Delivery(title: "").displayTitle(originName: "Amazon"), "Amazon order")
        XCTAssertEqual(Delivery(title: "", trackingNumber: "ABC123").displayTitle(originName: nil), "ABC123")
        XCTAssertEqual(Delivery(title: " ").displayTitle(originName: nil), "Delivery")
    }
}

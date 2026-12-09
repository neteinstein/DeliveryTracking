import XCTest
@testable import DeliveryHubCore

final class DeliveryFileTests: XCTestCase {
    private func sample() -> DeliveryLibrary {
        let delivery = Delivery(
            id: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!, title: "Mechanical keyboard",
            originID: "amazon", carrierID: "ctt-expresso",
            expected: ExpectedDate(from: DayStamp(year: 2026, month: 12, day: 9), to: DayStamp(year: 2026, month: 12, day: 11)),
            trackingNumber: "DA123456785PT", pickupCode: "4821", postcode: "1000-205", notes: "Locker Colombo",
            createdAt: Date(timeIntervalSince1970: 1_780_000_000),
            tracking: TrackingRecord(providerID: "17track", registeredNumber: "DA123456785PT", registeredCarrier: 16101,
                                     registeredAt: Date(timeIntervalSince1970: 1_780_000_100), status: .outForDelivery,
                                     detail: "Out for delivery", location: "Lisboa",
                                     events: [TrackingEvent(time: Date(timeIntervalSince1970: 1_780_000_200), text: "Out for delivery", location: "Lisboa")],
                                     estimatedFrom: DayStamp(year: 2026, month: 12, day: 9)))
        return DeliveryLibrary(deliveries: [delivery], customCarriers: [Carrier.custom(name: "Local Courier")],
                               customOrigins: [Origin.custom(name: "Corner Shop")])
    }

    func testRoundTrip() throws {
        let library = sample()
        let data = try DeliveryFile.encode(library)
        XCTAssertEqual(try DeliveryFile.decode(data), library)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains(#""schemaVersion" : 1"#))
        XCTAssertTrue(text.contains(#""from" : "2026-12-09""#), "days are saved as text")
    }

    func testMissingKeysTakeTheirDefaults() throws {
        let json = #"{"deliveries":[{"id":"11111111-2222-3333-4444-555555555555","title":"Phone case"}]}"#
        let library = try DeliveryFile.decode(Data(json.utf8))
        XCTAssertEqual(library.schemaVersion, 1)
        XCTAssertEqual(library.customCarriers, [])
        let delivery = try XCTUnwrap(library.deliveries.first)
        XCTAssertEqual(delivery.title, "Phone case")
        XCTAssertTrue(delivery.autoTrack)
        XCTAssertNil(delivery.expected)
        XCTAssertFalse(delivery.isDelivered)
        XCTAssertEqual(delivery.status, .unknown)
    }

    func testUnknownValuesFromALaterVersionDoNotBreakTheFile() throws {
        let json = """
            {"schemaVersion":1,"somethingNew":true,"deliveries":[{"title":"Lamp","color":"red",
             "tracking":{"status":"teleported","problem":"mystery","events":[]}}]}
            """
        let delivery = try XCTUnwrap(try DeliveryFile.decode(Data(json.utf8)).deliveries.first)
        XCTAssertEqual(delivery.tracking?.status, .unknown)
        XCTAssertEqual(delivery.tracking?.problem, .rejected)
    }

    func testAFileFromANewerVersionIsNotRead() {
        XCTAssertThrowsError(try DeliveryFile.decode(Data(#"{"schemaVersion":2,"deliveries":"reshaped"}"#.utf8))) { error in
            XCTAssertEqual(error as? DeliveryFile.ReadError, .newerVersion(2))
        }
    }

    func testCorruptDataIsReported() {
        for text in ["", "not json", "[1,2,3]", #"{"deliveries":"oops"}"#] {
            XCTAssertThrowsError(try DeliveryFile.decode(Data(text.utf8)), text) { error in
                XCTAssertEqual(error as? DeliveryFile.ReadError, .corrupt)
            }
        }
    }

    func testWritesAPrivateFileAndReadsItBack() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("deliveryhub-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("nested/deliveries.json")
        XCTAssertEqual(try DeliveryFile.read(from: url), DeliveryLibrary(), "no file yet reads as empty")
        // One sample for both: each call gives the user's own carrier and shop new ids.
        let library = sample()
        try DeliveryFile.write(library, to: url)
        XCTAssertEqual(try DeliveryFile.read(from: url), library)
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        // Saving again replaces it.
        try DeliveryFile.write(DeliveryLibrary(), to: url)
        XCTAssertEqual(try DeliveryFile.read(from: url), DeliveryLibrary())
    }

    // MARK: - Reminders

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Lisbon")!
        return calendar
    }()

    private func time(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func plan(_ deliveries: [Delivery], now: Date, options: NotificationPlanner.Options = .init()) -> [NotificationPlanner.Planned] {
        NotificationPlanner.plan(deliveries, now: now, options: options, calendar: calendar,
                                 title: { $0.title }, detail: { $0.originID })
    }

    func testRemindersForTheMorningItIsExpectedAndTheMorningAfter() {
        let delivery = Delivery(title: "Keyboard", originID: "Amazon", expected: ExpectedDate(DayStamp(year: 2026, month: 12, day: 11)))
        let planned = plan([delivery], now: time(9, 12))
        XCTAssertEqual(planned.map(\.fireAt), [time(11, 8, 30), time(12, 10)])
        XCTAssertEqual(planned.map(\.body), ["Expected today · Amazon", "Hasn't arrived yet · Amazon"])
        XCTAssertEqual(planned.map(\.title), ["Keyboard", "Keyboard"])
        XCTAssertEqual(planned.map(\.id), ["delivery.\(delivery.id.uuidString).arriving", "delivery.\(delivery.id.uuidString).overdue"])
    }

    func testARangeRemindsOnItsFirstDayAndIsOverdueAfterItsLast() {
        let delivery = Delivery(title: "Lamp", expected: ExpectedDate(from: DayStamp(year: 2026, month: 12, day: 11),
                                                                     to: DayStamp(year: 2026, month: 12, day: 14)))
        let planned = plan([delivery], now: time(9, 12))
        XCTAssertEqual(planned.map(\.fireAt), [time(11, 8, 30), time(15, 10)])
        XCTAssertEqual(planned.first?.body, "Expected from today")
    }

    func testNoRemindersForThePastTheDeliveredOrTheUndated() {
        let day = ExpectedDate(DayStamp(year: 2026, month: 12, day: 9))
        XCTAssertEqual(plan([Delivery(title: "Today", expected: day)], now: time(9, 12)).map(\.fireAt), [time(10, 10)],
                       "this morning's has passed")
        XCTAssertEqual(plan([Delivery(title: "Done", expected: day, deliveredAt: time(9, 9))], now: time(8, 0)), [])
        XCTAssertEqual(plan([Delivery(title: "Some day")], now: time(8, 0)), [])
    }

    func testOptionsSwitchRemindersOffAndMoveTheMorning() {
        let delivery = Delivery(title: "Keyboard", expected: ExpectedDate(DayStamp(year: 2026, month: 12, day: 11)))
        XCTAssertEqual(plan([delivery], now: time(9, 12), options: .init(arrivingToday: false)).map(\.fireAt), [time(12, 10)])
        XCTAssertEqual(plan([delivery], now: time(9, 12), options: .init(overdue: false)).map(\.fireAt), [time(11, 8, 30)])
        XCTAssertEqual(plan([delivery], now: time(9, 12), options: .init(morningHour: 7, morningMinute: 0)).first?.fireAt, time(11, 7))
    }

    func testOnlyTheSoonestRemindersAreKept() {
        let deliveries = (0..<50).map { index in
            Delivery(title: "Parcel \(index)", expected: ExpectedDate(DayStamp(year: 2027, month: 1, day: 1 + index % 28)))
        }
        let planned = plan(deliveries, now: time(9, 12))
        XCTAssertEqual(planned.count, NotificationPlanner.limit)
        XCTAssertEqual(planned.map(\.fireAt), planned.map(\.fireAt).sorted())
    }
}

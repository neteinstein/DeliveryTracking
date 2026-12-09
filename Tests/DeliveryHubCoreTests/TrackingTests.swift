import XCTest
@testable import DeliveryHubCore

/// Replies as 17TRACK's API document (v2.4) shows them, cut down to the fields the app reads.
private enum Fixtures {
    static let registered = """
        {"code":0,"data":{"accepted":[{"origin":1,"number":"RR123456785PT","carrier":16101,"email":null,"lang":null},
          {"origin":3,"number":"LP00123456789012","carrier":190271}],
         "rejected":[{"number":"1234","carrier":0,"error":{"code":-18010012,"message":"The format of '1234' is invalid."}},
          {"number":"DUP123456789","carrier":"100204","error":{"code":-18019901,"message":"Tracking number DUP123456789 is already registered."}},
          {"number":"WHO123456789","carrier":0,"error":{"code":-18019903,"message":"The carrier can not be detected."}},
          {"number":"GLS123456789","carrier":100316,"error":{"code":-18010019,"message":"The 'destination_postal_code' field is required."}},
          {"number":"FULL12345678","carrier":0,"error":{"code":-18019908,"message":"Your quotas have ran out."}}]}}
        """

    static let trackInfo = """
        {"code":0,"data":{"accepted":[{"number":"RR123456785PT","carrier":16101,"param":null,"tag":null,
          "track_info":{
            "latest_status":{"status":"OutForDelivery","sub_status":"OutForDelivery_Other","sub_status_descr":null},
            "latest_event":{"time_iso":"2026-12-09T08:12:00+00:00","time_utc":"2026-12-09T08:12:00Z",
              "description":"Em distribuição","location":"Lisboa","stage":"OutForDelivery","sub_status":"OutForDelivery_Other"},
            "time_metrics":{"days_after_order":5,"estimated_delivery_date":{"source":"Official","from":"2026-12-09T08:00:00+00:00","to":"2026-12-10T19:00:00+00:00"}},
            "misc_info":{"risk_factor":0,"service_type":null,"local_number":"DA999999995PT","local_provider":"CTT Expresso","local_key":16101},
            "tracking":{"providers_hash":1,"providers":[
              {"provider":{"key":190271,"name":"Cainiao"},"events":[
                {"time_utc":"2026-12-05T10:00:00Z","description":"Departed origin country","location":"Shenzhen"},
                {"time_utc":"2026-12-03T10:00:00Z","description":"Accepted by carrier","location":null}]},
              {"provider":{"key":16101,"name":"CTT"},"events":[
                {"time_utc":"2026-12-09T08:12:00Z","description":"Em distribuição","location":"Lisboa"},
                {"time_utc":"2026-12-08T21:40:00Z","description":"Chegada ao centro operacional","location":"Lisboa"},
                {"time_utc":null,"description":null,"location":null}]}]}}},
          {"number":"EMPTY1234567","carrier":"100204","track_info":{"latest_status":{"status":"NotFound","sub_status":"NotFound_Other"},
            "latest_event":null,"time_metrics":null,"misc_info":null,"tracking":{"providers":[]}}}],
         "rejected":[{"number":"NEW123456789","carrier":0,"error":{"code":-18019909,"message":"No tracking info at the moment."}},
          {"number":"GONE12345678","carrier":0,"error":{"code":-18019902,"message":"Tracking number GONE12345678 is not registered yet."}}]}}
        """

    static let quota = """
        {"code":0,"data":{"quota_total":200,"quota_used":2,"quota_remain":198,"today_used":0,"max_track_daily":10000000}}
        """

    static func reply(_ body: String, status: Int = 200) -> HTTPResponse { HTTPResponse(status: status, body: Data(body.utf8)) }
}

/// Answers with canned replies and remembers what was sent.
private final class FakeTransport: HTTPTransport, @unchecked Sendable {
    var replies: [String: HTTPResponse] = [:]
    private(set) var sent: [HTTPRequest] = []

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        sent.append(request)
        guard let reply = replies[request.url.lastPathComponent] else { throw URLError(.notConnectedToInternet) }
        return reply
    }
}

final class TrackingTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Lisbon")!
        return calendar
    }()
    private let today = DayStamp(year: 2026, month: 12, day: 9)
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    private func json(_ data: Data?) throws -> [[String: Any]] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: try XCTUnwrap(data)) as? [[String: Any]])
    }

    // MARK: - Requests

    func testRequestsCarryTheKeyAndGoToTheRightAddress() {
        let request = SeventeenTrack.request("register", key: "secret", body: Data("[]".utf8))
        XCTAssertEqual(request.url.absoluteString, "https://api.17track.net/track/v2.4/register")
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.headers["17token"], "secret")
        XCTAssertEqual(request.headers["Content-Type"], "application/json")
    }

    func testRegisterBodySendsThePostcodeOnlyWhenThereIsOne() throws {
        let body = try json(SeventeenTrack.registerBody([
            TrackingQuery(number: "RR123456785PT", carrier: 16101),
            TrackingQuery(number: "GLS123456789", carrier: 100316, postcode: "1000-205", country: "PT"),
            TrackingQuery(number: "LP00123456789012"),
        ]))
        XCTAssertEqual(body.count, 3)
        XCTAssertEqual(body[0]["number"] as? String, "RR123456785PT")
        XCTAssertEqual(body[0]["carrier"] as? Int, 16101)
        XCTAssertNil(body[0]["destination_postal_code"])
        XCTAssertEqual(body[1]["destination_postal_code"] as? String, "1000-205")
        XCTAssertEqual(body[1]["destination_country"] as? String, "PT")
        XCTAssertNil(body[2]["carrier"], "no carrier lets the service detect it")
        XCTAssertEqual(Set(body[2].keys), ["number"], "nothing but the number is sent")
    }

    func testNumbersBody() throws {
        let body = try json(SeventeenTrack.numbersBody([TrackingQuery(number: "A1", carrier: 3, postcode: "1000"), TrackingQuery(number: "B2")]))
        XCTAssertEqual(body[0]["carrier"] as? Int, 3)
        XCTAssertNil(body[0]["destination_postal_code"])
        XCTAssertEqual(Set(body[1].keys), ["number"])
    }

    // MARK: - Replies

    func testRegistrationReply() throws {
        let outcomes = try SeventeenTrack.decodeRegistration(Fixtures.reply(Fixtures.registered))
        XCTAssertEqual(outcomes, [
            RegistrationOutcome(number: "RR123456785PT", carrier: 16101, result: .registered(detectedCarrier: false)),
            RegistrationOutcome(number: "LP00123456789012", carrier: 190271, result: .registered(detectedCarrier: true)),
            RegistrationOutcome(number: "1234", carrier: nil,
                                result: .failed(.rejected(code: -18010012, message: "The format of '1234' is invalid."))),
            RegistrationOutcome(number: "DUP123456789", carrier: 100204, result: .registered(detectedCarrier: false)),
            RegistrationOutcome(number: "WHO123456789", carrier: nil, result: .failed(.needsCarrier)),
            RegistrationOutcome(number: "GLS123456789", carrier: 100316, result: .failed(.needsPostcode)),
            RegistrationOutcome(number: "FULL12345678", carrier: nil, result: .failed(.quotaExhausted)),
        ])
    }

    func testTrackInfoReply() throws {
        let outcomes = try SeventeenTrack.decodeTrackInfo(Fixtures.reply(Fixtures.trackInfo))
        XCTAssertEqual(outcomes.count, 4)
        guard case .info(let snapshot) = outcomes[0] else { return XCTFail("no snapshot") }
        XCTAssertEqual(snapshot.number, "RR123456785PT")
        XCTAssertEqual(snapshot.carrier, 16101)
        XCTAssertEqual(snapshot.status, .outForDelivery)
        XCTAssertEqual(snapshot.detail, "Em distribuição")
        XCTAssertEqual(snapshot.location, "Lisboa")
        XCTAssertEqual(snapshot.eventTime, ISO8601DateFormatter().date(from: "2026-12-09T08:12:00Z"))
        XCTAssertEqual(snapshot.events.map(\.text),
                       ["Em distribuição", "Chegada ao centro operacional", "Departed origin country", "Accepted by carrier"],
                       "both carriers' events, newest first, without the empty one")
        XCTAssertEqual(snapshot.estimatedFrom, DayStamp(year: 2026, month: 12, day: 9))
        XCTAssertEqual(snapshot.estimatedTo, DayStamp(year: 2026, month: 12, day: 10))
        XCTAssertEqual(snapshot.lastMileCarrier, "CTT Expresso")
        XCTAssertEqual(snapshot.lastMileNumber, "DA999999995PT")

        guard case .info(let empty) = outcomes[1] else { return XCTFail("no snapshot") }
        XCTAssertEqual(empty, TrackingSnapshot(number: "EMPTY1234567", carrier: 100204, status: .unknown),
                       "nulls everywhere, and the carrier as text")
        XCTAssertEqual(outcomes[2], .failed(number: "NEW123456789", .noInfoYet))
        XCTAssertEqual(outcomes[3], .failed(number: "GONE12345678", .notRegistered))
        XCTAssertEqual(outcomes.map(\.number), ["RR123456785PT", "EMPTY1234567", "NEW123456789", "GONE12345678"])
    }

    func testQuotaReply() throws {
        XCTAssertEqual(try SeventeenTrack.decodeQuota(Fixtures.reply(Fixtures.quota)), TrackingQuota(total: 200, used: 2, remaining: 198))
        XCTAssertThrowsError(try SeventeenTrack.decodeQuota(Fixtures.reply(#"{"code":0,"data":{}}"#)))
    }

    func testAllNineStatuses() {
        let expected: [String: TrackingStatus] = [
            "NotFound": .unknown, "InfoReceived": .infoReceived, "InTransit": .inTransit, "Expired": .exception,
            "AvailableForPickup": .readyForPickup, "OutForDelivery": .outForDelivery, "DeliveryFailure": .exception,
            "Delivered": .delivered, "Exception": .exception,
        ]
        for (raw, status) in expected { XCTAssertEqual(SeventeenTrack.status(raw), status, raw) }
        XCTAssertEqual(SeventeenTrack.status(nil), .unknown)
        XCTAssertEqual(SeventeenTrack.status("SomethingNew"), .unknown)
    }

    func testRepliesThatFailAsAWhole() {
        func error(_ reply: HTTPResponse) -> TrackingError? {
            do { _ = try SeventeenTrack.decodeQuota(reply); return nil } catch { return error as? TrackingError }
        }
        XCTAssertEqual(error(Fixtures.reply("", status: 401)), .invalidKey)
        XCTAssertEqual(error(Fixtures.reply("", status: 429)), .rateLimited)
        XCTAssertEqual(error(Fixtures.reply("", status: 503)), .server(status: 503))
        XCTAssertEqual(error(Fixtures.reply("<html>")), .badResponse)
        XCTAssertEqual(error(Fixtures.reply(#"{"code":0}"#)), .badResponse)
        XCTAssertEqual(error(Fixtures.reply(#"{"code":-18010002,"data":{"errors":[{"code":-18010002,"message":"Invalid security key."}]}}"#)), .invalidKey)
        XCTAssertEqual(error(Fixtures.reply(#"{"code":-18010004,"data":null}"#)), .invalidKey)
        XCTAssertEqual(error(Fixtures.reply(#"{"code":-18010013,"data":{"errors":[{"code":-18010013,"message":"Invalid submitted data."}]}}"#)),
                       .service(code: -18010013, message: "Invalid submitted data."))
    }

    func testTheProviderSendsAndReads() async throws {
        let transport = FakeTransport()
        transport.replies = ["register": Fixtures.reply(Fixtures.registered), "gettrackinfo": Fixtures.reply(Fixtures.trackInfo),
                             "getquota": Fixtures.reply(Fixtures.quota), "stoptrack": Fixtures.reply(#"{"code":0,"data":{"accepted":[],"rejected":[]}}"#)]
        let provider = SeventeenTrackProvider(key: "secret", transport: transport)
        let registered = try await provider.register([TrackingQuery(number: "RR123456785PT", carrier: 16101)])
        XCTAssertEqual(registered.count, 7)
        let fetched = try await provider.fetch([TrackingQuery(number: "RR123456785PT", carrier: 16101)])
        XCTAssertEqual(fetched.count, 4)
        let quota = try await provider.quota()
        XCTAssertEqual(quota.remaining, 198)
        try await provider.stop([TrackingQuery(number: "RR123456785PT")])
        XCTAssertEqual(transport.sent.map(\.url.lastPathComponent), ["register", "gettrackinfo", "getquota", "stoptrack"])
        XCTAssertTrue(transport.sent.allSatisfy { $0.headers["17token"] == "secret" })
        XCTAssertNil(transport.sent[2].body, "the quota request has no body")

        // Nothing to ask, nothing sent.
        let none = try await provider.fetch([])
        XCTAssertEqual(none, [])
        XCTAssertEqual(transport.sent.count, 4)
    }

    func testANetworkFailureIsThrownOn() async {
        let provider = SeventeenTrackProvider(key: "secret", transport: FakeTransport())
        do {
            _ = try await provider.quota()
            XCTFail("no error")
        } catch {
            XCTAssertTrue(error is URLError)
        }
    }

    // MARK: - Schedule

    private func delivery(number: String? = "RR123456785PT", carrier: String? = "ctt", status: TrackingStatus? = nil,
                          checked: Date? = nil, registered: Date? = nil, failures: Int = 0,
                          expected: ExpectedDate? = nil, delivered: Date? = nil, postcode: String? = nil,
                          autoTrack: Bool = true) -> Delivery {
        let tracking = status.map {
            TrackingRecord(providerID: "17track", registeredNumber: number, registeredAt: registered, status: $0,
                           lastCheckedAt: checked, failureCount: failures)
        }
        return Delivery(title: "Parcel", carrierID: carrier, expected: expected, trackingNumber: number, postcode: postcode,
                        autoTrack: autoTrack, deliveredAt: delivered, tracking: tracking)
    }

    func testWhichDeliveriesCanBeTracked() {
        let catalog = Catalog()
        func eligibility(_ delivery: Delivery, postcode: String? = nil) -> TrackingSchedule.Eligibility {
            TrackingSchedule.eligibility(delivery, carrier: catalog.carrier(delivery.carrierID), defaultPostcode: postcode)
        }
        XCTAssertEqual(eligibility(delivery()), .eligible)
        XCTAssertEqual(eligibility(delivery(carrier: nil)), .eligible, "the service detects the carrier")
        XCTAssertEqual(eligibility(delivery(number: nil)), .notWanted)
        XCTAssertEqual(eligibility(delivery(number: "  ")), .notWanted)
        XCTAssertEqual(eligibility(delivery(autoTrack: false)), .notWanted)
        XCTAssertEqual(eligibility(delivery(delivered: now)), .notWanted)
        XCTAssertEqual(eligibility(delivery(carrier: "seur")), .unsupportedCarrier)
        XCTAssertEqual(eligibility(delivery(carrier: "gls-pt")), .needsPostcode)
        XCTAssertEqual(eligibility(delivery(carrier: "gls-pt"), postcode: "1000-205"), .eligible)
        XCTAssertEqual(eligibility(delivery(carrier: "paack", postcode: "4000-001")), .eligible)
    }

    func testTheQuerySendsThePostcodeOnlyToCarriersThatNeedIt() {
        let catalog = Catalog()
        let plain = TrackingSchedule.query(for: delivery(number: " rr123456785pt "),
                                           carrier: catalog.carrier("ctt"), defaultPostcode: "1000-205")
        XCTAssertEqual(plain, TrackingQuery(number: "RR123456785PT", carrier: 16101))
        let typed = TrackingSchedule.query(for: delivery(postcode: "4000-001"), carrier: catalog.carrier("ctt"), defaultPostcode: nil)
        XCTAssertEqual(typed, TrackingQuery(number: "RR123456785PT", carrier: 16101, postcode: "4000-001", country: "PT"),
                       "a postcode typed for the delivery is sent whatever the carrier")
        let gls = TrackingSchedule.query(for: delivery(number: "12345678901", carrier: "gls-pt"),
                                         carrier: catalog.carrier("gls-pt"), defaultPostcode: "1000-205")
        XCTAssertEqual(gls, TrackingQuery(number: "12345678901", carrier: 100316, postcode: "1000-205", country: "PT"))
        let own = TrackingSchedule.query(for: delivery(number: "12345678901", carrier: "gls-pt", postcode: "4000-001"),
                                         carrier: catalog.carrier("gls-pt"), defaultPostcode: "1000-205")
        XCTAssertEqual(own?.postcode, "4000-001", "the delivery's own postcode comes first")
        XCTAssertEqual(TrackingSchedule.query(for: delivery(carrier: nil), carrier: nil, defaultPostcode: nil),
                       TrackingQuery(number: "RR123456785PT"))
        XCTAssertNil(TrackingSchedule.query(for: delivery(number: nil), carrier: nil, defaultPostcode: nil))
    }

    func testAPostcodeTheServiceAskedForIsSentFromThenOn() {
        let catalog = Catalog()
        let ctt = catalog.carrier("ctt")
        // The service wants a postcode for a number whose carrier isn't known to need one.
        let asked = TrackingMerge.apply(.needsPostcode, to: delivery(status: nil), now: now)
        XCTAssertEqual(asked.tracking?.problem, .needsPostcode)
        XCTAssertEqual(asked.tracking?.wantsPostcode, true)
        XCTAssertEqual(TrackingSchedule.eligibility(asked, carrier: ctt, defaultPostcode: nil), .needsPostcode,
                       "nothing to send yet, so it isn't tried again")
        XCTAssertEqual(TrackingSchedule.eligibility(asked, carrier: ctt, defaultPostcode: "1000-205"), .eligible)
        XCTAssertEqual(TrackingSchedule.query(for: asked, carrier: ctt, defaultPostcode: "1000-205"),
                       TrackingQuery(number: "RR123456785PT", carrier: 16101, postcode: "1000-205", country: "PT"))
        // Kept in the file, so it's still known after a relaunch.
        let saved = try? JSONDecoder().decode(TrackingRecord.self, from: JSONEncoder().encode(asked.tracking))
        XCTAssertEqual(saved?.wantsPostcode, true)
        XCTAssertEqual(try? JSONDecoder().decode(TrackingRecord.self, from: Data("{}".utf8)).wantsPostcode, false)
    }

    func testWhenADeliveryNeedsRegistering() {
        XCTAssertTrue(TrackingSchedule.needsRegistration(delivery(), providerID: "17track"), "never registered")
        XCTAssertFalse(TrackingSchedule.needsRegistration(delivery(status: .inTransit), providerID: "17track"))
        XCTAssertTrue(TrackingSchedule.needsRegistration(delivery(status: .inTransit), providerID: "other"))
        var changed = delivery(status: .inTransit)
        changed.trackingNumber = "LP00123456789012"
        XCTAssertTrue(TrackingSchedule.needsRegistration(changed, providerID: "17track"), "the number changed")
        var spaced = delivery(status: .inTransit)
        spaced.trackingNumber = " rr123456785pt "
        XCTAssertFalse(TrackingSchedule.needsRegistration(spaced, providerID: "17track"), "the same number, typed differently")
    }

    func testThePaceFollowsHowCloseTheParcelIs() {
        func interval(_ delivery: Delivery) -> TimeInterval { TrackingSchedule.interval(for: delivery, now: now, today: today) }
        XCTAssertEqual(interval(delivery(status: .outForDelivery)), 3600)
        XCTAssertEqual(interval(delivery(status: .readyForPickup)), 3600)
        XCTAssertEqual(interval(delivery(status: .inTransit)), 3 * 3600)
        XCTAssertEqual(interval(delivery(status: .infoReceived)), 3 * 3600)
        XCTAssertEqual(interval(delivery(status: .exception)), 12 * 3600)
        XCTAssertEqual(interval(delivery(status: .unknown, registered: now.addingTimeInterval(-60))), 120, "just registered")
        XCTAssertEqual(interval(delivery(status: .unknown, registered: now.addingTimeInterval(-3600))), 6 * 3600)
        XCTAssertEqual(interval(delivery(status: .unknown, registered: now.addingTimeInterval(-8 * 86_400))), 24 * 3600)
        XCTAssertEqual(interval(delivery(status: .inTransit, expected: ExpectedDate(today))), 3600, "expected today")
        XCTAssertEqual(interval(delivery(status: .inTransit, failures: 12)), 6 * 3600, "backing off")
    }

    func testBackoffDoublesUpToSixHours() {
        XCTAssertEqual(TrackingSchedule.backoff(failures: 0), 0)
        XCTAssertEqual(TrackingSchedule.backoff(failures: 1), 300)
        XCTAssertEqual(TrackingSchedule.backoff(failures: 2), 600)
        XCTAssertEqual(TrackingSchedule.backoff(failures: 4), 2400)
        XCTAssertEqual(TrackingSchedule.backoff(failures: 30), 6 * 3600)
    }

    func testWhenACheckIsDue() {
        func due(_ delivery: Delivery, force: Bool = false) -> Bool {
            TrackingSchedule.isDue(delivery, now: now, today: today, force: force)
        }
        XCTAssertTrue(due(delivery(status: .inTransit)), "never checked")
        XCTAssertFalse(due(delivery(status: .inTransit, checked: now.addingTimeInterval(-3600))))
        XCTAssertTrue(due(delivery(status: .inTransit, checked: now.addingTimeInterval(-3 * 3600))))
        XCTAssertTrue(due(delivery(status: .inTransit, checked: now.addingTimeInterval(-120)), force: true))
        XCTAssertFalse(due(delivery(status: .inTransit, checked: now.addingTimeInterval(-30)), force: true), "not twice a minute")
        XCTAssertTrue(due(delivery(status: .inTransit, checked: now.addingTimeInterval(600))), "the clock went back")
    }

    func testBatches() {
        XCTAssertEqual(TrackingSchedule.batches(Array(1...5), size: 2), [[1, 2], [3, 4], [5]])
        XCTAssertEqual(TrackingSchedule.batches([Int](), size: 40), [])
        XCTAssertEqual(TrackingSchedule.batches(Array(1...85), size: 40).map(\.count), [40, 40, 5])
    }

    // MARK: - Merge

    func testNewsFromTheServiceGoesIntoTheDelivery() {
        let snapshot = TrackingSnapshot(number: "RR123456785PT", carrier: 16101, status: .outForDelivery, detail: "Em distribuição",
                                        location: "Lisboa", eventTime: now.addingTimeInterval(-600),
                                        events: [TrackingEvent(time: now, text: "Em distribuição")],
                                        estimatedFrom: today, estimatedTo: today.adding(days: 1, calendar: calendar),
                                        lastMileCarrier: "CTT Expresso", lastMileNumber: "DA999999995PT")
        let (merged, change) = TrackingMerge.apply(snapshot, to: delivery(status: .inTransit, failures: 3), now: now)
        XCTAssertEqual(change, TrackingMerge.Change(deliveryID: merged.id, from: .inTransit, to: .outForDelivery))
        XCTAssertEqual(merged.tracking?.status, .outForDelivery)
        XCTAssertEqual(merged.tracking?.detail, "Em distribuição")
        XCTAssertEqual(merged.tracking?.lastCheckedAt, now)
        XCTAssertEqual(merged.tracking?.failureCount, 0)
        XCTAssertEqual(merged.tracking?.lastMileCarrier, "CTT Expresso")
        XCTAssertEqual(merged.expected, ExpectedDate(from: today, to: today.adding(days: 1, calendar: calendar)))
        XCTAssertTrue(merged.expectedIsFromCarrier)
        XCTAssertFalse(merged.isDelivered)
    }

    func testTheSameNewsTwiceIsNotAChange() {
        let snapshot = TrackingSnapshot(number: "RR123456785PT", status: .inTransit)
        XCTAssertNil(TrackingMerge.apply(snapshot, to: delivery(status: .inTransit), now: now).change)
    }

    func testADateTheUserTypedIsKept() {
        let typed = ExpectedDate(today.adding(days: 5, calendar: calendar))
        let snapshot = TrackingSnapshot(number: "RR123456785PT", status: .inTransit, estimatedFrom: today)
        XCTAssertEqual(TrackingMerge.apply(snapshot, to: delivery(status: .inTransit, expected: typed), now: now).delivery.expected, typed)

        var fromCarrier = delivery(status: .inTransit, expected: typed)
        fromCarrier.expectedIsFromCarrier = true
        XCTAssertEqual(TrackingMerge.apply(snapshot, to: fromCarrier, now: now).delivery.expected, ExpectedDate(today),
                       "a newer estimate replaces an older one")
        let off = TrackingMerge.Options(useCarrierEstimate: false)
        XCTAssertNil(TrackingMerge.apply(snapshot, to: delivery(status: .inTransit), now: now, options: off).delivery.expected)
    }

    func testDeliveredMarksTheDeliveryUnlessSwitchedOff() {
        let arrived = now.addingTimeInterval(-1800)
        let snapshot = TrackingSnapshot(number: "RR123456785PT", status: .delivered, eventTime: arrived)
        let (merged, change) = TrackingMerge.apply(snapshot, to: delivery(status: .outForDelivery), now: now)
        XCTAssertEqual(merged.deliveredAt, arrived)
        XCTAssertEqual(change?.to, .delivered)
        let off = TrackingMerge.Options(autoMarkDelivered: false)
        XCTAssertNil(TrackingMerge.apply(snapshot, to: delivery(status: .outForDelivery), now: now, options: off).delivery.deliveredAt)
    }

    func testALostHistoryDoesNotWipeWhatIsKnown() {
        let snapshot = TrackingSnapshot(number: "RR123456785PT", status: .unknown)
        var known = delivery(status: .inTransit)
        known.tracking?.detail = "Left the warehouse"
        let (merged, change) = TrackingMerge.apply(snapshot, to: known, now: now)
        XCTAssertEqual(merged.tracking?.status, .inTransit)
        XCTAssertEqual(merged.tracking?.detail, "Left the warehouse")
        XCTAssertNil(change)
    }

    func testFailuresForOneNumber() {
        let base = delivery(status: .inTransit, failures: 1)
        XCTAssertEqual(TrackingMerge.apply(.noInfoYet, to: base, now: now).tracking?.failureCount, 0)
        XCTAssertEqual(TrackingMerge.apply(.needsCarrier, to: base, now: now).tracking?.problem, .needsCarrier)
        XCTAssertEqual(TrackingMerge.apply(.needsPostcode, to: base, now: now).tracking?.problem, .needsPostcode)
        let rejected = TrackingMerge.apply(.rejected(code: -1, message: "No"), to: base, now: now)
        XCTAssertEqual(rejected.tracking?.problem, .rejected)
        XCTAssertEqual(rejected.tracking?.failureCount, 2)
        let gone = TrackingMerge.apply(.notRegistered, to: base, now: now)
        XCTAssertTrue(TrackingSchedule.needsRegistration(gone, providerID: "17track"), "registered again next time")
        XCTAssertEqual(TrackingMerge.applyRequestFailure(to: base, now: now).tracking?.failureCount, 2)
        XCTAssertEqual(TrackingMerge.apply(.needsCarrier, to: base, now: now).tracking?.lastCheckedAt, now)
    }

    func testRegisteringStartsTheRecordAndAChangedNumberStartsOver() {
        let fresh = TrackingMerge.registered(delivery(), outcome: RegistrationOutcome(number: "RR123456785PT", carrier: 16101,
                                                                                    result: .registered(detectedCarrier: false)),
                                             providerID: "17track", now: now)
        XCTAssertEqual(fresh.tracking?.providerID, "17track")
        XCTAssertEqual(fresh.tracking?.registeredCarrier, 16101)
        XCTAssertEqual(fresh.tracking?.registeredAt, now)
        XCTAssertFalse(TrackingSchedule.needsRegistration(fresh, providerID: "17track"))
        XCTAssertTrue(TrackingSchedule.isDue(fresh, now: now, today: today), "asked about straight away")

        var old = delivery(status: .inTransit)
        old.tracking?.detail = "The other parcel's news"
        old.trackingNumber = "LP00123456789012"
        let again = TrackingMerge.registered(old, outcome: RegistrationOutcome(number: "LP00123456789012", carrier: 190271,
                                                                              result: .registered(detectedCarrier: true)),
                                             providerID: "17track", now: now)
        XCTAssertEqual(again.tracking?.status, .unknown)
        XCTAssertNil(again.tracking?.detail)
    }
}

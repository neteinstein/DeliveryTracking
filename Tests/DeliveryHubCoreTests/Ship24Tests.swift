import XCTest
@testable import DeliveryHubCore

/// Replies as Ship24's API description shows them (docs.ship24.com), cut down to the fields
/// the app reads.
private enum Replies {
    static let created = """
        {"data":{"tracker":{"trackerId":"26148317-7502-d3ac-44a9-546d240ac0dd","trackingNumber":"RR123456785PT",
          "shipmentReference":null,"clientTrackerId":null,"isSubscribed":true,"isTracked":true,"createdAt":"2026-12-09T10:13:00.000Z"}}}
        """

    static let invalidKey = """
        {"message":"The API key provided in the Authorization header seems invalid.",
         "errors":[{"code":"auth_invalid_api_key","message":"The API key provided in the Authorization header seems invalid."}],"data":null}
        """

    static let badHeader = """
        {"message":"The Authorization header is malformed.","errors":[{"code":"auth_invalid_header","message":"The Authorization header is malformed."}],"data":null}
        """

    static let noPlan = """
        {"message":"No active subscription allows you to access this resource.",
         "errors":[{"code":"no_active_subscription","message":"No active subscription allows you to access this resource."}],"data":null}
        """

    static let quotaReached = """
        {"message":"Quota reached for this month.","errors":[{"code":"quota_limit_reached","message":"Quota reached for this month."}],"data":null}
        """

    /// A validation error has no top-level message.
    static let invalidNumber = """
        {"errors":[{"code":"validation_error","message":"The trackingNumber provided seems invalid."},
          {"code":"validation_error","message":"Another complaint."}],"data":null}
        """

    static let conflict = """
        {"message":"Request conflict.","errors":[{"code":"request_conflict","message":"Request conflict."}],"data":null}
        """

    static let notFound = """
        {"message":"Tracker not found.","errors":[{"code":"tracker_not_found","message":"Tracker not found."}],"data":null}
        """

    /// One carrier all the way, delivered.
    static let delivered = """
        {"data":{"trackings":[{
          "tracker":{"trackerId":"26148317-7502-d3ac-44a9-546d240ac0dd","trackingNumber":"RR123456785PT","isSubscribed":true,"isTracked":false,"createdAt":"2021-03-01T05:13:00.000Z"},
          "shipment":{"shipmentId":"f4f888d7","statusCode":"delivery_delivered","statusCategory":"delivery","statusMilestone":"delivered",
            "originCountryCode":"CN","destinationCountryCode":"PT","trackingNumbers":[{"tn":"RR123456785PT"}],
            "delivery":{"estimatedDeliveryDate":"2021-03-04T18:00:00","courierEstimatedDeliveryDate":{"from":"2021-03-04T17:00:00","to":"2021-03-05T18:00:00"},"service":"Parcel Post","signedBy":null},
            "recipient":{"name":null,"address":null,"postCode":null,"city":null,"subdivision":null}},
          "events":[
            {"eventId":"e3","trackingNumber":"RR123456785PT","eventTrackingNumber":"RR123456785PT","status":"Entregue","occurrenceDatetime":"2021-03-04T17:12:57",
             "order":3,"location":"Lisboa","sourceCode":"ctt-tracking","courierCode":"pt-post","statusCode":"delivery_delivered","statusCategory":"delivery","statusMilestone":"delivered"},
            {"eventId":"e2","trackingNumber":"RR123456785PT","eventTrackingNumber":"RR123456785PT","status":null,"occurrenceDatetime":"2021-03-04T10:12:57+01:00",
             "order":2,"location":null,"sourceCode":"ctt-tracking","courierCode":"pt-post","statusCode":"delivery_out_for_delivery","statusCategory":"delivery","statusMilestone":"out_for_delivery"},
            {"eventId":"e1","trackingNumber":"RR123456785PT","eventTrackingNumber":"RR123456785PT","status":"Aceite","occurrenceDatetime":"2021-03-02",
             "order":1,"location":"Porto","sourceCode":"ctt-tracking","courierCode":"pt-post","statusCode":null,"statusCategory":null,"statusMilestone":"in_transit"}],
          "statistics":{"timestamps":{"infoReceivedDatetime":null,"inTransitDatetime":"2021-03-02","outForDeliveryDatetime":"2021-03-04T10:12:57+01:00",
            "failedAttemptDatetime":null,"availableForPickupDatetime":null,"exceptionDatetime":null,"deliveredDatetime":"2021-03-04T17:12:57"}}}]}}
        """

    /// Handed from the line-haul carrier to the one that delivers, under another number.
    static let handedOver = """
        {"data":{"trackings":[{
          "tracker":{"trackerId":"aaaa","trackingNumber":"LP00123456789012"},
          "shipment":{"statusMilestone":"in_transit","delivery":{"estimatedDeliveryDate":"2026-12-12T00:00:00.000Z","courierEstimatedDeliveryDate":null}},
          "events":[
            {"trackingNumber":"LP00123456789012","eventTrackingNumber":"DA999999995PT","status":"Chegada ao centro operacional","occurrenceDatetime":"2026-12-08T21:40:00.000Z",
             "location":"Lisboa","courierCode":"ctt-expresso","statusMilestone":"in_transit"},
            {"trackingNumber":"LP00123456789012","eventTrackingNumber":"LP00123456789012","status":"Departed origin country","occurrenceDatetime":"2026-12-05T10:00:00.000Z",
             "location":"Shenzhen","courierCode":"cainiao","statusMilestone":"in_transit"}]}]}}
        """

    /// Created, and nothing found about it yet.
    static let pending = """
        {"data":{"trackings":[{"tracker":{"trackerId":"bbbb","trackingNumber":"NEW123456789"},
          "shipment":{"shipmentId":null,"statusCode":null,"statusCategory":null,"statusMilestone":"pending","delivery":{"estimatedDeliveryDate":null}},
          "events":[],"statistics":{"timestamps":{}}}]}}
        """

    /// The same number under two trackers.
    static let twoTrackers = """
        {"data":{"trackings":[
          {"tracker":{"trackerId":"old"},"shipment":{"statusMilestone":"delivered"},"events":[
            {"status":"Delivered","occurrenceDatetime":"2020-01-02T10:00:00Z","courierCode":"gls"},
            {"status":"Sent","occurrenceDatetime":"2020-01-01T10:00:00Z","courierCode":"gls"}]},
          {"tracker":{"trackerId":"mine"},"shipment":{"statusMilestone":"out_for_delivery"},"events":[
            {"status":"Em distribuição","occurrenceDatetime":"2026-12-09T08:12:00Z","courierCode":"gls"}]}]}}
        """

    static let quotas = """
        {"data":{"quotas":[
          {"plan":{"name":"Tracking API - Free","type":"per-call"},"period":{"start":"2026-12-05T00:00:00.000Z","end":"2027-01-05T00:00:00.000Z"},
           "quota":{"limit":100,"used":37,"remaining":63},"overage":{"allowed":false,"limit":0,"used":0,"remaining":0}},
          {"plan":{"name":"Tracking API - Free","type":"per-shipment"},"period":{"start":"2026-12-01T00:00:00.000Z","end":"2027-01-01T00:00:00.000Z"},
           "quota":{"limit":10,"used":3,"remaining":7},"overage":{"allowed":false,"limit":0,"used":0,"remaining":0}}]}}
        """

    static let unlimited = """
        {"data":{"quotas":[{"plan":{"name":"Enterprise","type":"per-shipment"},"period":{"start":null,"end":null},
          "quota":{"limit":null,"used":1234,"remaining":null},"overage":null}]}}
        """

    static let perCallOnly = """
        {"data":{"quotas":[{"plan":{"name":"Tracking API - Free","type":"per-call"},"period":{"start":null,"end":null},
          "quota":{"limit":100,"used":0,"remaining":100},"overage":null}]}}
        """

    static func reply(_ body: String, status: Int = 200) -> HTTPResponse { HTTPResponse(status: status, body: Data(body.utf8)) }
}

/// Answers by method and path, and remembers what was sent.
private final class Ship24Transport: HTTPTransport, @unchecked Sendable {
    var replies: [String: HTTPResponse] = [:]
    private(set) var sent: [HTTPRequest] = []

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        sent.append(request)
        guard let reply = replies["\(request.method) \(request.url.path)"] else { throw URLError(.notConnectedToInternet) }
        return reply
    }
}

final class Ship24Tests: XCTestCase {
    private let lisbon = TimeZone(identifier: "Europe/Lisbon")!
    private let query = TrackingQuery(number: "RR123456785PT")

    private func time(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    // MARK: - Requests

    func testRequestsCarryTheKeyAsABearer() {
        let read = Ship24.request("quotas", method: "GET", key: "abc")
        XCTAssertEqual(read.url.absoluteString, "https://api.ship24.com/public/v1/quotas")
        XCTAssertEqual(read.method, "GET")
        XCTAssertEqual(read.headers, ["Authorization": "Bearer abc"])
        XCTAssertNil(read.body)

        let create = Ship24.request("trackers", method: "POST", key: "abc", body: Ship24.createBody(query))
        XCTAssertEqual(create.url.absoluteString, "https://api.ship24.com/public/v1/trackers")
        XCTAssertEqual(create.headers["Content-Type"], "application/json; charset=utf-8")
    }

    func testCreatingSendsTheNumberAndThePostcodeOnlyWhenThereIsOne() throws {
        let plain = try XCTUnwrap(JSONSerialization.jsonObject(with: Ship24.createBody(query)) as? [String: String])
        XCTAssertEqual(plain, ["trackingNumber": "RR123456785PT"], "nothing else: not the carrier, not a name")

        let gls = TrackingQuery(number: "12345678901", carrier: 100316, postcode: " 1000-205 ", country: "PT")
        let withPostcode = try XCTUnwrap(JSONSerialization.jsonObject(with: Ship24.createBody(gls)) as? [String: String])
        XCTAssertEqual(withPostcode, ["trackingNumber": "12345678901", "destinationPostCode": "1000-205", "destinationCountryCode": "PT"])
        // The same delivery always makes the same body: a different one would be a new tracker.
        XCTAssertEqual(Ship24.createBody(gls), Ship24.createBody(gls))
    }

    func testResultsAreAskedByTheTrackersIdWhenKnown() {
        XCTAssertEqual(Ship24.resultsPath(for: query), "trackers/search/RR123456785PT/results")
        XCTAssertEqual(Ship24.resultsPath(for: TrackingQuery(number: "RR123456785PT", reference: "2614-abcd")), "trackers/2614-abcd/results")
        // A NACEX number has a slash, which mustn't split the address.
        let nacex = TrackingQuery(number: "1234/1234567")
        XCTAssertEqual(Ship24.resultsPath(for: nacex), "trackers/search/1234%2F1234567/results")
        XCTAssertEqual(Ship24.request(Ship24.resultsPath(for: nacex), method: "GET", key: "k").url.absoluteString,
                       "https://api.ship24.com/public/v1/trackers/search/1234%2F1234567/results")
    }

    // MARK: - Creating a tracker

    func testACreatedTrackerIsRegisteredUnderItsId() throws {
        let outcome = try Ship24.decodeCreation(Replies.reply(Replies.created, status: 201), for: query)
        XCTAssertEqual(outcome, RegistrationOutcome(number: "RR123456785PT", carrier: nil, reference: "26148317-7502-d3ac-44a9-546d240ac0dd",
                                                    result: .registered(detectedCarrier: true)))
        // One that existed already comes back the same way, having used nothing.
        XCTAssertEqual(try Ship24.decodeCreation(Replies.reply(Replies.created, status: 200), for: query).reference, outcome.reference)
        XCTAssertThrowsError(try Ship24.decodeCreation(Replies.reply("{\"data\":{}}", status: 201), for: query)) {
            XCTAssertEqual($0 as? TrackingError, .badResponse)
        }
    }

    func testWhatStopsOneNumberFromBeingFollowed() throws {
        let full = try Ship24.decodeCreation(Replies.reply(Replies.quotaReached, status: 403), for: query)
        XCTAssertEqual(full.result, .failed(.quotaExhausted))
        XCTAssertNil(full.reference)

        let invalid = try Ship24.decodeCreation(Replies.reply(Replies.invalidNumber, status: 400), for: query)
        XCTAssertEqual(invalid.result, .failed(.rejected(code: 400, message: "The trackingNumber provided seems invalid.")))
    }

    func testRepliesThatFailWhateverWasAsked() {
        func creation(_ body: String, _ status: Int) -> TrackingError? {
            var thrown: TrackingError?
            XCTAssertThrowsError(try Ship24.decodeCreation(Replies.reply(body, status: status), for: query)) { thrown = $0 as? TrackingError }
            return thrown
        }
        XCTAssertEqual(creation(Replies.invalidKey, 401), .invalidKey)
        XCTAssertEqual(creation(Replies.badHeader, 400), .invalidKey, "a key the header can't carry is as good as a wrong one")
        XCTAssertEqual(creation(Replies.noPlan, 422), .noPlan)
        XCTAssertEqual(creation("Too many requests, please try again later.", 429), .rateLimited)
        XCTAssertEqual(creation("<html>Bad gateway</html>", 502), .server(status: 502))
        XCTAssertEqual(creation(Replies.conflict, 409), .service(code: 409, message: "Request conflict."), "tried again later")

        // The same for the other calls.
        XCTAssertThrowsError(try Ship24.decodeResults(Replies.reply(Replies.invalidKey, status: 401), for: query)) {
            XCTAssertEqual($0 as? TrackingError, .invalidKey)
        }
        XCTAssertThrowsError(try Ship24.decodeQuota(Replies.reply(Replies.noPlan, status: 422))) {
            XCTAssertEqual($0 as? TrackingError, .noPlan)
        }
        XCTAssertThrowsError(try Ship24.decodeQuota(Replies.reply("not json"))) {
            XCTAssertEqual($0 as? TrackingError, .badResponse)
        }
    }

    // MARK: - Results

    func testResultsBecomeASnapshot() throws {
        guard case .info(let snapshot) = try Ship24.decodeResults(Replies.reply(Replies.delivered), for: query, timeZone: lisbon) else {
            return XCTFail("expected a snapshot")
        }
        XCTAssertEqual(snapshot.number, "RR123456785PT")
        XCTAssertNil(snapshot.carrier, "Ship24's carriers aren't 17TRACK's keys")
        XCTAssertEqual(snapshot.status, .delivered)
        XCTAssertEqual(snapshot.detail, "Entregue")
        XCTAssertEqual(snapshot.location, "Lisboa")
        // No offset: the carrier's local time, read as the Mac's.
        XCTAssertEqual(snapshot.eventTime, time("2021-03-04T17:12:57Z"))
        XCTAssertEqual(snapshot.events.map(\.text), ["Entregue", "Out for delivery", "Aceite"],
                       "newest first; an event without words says what it amounts to")
        XCTAssertEqual(snapshot.events[1].time, time("2021-03-04T09:12:57Z"), "an offset is exact")
        XCTAssertEqual(snapshot.events[2].time, time("2021-03-02T12:00:00Z"), "only a day: noon")
        XCTAssertEqual(snapshot.events[2].location, "Porto")
        XCTAssertEqual(snapshot.estimatedFrom, DayStamp("2021-03-04"))
        XCTAssertEqual(snapshot.estimatedTo, DayStamp("2021-03-05"))
        XCTAssertNil(snapshot.lastMileCarrier, "one carrier all the way")
        XCTAssertNil(snapshot.lastMileNumber)
    }

    func testAHandOverShowsTheCarrierThatDelivers() throws {
        let cainiao = TrackingQuery(number: "LP00123456789012", reference: "aaaa")
        guard case .info(let snapshot) = try Ship24.decodeResults(Replies.reply(Replies.handedOver), for: cainiao, timeZone: lisbon) else {
            return XCTFail("expected a snapshot")
        }
        XCTAssertEqual(snapshot.status, .inTransit)
        XCTAssertEqual(snapshot.lastMileCarrier, "CTT EXPRESSO")
        XCTAssertEqual(snapshot.lastMileNumber, "DA999999995PT")
        XCTAssertEqual(snapshot.estimatedFrom, DayStamp("2026-12-12"), "the plain estimate, without a window from the carrier")
        XCTAssertEqual(snapshot.estimatedTo, DayStamp("2026-12-12"))
        XCTAssertEqual(snapshot.eventTime, time("2026-12-08T21:40:00Z"))
    }

    func testNothingFoundYetAndNotRegistered() throws {
        XCTAssertEqual(try Ship24.decodeResults(Replies.reply(Replies.pending), for: query), .failed(number: "RR123456785PT", .noInfoYet))
        XCTAssertEqual(try Ship24.decodeResults(Replies.reply("{\"data\":{\"trackings\":[]}}"), for: query), .failed(number: "RR123456785PT", .noInfoYet))
        XCTAssertEqual(try Ship24.decodeResults(Replies.reply(Replies.notFound, status: 404), for: query), .failed(number: "RR123456785PT", .notRegistered))
        XCTAssertEqual(try Ship24.decodeResults(Replies.reply(Replies.invalidNumber, status: 400), for: query),
                       .failed(number: "RR123456785PT", .rejected(code: 400, message: "The trackingNumber provided seems invalid.")))
        XCTAssertThrowsError(try Ship24.decodeResults(Replies.reply("{\"data\":{}}"), for: query)) {
            XCTAssertEqual($0 as? TrackingError, .badResponse)
        }
    }

    func testTheDeliverysOwnTrackerIsReadAmongSeveral() throws {
        let mine = TrackingQuery(number: "12345678901", reference: "mine")
        guard case .info(let own) = try Ship24.decodeResults(Replies.reply(Replies.twoTrackers), for: mine) else { return XCTFail("expected a snapshot") }
        XCTAssertEqual(own.status, .outForDelivery)
        XCTAssertEqual(own.detail, "Em distribuição")

        // Without an id, the one that knows the most.
        guard case .info(let fullest) = try Ship24.decodeResults(Replies.reply(Replies.twoTrackers), for: TrackingQuery(number: "12345678901")) else {
            return XCTFail("expected a snapshot")
        }
        XCTAssertEqual(fullest.status, .delivered)
    }

    func testAllEightMilestones() {
        XCTAssertEqual(Ship24.status("pending"), .unknown)
        XCTAssertEqual(Ship24.status("info_received"), .infoReceived)
        XCTAssertEqual(Ship24.status("in_transit"), .inTransit)
        XCTAssertEqual(Ship24.status("out_for_delivery"), .outForDelivery)
        XCTAssertEqual(Ship24.status("failed_attempt"), .exception)
        XCTAssertEqual(Ship24.status("available_for_pickup"), .readyForPickup)
        XCTAssertEqual(Ship24.status("delivered"), .delivered)
        XCTAssertEqual(Ship24.status("exception"), .exception)
        XCTAssertEqual(Ship24.status("something_new"), .unknown)
        XCTAssertEqual(Ship24.status(nil), .unknown)
    }

    func testCourierCodesAreMadeReadable() {
        XCTAssertEqual(Ship24.courierLabel("pt-post"), "PT POST")
        XCTAssertEqual(Ship24.courierLabel("paack"), "PAACK")
    }

    // MARK: - Quota

    func testTheQuotaIsThePerShipmentPlans() throws {
        let quota = try Ship24.decodeQuota(Replies.reply(Replies.quotas))
        XCTAssertEqual(quota, TrackingQuota(total: 10, used: 3, remaining: 7, renews: time("2027-01-01T00:00:00Z")))
        XCTAssertFalse(quota.isUnlimited)

        let unlimited = try Ship24.decodeQuota(Replies.reply(Replies.unlimited))
        XCTAssertTrue(unlimited.isUnlimited)
        XCTAssertEqual(unlimited.used, 1234)
        XCTAssertNil(unlimited.renews)

        XCTAssertThrowsError(try Ship24.decodeQuota(Replies.reply(Replies.perCallOnly))) {
            XCTAssertEqual($0 as? TrackingError, .noPlan, "trackers need a per-shipment plan")
        }
        XCTAssertThrowsError(try Ship24.decodeQuota(Replies.reply("{\"data\":{\"quotas\":[]}}"))) {
            XCTAssertEqual($0 as? TrackingError, .noPlan)
        }
        // A plan that doesn't say what kind it is: taken as one that can.
        let untyped = try Ship24.decodeQuota(Replies.reply("{\"data\":{\"quotas\":[{\"plan\":{\"name\":\"Free\"},\"quota\":{\"limit\":10,\"used\":10}}]}}"))
        XCTAssertEqual(untyped, TrackingQuota(total: 10, used: 10, remaining: 0))
    }

    // MARK: - The provider

    func testTheProviderSendsAndReads() async throws {
        let transport = Ship24Transport()
        transport.replies = [
            "POST /public/v1/trackers": Replies.reply(Replies.created, status: 201),
            "GET /public/v1/trackers/26148317-7502-d3ac-44a9-546d240ac0dd/results": Replies.reply(Replies.delivered),
            "GET /public/v1/trackers/search/NEW123456789/results": Replies.reply(Replies.pending),
            "GET /public/v1/quotas": Replies.reply(Replies.quotas),
            "PATCH /public/v1/trackers/26148317-7502-d3ac-44a9-546d240ac0dd": Replies.reply(Replies.created),
        ]
        let provider = Ship24Provider(key: "secret", transport: transport, timeZone: lisbon)
        XCTAssertEqual(provider.id, "ship24")
        XCTAssertEqual(provider.maxBatch, 1)

        let registered = try await provider.register([query])
        XCTAssertEqual(registered.map(\.reference), ["26148317-7502-d3ac-44a9-546d240ac0dd"])

        var followed = query
        followed.reference = registered.first?.reference
        let news = try await provider.fetch([followed, TrackingQuery(number: "NEW123456789")])
        XCTAssertEqual(news.count, 2)
        if case .info(let snapshot) = news[0] { XCTAssertEqual(snapshot.status, .delivered) } else { XCTFail("expected a snapshot") }
        XCTAssertEqual(news[1], .failed(number: "NEW123456789", .noInfoYet))

        let quota = try await provider.quota()
        XCTAssertEqual(quota.remaining, 7)
        // Only a tracker with an id can be stopped.
        try await provider.stop([followed, TrackingQuery(number: "NEW123456789")])

        XCTAssertEqual(transport.sent.map { "\($0.method) \($0.url.path)" }, [
            "POST /public/v1/trackers",
            "GET /public/v1/trackers/26148317-7502-d3ac-44a9-546d240ac0dd/results",
            "GET /public/v1/trackers/search/NEW123456789/results",
            "GET /public/v1/quotas",
            "PATCH /public/v1/trackers/26148317-7502-d3ac-44a9-546d240ac0dd",
        ])
        XCTAssertTrue(transport.sent.allSatisfy { $0.headers["Authorization"] == "Bearer secret" })
        XCTAssertEqual(transport.sent.last?.body, Data("{\"isSubscribed\":false}".utf8))
        let nothing = try await provider.register([])
        XCTAssertTrue(nothing.isEmpty)
    }

    func testANetworkFailureIsThrownOn() async {
        let provider = Ship24Provider(key: "secret", transport: Ship24Transport())
        do {
            _ = try await provider.fetch([query])
            XCTFail("expected the failure")
        } catch {
            XCTAssertTrue(error is URLError)
        }
    }

    // MARK: - The services

    func testEachServiceIsKnownByItsProvidersId() {
        let transport = Ship24Transport()
        for service in TrackingService.allCases {
            XCTAssertEqual(service.provider(key: "k", transport: transport).id, service.rawValue,
                           "deliveries are saved with it")
            XCTAssertEqual(TrackingService(rawValue: service.id), service)
        }
        XCTAssertEqual(TrackingService.allCases.map(\.name), ["17TRACK", "Ship24"])
        XCTAssertEqual(TrackingService.allCases.map(\.renewsMonthly), [false, true])
        XCTAssertNil(TrackingService(rawValue: "aftership"))
    }

    func testNewParcelsGoToTheChosenServiceWhileItCanTakeThem() {
        let both: Set<TrackingService> = [.seventeenTrack, .ship24]
        XCTAssertEqual(TrackingRouting.order(preferred: .ship24), [.ship24, .seventeenTrack])
        XCTAssertNil(TrackingRouting.registrar(preferred: .ship24, withKey: [], troubled: []), "no key, no tracking")
        XCTAssertEqual(TrackingRouting.registrar(preferred: .ship24, withKey: both, troubled: []), .ship24)
        XCTAssertEqual(TrackingRouting.registrar(preferred: .ship24, withKey: [.seventeenTrack], troubled: []), .seventeenTrack,
                       "the chosen one has no key yet")
        XCTAssertEqual(TrackingRouting.registrar(preferred: .ship24, withKey: both, troubled: [.ship24]), .seventeenTrack,
                       "none left this month: the other takes the new ones")
        XCTAssertEqual(TrackingRouting.registrar(preferred: .ship24, withKey: both, troubled: both), .ship24,
                       "the chosen one says what's wrong")
        XCTAssertEqual(TrackingRouting.registrar(preferred: .seventeenTrack, withKey: [.seventeenTrack], troubled: [.seventeenTrack]), .seventeenTrack)

        XCTAssertEqual(TrackingRouting.fallback(for: .ship24, preferred: .ship24, withKey: both, troubled: [.ship24]), .seventeenTrack)
        XCTAssertNil(TrackingRouting.fallback(for: .ship24, preferred: .ship24, withKey: [.ship24], troubled: [.ship24]))
        XCTAssertNil(TrackingRouting.fallback(for: .ship24, preferred: .ship24, withKey: both, troubled: both))
    }

    func testAParcelStaysWithTheServiceThatFollowsIt() {
        let both: Set<TrackingService> = [.seventeenTrack, .ship24]
        var delivery = Delivery(title: "Parcel", carrierID: "ctt", trackingNumber: "RR123456785PT")
        XCTAssertNil(TrackingRouting.owner(of: delivery, withKey: both), "not registered anywhere")
        XCTAssertNil(TrackingRouting.owner(of: nil, withKey: both))

        delivery.tracking = TrackingRecord(providerID: "17track", registeredNumber: "RR123456785PT")
        XCTAssertEqual(TrackingRouting.owner(of: delivery, withKey: both), .seventeenTrack, "whatever is chosen in Settings")
        XCTAssertNil(TrackingRouting.owner(of: delivery, withKey: [.ship24]), "its key was removed: the other service takes it")

        delivery.tracking?.providerID = "a-service-from-a-newer-version"
        XCTAssertNil(TrackingRouting.owner(of: delivery, withKey: both))
    }

    func testTheTrackersIdIsKeptWithTheDelivery() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let delivery = Delivery(title: "Parcel", carrierID: "ctt", trackingNumber: "RR123456785PT")
        let outcome = RegistrationOutcome(number: "RR123456785PT", carrier: nil, reference: "tracker-1", result: .registered(detectedCarrier: true))
        let registered = TrackingMerge.registered(delivery, outcome: outcome, providerID: Ship24.id, now: now)
        XCTAssertEqual(registered.tracking?.providerID, "ship24")
        XCTAssertEqual(registered.tracking?.reference, "tracker-1")
        XCTAssertFalse(TrackingSchedule.needsRegistration(registered, providerID: Ship24.id))
        XCTAssertTrue(TrackingSchedule.needsRegistration(registered, providerID: SeventeenTrack.id), "registered with the other service")

        // Saved with the delivery, and read back; a file from before has none.
        let saved = try JSONDecoder().decode(TrackingRecord.self, from: JSONEncoder().encode(registered.tracking))
        XCTAssertEqual(saved.reference, "tracker-1")
        XCTAssertNil(try JSONDecoder().decode(TrackingRecord.self, from: Data("{}".utf8)).reference)

        // Gone at the service: registered afresh, under whatever id that gives.
        let gone = TrackingMerge.apply(.notRegistered, to: registered, now: now)
        XCTAssertNil(gone.tracking?.reference)
        XCTAssertTrue(TrackingSchedule.needsRegistration(gone, providerID: Ship24.id))
    }
}

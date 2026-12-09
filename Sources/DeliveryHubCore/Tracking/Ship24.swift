import Foundation

/// Ship24's Tracking API, as its per-shipment plans use it: the requests it takes and the
/// replies it gives. https://docs.ship24.com/
///
/// A number is followed by creating a "tracker" for it (`POST trackers`), which uses up one of
/// the plan's shipments for the month; creating the same one again uses nothing. Its results
/// are then read as often as wanted (`GET trackers/<id>/results`), free. The key goes in the
/// `Authorization` header as `Bearer <key>`. A request that fails answers 4xx with
/// `{"errors": [{"code": ..., "message": ...}]}`, except a 429, whose body is plain text.
///
/// Only the number is sent, with the destination postcode where the carrier needs it: Ship24
/// works out the carrier by itself, so none of the app's carrier keys (17TRACK's) go with it.
public enum Ship24 {
    public static let id = "ship24"
    public static let name = "Ship24"
    public static let base = URL(string: "https://api.ship24.com/public/v1/")!
    /// Where an account is made, a plan chosen (the free one is enough) and the key shown.
    public static let accountPage = URL(string: "https://dashboard.ship24.com/integrations/api-keys")!

    // MARK: - Requests

    public static func request(_ path: String, method: String, key: String, body: Data? = nil) -> HTTPRequest {
        var headers = ["Authorization": "Bearer \(key)"]
        if body != nil { headers["Content-Type"] = "application/json; charset=utf-8" }
        let url = URL(string: path, relativeTo: base)?.absoluteURL ?? base.appendingPathComponent(path)
        return HTTPRequest(url: url, method: method, headers: headers, body: body)
    }

    /// The body that creates a tracker. Always the same for the same delivery: a tracker with
    /// anything different in it is a new one to Ship24, and uses up another shipment.
    public static func createBody(_ query: TrackingQuery) -> Data {
        var item: [String: Any] = ["trackingNumber": query.number]
        if let postcode = query.postcode?.trimmedOrNil {
            item["destinationPostCode"] = postcode
            item["destinationCountryCode"] = query.country ?? "PT"
        }
        return json(item)
    }

    /// Where a tracker's results are read: by its id when it's known, as a number isn't
    /// unique (and may hold a slash); by the number otherwise.
    public static func resultsPath(for query: TrackingQuery) -> String {
        if let id = query.reference?.trimmedOrNil { return "trackers/\(escaped(id))/results" }
        return "trackers/search/\(escaped(query.number))/results"
    }

    public static func trackerPath(_ id: String) -> String { "trackers/\(escaped(id))" }

    /// The body that has Ship24 stop following a tracker.
    public static let unsubscribeBody = json(["isSubscribed": false])

    private static func json(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private static func escaped(_ segment: String) -> String {
        segment.addingPercentEncoding(withAllowedCharacters: unreserved) ?? segment
    }

    // MARK: - Replies

    /// A reply's `data`, and the code and text of its first error.
    static func read(_ response: HTTPResponse) -> (data: [String: Any]?, code: String?, message: String?) {
        let root = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
        let first = (root?["errors"] as? [[String: Any]])?.first
        return (root?["data"] as? [String: Any], string(first?["code"]), string(first?["message"]) ?? string(root?["message"]))
    }

    /// The error a failed reply stands for whatever was asked: the key, the plan, the pace or
    /// Ship24 itself. Nil when the reply is about the one number in the request.
    static func accountError(_ response: HTTPResponse) -> TrackingError? {
        let code = read(response).code
        if response.status == 401 || ["auth_invalid_api_key", "auth_invalid_header", "auth_missing_header"].contains(code) {
            return .invalidKey
        }
        if response.status == 429 { return .rateLimited }
        if code == "no_active_subscription" { return .noPlan }
        if response.status >= 500 { return .server(status: response.status) }
        return nil
    }

    /// The reply to creating a tracker for `query`.
    public static func decodeCreation(_ response: HTTPResponse, for query: TrackingQuery) throws -> RegistrationOutcome {
        if let error = accountError(response) { throw error }
        let (data, code, message) = read(response)
        if (200..<300).contains(response.status) {
            guard let tracker = data?["tracker"] as? [String: Any], let id = string(tracker["trackerId"]) else {
                throw TrackingError.badResponse
            }
            // The carrier is always Ship24's own finding.
            return RegistrationOutcome(number: query.number, carrier: nil, reference: id, result: .registered(detectedCarrier: true))
        }
        guard (400..<500).contains(response.status) else { throw TrackingError.badResponse }
        // The same tracker is being created by another request right now: tried again later.
        if code == "request_conflict" {
            throw TrackingError.service(code: response.status, message: message ?? "Ship24 is busy with this number. It's tried again later.")
        }
        if code == "quota_limit_reached" || response.status == 403 {
            return RegistrationOutcome(number: query.number, carrier: nil, result: .failed(.quotaExhausted))
        }
        let failure = TrackingFailure.rejected(code: response.status, message: message ?? "Ship24 refused this number.")
        return RegistrationOutcome(number: query.number, carrier: nil, result: .failed(failure))
    }

    /// The reply to asking for a tracker's results. Times without an offset are the carrier's
    /// local time, read as `timeZone`'s: this Mac's, as the parcel is usually on its way here.
    public static func decodeResults(_ response: HTTPResponse, for query: TrackingQuery,
                                     timeZone: TimeZone = .current) throws -> TrackingOutcome {
        if let error = accountError(response) { throw error }
        let (data, code, message) = read(response)
        if response.status == 404 || code == "tracker_not_found" { return .failed(number: query.number, .notRegistered) }
        guard (200..<300).contains(response.status) else {
            guard (400..<500).contains(response.status) else { throw TrackingError.badResponse }
            return .failed(number: query.number, .rejected(code: response.status, message: message ?? "Ship24 refused this number."))
        }
        guard let trackings = data?["trackings"] as? [[String: Any]] else { throw TrackingError.badResponse }
        // By number there can be more than one tracker: this delivery's, or the one that
        // knows the most.
        let own = query.reference.flatMap { id in
            trackings.first { string(($0["tracker"] as? [String: Any])?["trackerId"]) == id }
        }
        guard let tracking = own ?? trackings.max(by: { items($0["events"]).count < items($1["events"]).count }) else {
            return .failed(number: query.number, .noInfoYet)
        }
        guard let snapshot = snapshot(tracking, query: query, timeZone: timeZone) else {
            return .failed(number: query.number, .noInfoYet)
        }
        return .info(snapshot)
    }

    public static func decodeQuota(_ response: HTTPResponse) throws -> TrackingQuota {
        if let error = accountError(response) { throw error }
        let (data, _, message) = read(response)
        guard (200..<300).contains(response.status) else {
            throw TrackingError.service(code: response.status, message: message ?? "Ship24 refused the request (\(response.status)).")
        }
        guard let quotas = data?["quotas"] as? [[String: Any]] else { throw TrackingError.badResponse }
        // Trackers count against the per-shipment plan; a per-call plan is another product,
        // which can't follow a parcel. A plan that doesn't say which it is gets the benefit
        // of the doubt.
        func type(_ item: [String: Any]) -> String? { string((item["plan"] as? [String: Any])?["type"]) }
        guard let plan = quotas.first(where: { type($0) == "per-shipment" }) ?? quotas.first(where: { type($0) != "per-call" }) else {
            throw TrackingError.noPlan
        }
        let quota = plan["quota"] as? [String: Any] ?? [:]
        let used = int(quota["used"]) ?? 0
        let renews = date((plan["period"] as? [String: Any])?["end"], timeZone: TimeZone(identifier: "UTC") ?? .current)
        // No limit on an unlimited plan. What a paid plan allows beyond its quota isn't counted.
        guard let limit = int(quota["limit"]) else {
            return TrackingQuota(total: .max, used: used, remaining: .max, renews: renews)
        }
        return TrackingQuota(total: limit, used: used, remaining: int(quota["remaining"]) ?? max(limit - used, 0), renews: renews)
    }

    /// Nil while Ship24 has found nothing about the parcel yet.
    private static func snapshot(_ tracking: [String: Any], query: TrackingQuery, timeZone: TimeZone) -> TrackingSnapshot? {
        let shipment = tracking["shipment"] as? [String: Any] ?? [:]
        // Newest first, as Ship24 sends them.
        let raw = items(tracking["events"])
        let events = raw.compactMap { event($0, timeZone: timeZone) }
        let status = status(string(shipment["statusMilestone"]))
        if events.isEmpty, status == .unknown { return nil }

        let delivery = shipment["delivery"] as? [String: Any] ?? [:]
        let window = delivery["courierEstimatedDeliveryDate"] as? [String: Any]
        let from = day(window?["from"]) ?? day(delivery["estimatedDeliveryDate"])
        let to = day(window?["to"])

        // A parcel handed from one carrier to another has events from both: the newest one's
        // carrier delivers it, under the number that event was found on.
        let couriers = raw.compactMap { string($0["courierCode"]) }
        var lastMileCarrier: String?
        var lastMileNumber: String?
        if let newest = couriers.first, let oldest = couriers.last, newest != oldest {
            lastMileCarrier = courierLabel(newest)
            if let number = string(raw.first?["eventTrackingNumber"]), CarrierDetector.normalize(number) != query.number {
                lastMileNumber = number
            }
        }
        return TrackingSnapshot(
            number: query.number, status: status,
            detail: events.first?.text, location: events.first?.location, eventTime: events.first?.time,
            events: Array(events.prefix(TrackingRecord.maxEvents)),
            estimatedFrom: from ?? to, estimatedTo: to ?? from,
            lastMileCarrier: lastMileCarrier, lastMileNumber: lastMileNumber)
    }

    private static func event(_ item: [String: Any], timeZone: TimeZone) -> TrackingEvent? {
        // The carrier's own words; without them, what the event amounts to.
        let milestone = status(string(item["statusMilestone"]))
        guard let text = string(item["status"]) ?? (milestone == .unknown ? nil : milestone.title) else { return nil }
        return TrackingEvent(time: date(item["occurrenceDatetime"], timeZone: timeZone), text: text, location: string(item["location"]))
    }

    /// Ship24's eight milestones in the app's seven statuses. "pending" is nothing known yet.
    public static func status(_ milestone: String?) -> TrackingStatus {
        switch milestone {
        case "info_received": .infoReceived
        case "in_transit": .inTransit
        case "out_for_delivery": .outForDelivery
        case "available_for_pickup": .readyForPickup
        case "delivered": .delivered
        case "failed_attempt", "exception": .exception
        default: .unknown
        }
    }

    /// Ship24 names carriers by code ("pt-post"); it gives no display name with an event.
    static func courierLabel(_ code: String) -> String {
        code.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").uppercased()
    }

    // MARK: - Lenient values: any field can be null.

    private static func items(_ value: Any?) -> [[String: Any]] { value as? [[String: Any]] ?? [] }

    private static func int(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text) }
        return nil
    }

    private static func string(_ value: Any?) -> String? { (value as? String)?.trimmedOrNil }

    /// A "logistics date and time": with an offset or a Z it's exact; without, it's local time
    /// where the event happened, which Ship24 doesn't say; with only a day, noon stands in.
    static func date(_ value: Any?, timeZone: TimeZone) -> Date? {
        guard let text = string(value) else { return nil }
        let exact = ISO8601DateFormatter()
        exact.formatOptions = [.withInternetDateTime]
        if let date = exact.date(from: text) { return date }
        exact.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = exact.date(from: text) { return date }

        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.calendar = Calendar(identifier: .gregorian)
        local.timeZone = timeZone
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm"] {
            local.dateFormat = format
            if let date = local.date(from: text) { return date }
        }
        local.dateFormat = "yyyy-MM-dd"
        return local.date(from: text).map { $0.addingTimeInterval(12 * 3600) }
    }

    /// The day of "2021-03-04T18:00:00", as written.
    private static func day(_ value: Any?) -> DayStamp? {
        string(value).flatMap { DayStamp(String($0.prefix(10))) }
    }
}

/// Ship24, with an account's key, over whatever sends the requests.
public struct Ship24Provider: TrackingProvider {
    public let id = Ship24.id
    /// One number a request, so each stands or falls on its own.
    public let maxBatch = 1
    private let key: String
    private let transport: HTTPTransport
    private let timeZone: TimeZone

    public init(key: String, transport: HTTPTransport, timeZone: TimeZone = .current) {
        self.key = key
        self.transport = transport
        self.timeZone = timeZone
    }

    public func register(_ queries: [TrackingQuery]) async throws -> [RegistrationOutcome] {
        var outcomes: [RegistrationOutcome] = []
        for query in queries {
            let reply = try await transport.send(Ship24.request("trackers", method: "POST", key: key, body: Ship24.createBody(query)))
            outcomes.append(try Ship24.decodeCreation(reply, for: query))
        }
        return outcomes
    }

    public func fetch(_ queries: [TrackingQuery]) async throws -> [TrackingOutcome] {
        var outcomes: [TrackingOutcome] = []
        for query in queries {
            let reply = try await transport.send(Ship24.request(Ship24.resultsPath(for: query), method: "GET", key: key))
            outcomes.append(try Ship24.decodeResults(reply, for: query, timeZone: timeZone))
        }
        return outcomes
    }

    /// Only trackers whose id is known can be stopped.
    public func stop(_ queries: [TrackingQuery]) async throws {
        for id in queries.compactMap({ $0.reference?.trimmedOrNil }) {
            let reply = try await transport.send(Ship24.request(Ship24.trackerPath(id), method: "PATCH", key: key, body: Ship24.unsubscribeBody))
            if let error = Ship24.accountError(reply) { throw error }
        }
    }

    public func quota() async throws -> TrackingQuota {
        try Ship24.decodeQuota(try await transport.send(Ship24.request("quotas", method: "GET", key: key)))
    }
}

import Foundation

/// 17TRACK's Tracking API, version 2.4: the requests it takes and the replies it gives.
/// https://asset.17track.net/api/document/v2.4_en/index.html
///
/// Every call is a POST to `https://api.17track.net/track/v2.4/<name>` with the account's key
/// in the `17token` header, and takes at most 40 numbers. Replies come as
/// `{"code": 0, "data": {"accepted": [...], "rejected": [...]}}`; a number the service can't
/// handle is in `rejected` with an error of its own, next to the ones that went through.
public enum SeventeenTrack {
    public static let id = "17track"
    public static let name = "17TRACK"
    public static let maxBatch = 40
    public static let base = URL(string: "https://api.17track.net/track/v2.4/")!
    /// Where an account is made and its key is shown (Settings › Security › Access Key).
    public static let accountPage = URL(string: "https://www.17track.net/en/api")!

    // MARK: - Requests

    public static func request(_ endpoint: String, key: String, body: Data? = nil) -> HTTPRequest {
        HTTPRequest(url: base.appendingPathComponent(endpoint), method: "POST",
                    headers: ["17token": key, "Content-Type": "application/json"], body: body)
    }

    /// The body of `register`. The postcode goes with its country, as carriers that ask for
    /// one want both.
    public static func registerBody(_ queries: [TrackingQuery]) -> Data {
        body(queries.map { query in
            var item: [String: Any] = ["number": query.number]
            if let carrier = query.carrier { item["carrier"] = carrier }
            if let postcode = query.postcode?.trimmedOrNil {
                item["destination_postal_code"] = postcode
                item["destination_country"] = query.country ?? "PT"
            }
            return item
        })
    }

    /// The body of `gettrackinfo`, `stoptrack` and `deletetrack`: the number, and the carrier
    /// it was registered under when known (a number can be registered under more than one).
    public static func numbersBody(_ queries: [TrackingQuery]) -> Data {
        body(queries.map { query in
            var item: [String: Any] = ["number": query.number]
            if let carrier = query.carrier { item["carrier"] = carrier }
            return item
        })
    }

    private static func body(_ items: [[String: Any]]) -> Data {
        (try? JSONSerialization.data(withJSONObject: items, options: [.sortedKeys])) ?? Data("[]".utf8)
    }

    // MARK: - Replies

    /// The `data` of a reply, or the error the reply as a whole stands for.
    static func payload(_ response: HTTPResponse) throws -> [String: Any] {
        switch response.status {
        case 200: break
        case 401: throw TrackingError.invalidKey
        case 429: throw TrackingError.rateLimited
        default: throw TrackingError.server(status: response.status)
        }
        guard let root = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
              let code = int(root["code"]) else { throw TrackingError.badResponse }
        guard code == 0 else {
            // -18010001 IP not allowed, -18010002 invalid key, -18010004 account disabled,
            // -18010005 unauthorized: all of them, the key as it is won't work.
            if [-18010001, -18010002, -18010004, -18010005, 401].contains(code) { throw TrackingError.invalidKey }
            if code == 429 { throw TrackingError.rateLimited }
            let data = root["data"] as? [String: Any]
            let errors = (data?["errors"] as? [[String: Any]])?.compactMap { string($0["message"]) } ?? []
            throw TrackingError.service(code: code, message: errors.first ?? string(root["message"]) ?? "The tracking service refused the request (\(code)).")
        }
        guard let data = root["data"] as? [String: Any] else { throw TrackingError.badResponse }
        return data
    }

    public static func decodeRegistration(_ response: HTTPResponse) throws -> [RegistrationOutcome] {
        let data = try payload(response)
        let accepted = items(data["accepted"]).compactMap { item -> RegistrationOutcome? in
            guard let number = string(item["number"]) else { return nil }
            // origin: 1 the carrier was given, 2 and 3 the service detected it.
            let detected = (int(item["origin"]) ?? 1) != 1
            return RegistrationOutcome(number: number, carrier: carrier(item), result: .registered(detectedCarrier: detected))
        }
        let rejected = items(data["rejected"]).compactMap { item -> RegistrationOutcome? in
            guard let number = string(item["number"]) else { return nil }
            let failure = failure(item["error"])
            // Registered already (by an earlier launch, or on the service's site): that's what
            // was wanted, and it used up nothing.
            if case .rejected(code: -18019901, _) = failure {
                return RegistrationOutcome(number: number, carrier: carrier(item), result: .registered(detectedCarrier: false))
            }
            return RegistrationOutcome(number: number, carrier: carrier(item), result: .failed(failure))
        }
        return accepted + rejected
    }

    public static func decodeTrackInfo(_ response: HTTPResponse) throws -> [TrackingOutcome] {
        let data = try payload(response)
        let accepted = items(data["accepted"]).compactMap { item -> TrackingOutcome? in
            guard let number = string(item["number"]) else { return nil }
            return .info(snapshot(number: number, item: item))
        }
        let rejected = items(data["rejected"]).compactMap { item -> TrackingOutcome? in
            guard let number = string(item["number"]) else { return nil }
            return .failed(number: number, failure(item["error"]))
        }
        return accepted + rejected
    }

    public static func decodeQuota(_ response: HTTPResponse) throws -> TrackingQuota {
        let data = try payload(response)
        guard let total = int(data["quota_total"]), let remaining = int(data["quota_remain"]) else {
            throw TrackingError.badResponse
        }
        return TrackingQuota(total: total, used: int(data["quota_used"]) ?? max(total - remaining, 0), remaining: remaining)
    }

    private static func snapshot(number: String, item: [String: Any]) -> TrackingSnapshot {
        let info = item["track_info"] as? [String: Any] ?? [:]
        let latestStatus = info["latest_status"] as? [String: Any] ?? [:]
        let latest = info["latest_event"] as? [String: Any]
        let tracking = info["tracking"] as? [String: Any] ?? [:]
        let all = items(tracking["providers"]).flatMap { items($0["events"]) }.compactMap(event)
        // Each carrier's events come newest first; with two carriers (line haul, then last
        // mile) they're put in one order.
        let events = all.enumerated().sorted { a, b in
            switch (a.element.time, b.element.time) {
            case let (x?, y?) where x != y: x > y
            default: a.offset < b.offset
            }
        }.map(\.element)
        let newest = latest.flatMap(event) ?? events.first
        let estimate = (info["time_metrics"] as? [String: Any])?["estimated_delivery_date"] as? [String: Any]
        let misc = info["misc_info"] as? [String: Any] ?? [:]
        let from = day(estimate?["from"])
        let to = day(estimate?["to"])
        return TrackingSnapshot(
            number: number, carrier: carrier(item), status: status(string(latestStatus["status"])),
            detail: newest?.text, location: newest?.location, eventTime: newest?.time,
            events: Array(events.prefix(TrackingRecord.maxEvents)),
            estimatedFrom: from ?? to, estimatedTo: to ?? from,
            lastMileCarrier: string(misc["local_provider"]), lastMileNumber: string(misc["local_number"]))
    }

    private static func event(_ item: [String: Any]) -> TrackingEvent? {
        guard let text = string(item["description"]) else { return nil }
        return TrackingEvent(time: date(item["time_utc"]) ?? date(item["time_iso"]), text: text, location: string(item["location"]))
    }

    /// 17TRACK's nine main statuses in the app's seven.
    public static func status(_ raw: String?) -> TrackingStatus {
        switch raw {
        case "InfoReceived": .infoReceived
        case "InTransit": .inTransit
        case "OutForDelivery": .outForDelivery
        case "AvailableForPickup": .readyForPickup
        case "Delivered": .delivered
        case "Exception", "DeliveryFailure", "Expired": .exception
        default: .unknown
        }
    }

    /// An entry of `rejected`, as what the app does about it.
    static func failure(_ error: Any?) -> TrackingFailure {
        let error = error as? [String: Any]
        let code = int(error?["code"]) ?? 0
        let message = string(error?["message"]) ?? "The tracking service refused this number."
        switch code {
        case -18019903, -18019910: return .needsCarrier
        case -18010018, -18010019: return .needsPostcode
        case -18019902: return .notRegistered
        case -18019909: return .noInfoYet
        case -18019908, -18019907: return .quotaExhausted
        default: return .rejected(code: code, message: message)
        }
    }

    // MARK: - Lenient values: any field can be null, and numbers come as text in places.

    private static func items(_ value: Any?) -> [[String: Any]] { value as? [[String: Any]] ?? [] }

    static func int(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text) }
        return nil
    }

    static func string(_ value: Any?) -> String? { (value as? String)?.trimmedOrNil }

    private static func carrier(_ item: [String: Any]) -> Int? {
        guard let carrier = int(item["carrier"]), carrier > 0 else { return nil }
        return carrier
    }

    private static func date(_ value: Any?) -> Date? {
        guard let text = string(value) else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    /// The day of "2021-09-01T08:00:54-05:00", as written: the day at the destination.
    private static func day(_ value: Any?) -> DayStamp? {
        string(value).flatMap { DayStamp(String($0.prefix(10))) }
    }
}

/// 17TRACK, with an account's key, over whatever sends the requests.
public struct SeventeenTrackProvider: TrackingProvider {
    public let id = SeventeenTrack.id
    public let maxBatch = SeventeenTrack.maxBatch
    private let key: String
    private let transport: HTTPTransport

    public init(key: String, transport: HTTPTransport) {
        self.key = key
        self.transport = transport
    }

    public func register(_ queries: [TrackingQuery]) async throws -> [RegistrationOutcome] {
        guard !queries.isEmpty else { return [] }
        let reply = try await transport.send(SeventeenTrack.request("register", key: key, body: SeventeenTrack.registerBody(queries)))
        return try SeventeenTrack.decodeRegistration(reply)
    }

    public func fetch(_ queries: [TrackingQuery]) async throws -> [TrackingOutcome] {
        guard !queries.isEmpty else { return [] }
        let reply = try await transport.send(SeventeenTrack.request("gettrackinfo", key: key, body: SeventeenTrack.numbersBody(queries)))
        return try SeventeenTrack.decodeTrackInfo(reply)
    }

    public func stop(_ queries: [TrackingQuery]) async throws {
        guard !queries.isEmpty else { return }
        let reply = try await transport.send(SeventeenTrack.request("stoptrack", key: key, body: SeventeenTrack.numbersBody(queries)))
        _ = try SeventeenTrack.payload(reply)
    }

    public func quota() async throws -> TrackingQuota {
        try SeventeenTrack.decodeQuota(try await transport.send(SeventeenTrack.request("getquota", key: key)))
    }
}

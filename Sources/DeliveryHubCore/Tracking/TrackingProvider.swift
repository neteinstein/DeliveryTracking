import Foundation

// A tracking service, as the app sees one: register a number once, then ask where it is. The
// service's own messages are built and read here in Core, over these small protocols, so they
// can be tested against saved replies without a network or a keychain.

/// A web request, without `URLRequest`, which Core doesn't need.
public struct HTTPRequest: Equatable, Sendable {
    public var url: URL
    public var method: String
    public var headers: [String: String]
    public var body: Data?

    public init(url: URL, method: String = "POST", headers: [String: String] = [:], body: Data? = nil) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
    }
}

public struct HTTPResponse: Equatable, Sendable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}

/// Sends a request and returns the reply; throws when there was none.
public protocol HTTPTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

/// Where the tracking service's key is kept: the keychain, in the app.
public protocol SecretStore: Sendable {
    func read(_ account: String) throws -> String?
    func write(_ secret: String, account: String) throws
    func delete(_ account: String) throws
}

/// One tracking number to register or ask about.
public struct TrackingQuery: Hashable, Sendable {
    public var number: String
    /// The service's key for the carrier; nil lets the service work it out.
    public var carrier: Int?
    /// Destination postcode and country, for the carriers that only answer with them.
    public var postcode: String?
    public var country: String?
    /// The service's own id for the registration, when it gave one: asked about by it.
    public var reference: String?

    public init(number: String, carrier: Int? = nil, postcode: String? = nil, country: String? = nil,
                reference: String? = nil) {
        self.number = number
        self.carrier = carrier
        self.postcode = postcode
        self.country = country
        self.reference = reference
    }
}

/// Why the service wouldn't register or report one number. The others in the same request
/// are unaffected.
public enum TrackingFailure: Equatable, Sendable {
    /// It can't tell whose number this is: the user has to pick the carrier.
    case needsCarrier
    /// The carrier wants the destination postcode.
    case needsPostcode
    /// Asked about a number that was never registered (or was removed at the service).
    case notRegistered
    /// Registered, but the carrier has said nothing yet.
    case noInfoYet
    /// No registrations left in the account.
    case quotaExhausted
    case rejected(code: Int, message: String)
}

public struct RegistrationOutcome: Equatable, Sendable {
    public enum Result: Equatable, Sendable {
        /// Registered; `detectedCarrier` when the service chose the carrier itself.
        case registered(detectedCarrier: Bool)
        case failed(TrackingFailure)
    }

    public let number: String
    /// The carrier the service settled on, which may correct the one asked for.
    public let carrier: Int?
    /// The service's own id for the registration, when it has one (Ship24's tracker id).
    public let reference: String?
    public let result: Result

    public init(number: String, carrier: Int?, reference: String? = nil, result: Result) {
        self.number = number
        self.carrier = carrier
        self.reference = reference
        self.result = result
    }
}

/// Where a parcel is, as the service last heard.
public struct TrackingSnapshot: Equatable, Sendable {
    public var number: String
    public var carrier: Int?
    public var status: TrackingStatus
    /// The newest event's text, place and time.
    public var detail: String?
    public var location: String?
    public var eventTime: Date?
    /// Newest first.
    public var events: [TrackingEvent]
    public var estimatedFrom: DayStamp?
    public var estimatedTo: DayStamp?
    public var lastMileCarrier: String?
    public var lastMileNumber: String?

    public init(number: String, carrier: Int? = nil, status: TrackingStatus, detail: String? = nil, location: String? = nil,
                eventTime: Date? = nil, events: [TrackingEvent] = [], estimatedFrom: DayStamp? = nil,
                estimatedTo: DayStamp? = nil, lastMileCarrier: String? = nil, lastMileNumber: String? = nil) {
        self.number = number
        self.carrier = carrier
        self.status = status
        self.detail = detail
        self.location = location
        self.eventTime = eventTime
        self.events = events
        self.estimatedFrom = estimatedFrom
        self.estimatedTo = estimatedTo
        self.lastMileCarrier = lastMileCarrier
        self.lastMileNumber = lastMileNumber
    }
}

public enum TrackingOutcome: Equatable, Sendable {
    case info(TrackingSnapshot)
    case failed(number: String, TrackingFailure)

    public var number: String {
        switch self {
        case .info(let snapshot): snapshot.number
        case .failed(let number, _): number
        }
    }
}

public struct TrackingQuota: Equatable, Sendable {
    public let total: Int
    public let used: Int
    public let remaining: Int
    /// When the allowance starts over, for the services where it does.
    public let renews: Date?

    public init(total: Int, used: Int, remaining: Int, renews: Date? = nil) {
        self.total = total
        self.used = used
        self.remaining = remaining
        self.renews = renews
    }

    /// A plan without a limit.
    public var isUnlimited: Bool { total == .max }
}

/// The whole request failed, whatever numbers were in it.
public enum TrackingError: Error, Equatable, Sendable {
    /// The service doesn't accept the key (wrong, disabled, or not allowed from here).
    case invalidKey
    /// Too many requests in a row.
    case rateLimited
    /// The account has no plan that covers following parcels.
    case noPlan
    case server(status: Int)
    /// A reply that isn't what the service documents.
    case badResponse
    case service(code: Int, message: String)

    public var message: String {
        switch self {
        case .invalidKey: "The tracking service didn't accept the key."
        case .rateLimited: "Too many requests to the tracking service. It's tried again later."
        case .noPlan: "This account has no plan that covers tracking. Choose one in the service's dashboard: the free plan is enough."
        case .server(let status): "The tracking service answered with an error (\(status))."
        case .badResponse: "The tracking service sent a reply that couldn't be read."
        case .service(_, let message): message
        }
    }
}

/// The tracking services the app can follow parcels with, each through an account of the
/// user's own. The raw value is kept with every delivery registered through the service.
public enum TrackingService: String, CaseIterable, Identifiable, Sendable {
    case seventeenTrack = "17track"
    case ship24

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .seventeenTrack: SeventeenTrack.name
        case .ship24: Ship24.name
        }
    }

    /// Where an account is made and its key is shown.
    public var accountPage: URL {
        switch self {
        case .seventeenTrack: SeventeenTrack.accountPage
        case .ship24: Ship24.accountPage
        }
    }

    /// The allowance starts over every month (Ship24's plans), or is used up once (17TRACK's).
    public var renewsMonthly: Bool { self == .ship24 }

    public func provider(key: String, transport: HTTPTransport) -> TrackingProvider {
        switch self {
        case .seventeenTrack: SeventeenTrackProvider(key: key, transport: transport)
        case .ship24: Ship24Provider(key: key, transport: transport)
        }
    }
}

public protocol TrackingProvider: Sendable {
    /// Kept with each delivery registered through it ("17track", "ship24").
    var id: String { get }
    /// How many numbers one request may carry.
    var maxBatch: Int { get }
    /// Registers numbers for tracking. Each one accepted uses up one of the account's
    /// registrations, once; asking about it afterwards is free.
    func register(_ queries: [TrackingQuery]) async throws -> [RegistrationOutcome]
    func fetch(_ queries: [TrackingQuery]) async throws -> [TrackingOutcome]
    /// Tells the service to stop following numbers the user no longer cares about.
    func stop(_ queries: [TrackingQuery]) async throws
    func quota() async throws -> TrackingQuota
}

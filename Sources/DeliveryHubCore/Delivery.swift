import Foundation

/// When a delivery is expected: one day, or any day from `from` to `to`.
public struct ExpectedDate: Codable, Hashable, Sendable {
    public var from: DayStamp
    public var to: DayStamp

    public init(_ day: DayStamp) {
        from = day
        to = day
    }

    /// The two days in order, whichever way round they were given.
    public init(from: DayStamp, to: DayStamp) {
        self.from = min(from, to)
        self.to = max(from, to)
    }

    public var isRange: Bool { from != to }
}

/// Where a parcel is, in the app's own words, whatever the tracking service calls it.
public enum TrackingStatus: String, Codable, Sendable, CaseIterable {
    case unknown, infoReceived, inTransit, outForDelivery, readyForPickup, delivered, exception

    /// A status a newer version wrote reads as unknown instead of failing the whole file.
    public init(from decoder: Decoder) throws {
        self = TrackingStatus(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }

    public var title: String {
        switch self {
        case .unknown: "No updates yet"
        case .infoReceived: "Label created"
        case .inTransit: "In transit"
        case .outForDelivery: "Out for delivery"
        case .readyForPickup: "Ready for pickup"
        case .delivered: "Delivered"
        case .exception: "Problem with delivery"
        }
    }

    /// The parcel is as good as here: shown under Today whatever date was typed.
    public var isImminent: Bool { self == .outForDelivery || self == .readyForPickup }
}

/// One step of a parcel's journey, as the tracking service reported it.
public struct TrackingEvent: Codable, Hashable, Sendable {
    public var time: Date?
    public var text: String
    public var location: String?

    public init(time: Date?, text: String, location: String? = nil) {
        self.time = time
        self.text = text
        self.location = location
    }
}

/// Why a delivery's status can't be fetched, each fixed by the user.
public enum TrackingProblem: String, Codable, Sendable {
    /// The service couldn't tell which carrier the number belongs to.
    case needsCarrier
    /// The carrier only answers with the destination postcode.
    case needsPostcode
    /// The service refused the number.
    case rejected

    public init(from decoder: Decoder) throws {
        self = TrackingProblem(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .rejected
    }
}

/// What the tracking service knows about a delivery, and when it was last asked.
public struct TrackingRecord: Codable, Hashable, Sendable {
    /// The service the number is registered with ("17track", "ship24"); nil until it is.
    public var providerID: String?
    /// The service's own id for the registration, when it has one (Ship24's tracker id).
    public var reference: String?
    /// The number as registered: a changed number is registered again.
    public var registeredNumber: String?
    /// The service's carrier key used at registration; nil when the service detected it.
    public var registeredCarrier: Int?
    public var registeredAt: Date?
    public var status: TrackingStatus
    /// The newest event's text and place.
    public var detail: String?
    public var location: String?
    public var eventTime: Date?
    /// Newest first, capped.
    public var events: [TrackingEvent]
    public var estimatedFrom: DayStamp?
    public var estimatedTo: DayStamp?
    /// The carrier that delivers a cross-border parcel, and its own number, once known.
    public var lastMileCarrier: String?
    public var lastMileNumber: String?
    public var lastCheckedAt: Date?
    /// Checks that failed in a row, for backing off.
    public var failureCount: Int
    public var problem: TrackingProblem?
    /// The service asked for the destination postcode for this number, though its carrier isn't
    /// known to need one: the postcode in Settings is sent from then on.
    public var wantsPostcode: Bool

    public static let maxEvents = 30

    public init(providerID: String? = nil, reference: String? = nil, registeredNumber: String? = nil,
                registeredCarrier: Int? = nil,
                registeredAt: Date? = nil, status: TrackingStatus = .unknown, detail: String? = nil,
                location: String? = nil, eventTime: Date? = nil, events: [TrackingEvent] = [],
                estimatedFrom: DayStamp? = nil, estimatedTo: DayStamp? = nil, lastMileCarrier: String? = nil,
                lastMileNumber: String? = nil, lastCheckedAt: Date? = nil, failureCount: Int = 0,
                problem: TrackingProblem? = nil, wantsPostcode: Bool = false) {
        self.providerID = providerID
        self.reference = reference
        self.registeredNumber = registeredNumber
        self.registeredCarrier = registeredCarrier
        self.registeredAt = registeredAt
        self.status = status
        self.detail = detail
        self.location = location
        self.eventTime = eventTime
        self.events = events
        self.estimatedFrom = estimatedFrom
        self.estimatedTo = estimatedTo
        self.lastMileCarrier = lastMileCarrier
        self.lastMileNumber = lastMileNumber
        self.lastCheckedAt = lastCheckedAt
        self.failureCount = failureCount
        self.problem = problem
        self.wantsPostcode = wantsPostcode
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        providerID = try values.decodeIfPresent(String.self, forKey: .providerID)
        reference = try values.decodeIfPresent(String.self, forKey: .reference)
        registeredNumber = try values.decodeIfPresent(String.self, forKey: .registeredNumber)
        registeredCarrier = try values.decodeIfPresent(Int.self, forKey: .registeredCarrier)
        registeredAt = try values.decodeIfPresent(Date.self, forKey: .registeredAt)
        status = try values.decodeIfPresent(TrackingStatus.self, forKey: .status) ?? .unknown
        detail = try values.decodeIfPresent(String.self, forKey: .detail)
        location = try values.decodeIfPresent(String.self, forKey: .location)
        eventTime = try values.decodeIfPresent(Date.self, forKey: .eventTime)
        events = try values.decodeIfPresent([TrackingEvent].self, forKey: .events) ?? []
        estimatedFrom = try values.decodeIfPresent(DayStamp.self, forKey: .estimatedFrom)
        estimatedTo = try values.decodeIfPresent(DayStamp.self, forKey: .estimatedTo)
        lastMileCarrier = try values.decodeIfPresent(String.self, forKey: .lastMileCarrier)
        lastMileNumber = try values.decodeIfPresent(String.self, forKey: .lastMileNumber)
        lastCheckedAt = try values.decodeIfPresent(Date.self, forKey: .lastCheckedAt)
        failureCount = try values.decodeIfPresent(Int.self, forKey: .failureCount) ?? 0
        problem = try values.decodeIfPresent(TrackingProblem.self, forKey: .problem)
        wantsPostcode = try values.decodeIfPresent(Bool.self, forKey: .wantsPostcode) ?? false
    }

    /// Registered with a service under the number the delivery has now.
    public func isRegistered(for number: String?) -> Bool {
        providerID != nil && registeredNumber != nil && registeredNumber == number
    }
}

/// A parcel on its way: what it is, where it was bought, who brings it and when.
public struct Delivery: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    /// The shop: a built-in origin's id ("amazon") or a custom one's ("custom:<uuid>").
    public var originID: String?
    /// The carrier, the same way; nil while unknown.
    public var carrierID: String?
    public var expected: ExpectedDate?
    /// The expected date came from the carrier's estimate, not from the user, so a newer
    /// estimate may replace it.
    public var expectedIsFromCarrier: Bool
    public var trackingNumber: String?
    /// The code given to the courier, or typed at a locker or pickup point.
    public var pickupCode: String?
    /// Destination postcode, for the carriers that ask for it; nil uses the one in Settings.
    public var postcode: String?
    /// The pickup point, or anything else worth remembering.
    public var notes: String?
    /// Ask the tracking service for this delivery's status, when a key is set.
    public var autoTrack: Bool
    public var deliveredAt: Date?
    public var createdAt: Date
    public var updatedAt: Date
    public var tracking: TrackingRecord?

    public init(id: UUID = UUID(), title: String, originID: String? = nil, carrierID: String? = nil,
                expected: ExpectedDate? = nil, expectedIsFromCarrier: Bool = false, trackingNumber: String? = nil,
                pickupCode: String? = nil, postcode: String? = nil, notes: String? = nil, autoTrack: Bool = true,
                deliveredAt: Date? = nil, createdAt: Date = Date(), updatedAt: Date? = nil,
                tracking: TrackingRecord? = nil) {
        self.id = id
        self.title = title
        self.originID = originID
        self.carrierID = carrierID
        self.expected = expected
        self.expectedIsFromCarrier = expectedIsFromCarrier
        self.trackingNumber = trackingNumber
        self.pickupCode = pickupCode
        self.postcode = postcode
        self.notes = notes
        self.autoTrack = autoTrack
        self.deliveredAt = deliveredAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.tracking = tracking
    }

    /// Missing keys take their defaults, so a file from an older version still reads.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        originID = try values.decodeIfPresent(String.self, forKey: .originID)
        carrierID = try values.decodeIfPresent(String.self, forKey: .carrierID)
        expected = try values.decodeIfPresent(ExpectedDate.self, forKey: .expected)
        expectedIsFromCarrier = try values.decodeIfPresent(Bool.self, forKey: .expectedIsFromCarrier) ?? false
        trackingNumber = try values.decodeIfPresent(String.self, forKey: .trackingNumber)
        pickupCode = try values.decodeIfPresent(String.self, forKey: .pickupCode)
        postcode = try values.decodeIfPresent(String.self, forKey: .postcode)
        notes = try values.decodeIfPresent(String.self, forKey: .notes)
        autoTrack = try values.decodeIfPresent(Bool.self, forKey: .autoTrack) ?? true
        deliveredAt = try values.decodeIfPresent(Date.self, forKey: .deliveredAt)
        createdAt = try values.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0)
        updatedAt = try values.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        tracking = try values.decodeIfPresent(TrackingRecord.self, forKey: .tracking)
    }

    public var isDelivered: Bool { deliveredAt != nil }

    public var status: TrackingStatus { tracking?.status ?? .unknown }

    /// What to call it in a list: its title, else its shop, else its number.
    public func displayTitle(originName: String?) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let originName { return "\(originName) order" }
        if let trackingNumber, !trackingNumber.isEmpty { return trackingNumber }
        return "Delivery"
    }
}

extension String {
    /// The text without the spaces around it, or nil when nothing is left: what an optional
    /// field of a form saves.
    public var trimmedOrNil: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

import Foundation

/// Decides which deliveries to ask the tracking service about, and when.
///
/// Registering a number uses up one of the account's registrations; asking about it is free.
/// So nothing is registered that can't be tracked, and the asking is paced by how close the
/// parcel is: often on the day, rarely while nothing moves.
public enum TrackingSchedule {
    /// What stands between a delivery and being tracked.
    public enum Eligibility: Equatable, Sendable {
        case eligible
        /// Nothing to do: delivered, switched off for this delivery, or without a number.
        case notWanted
        /// The carrier can't be followed by the service (it asks for more than a postcode).
        case unsupportedCarrier
        /// The carrier only answers with the destination postcode, and none is set.
        case needsPostcode
    }

    public static func eligibility(_ delivery: Delivery, carrier: Carrier?, defaultPostcode: String?) -> Eligibility {
        guard delivery.autoTrack, !delivery.isDelivered, delivery.trackingNumber?.trimmedOrNil != nil else { return .notWanted }
        if let carrier, carrier.linkOnly { return .unsupportedCarrier }
        if needsPostcode(delivery, carrier: carrier),
           (delivery.postcode?.trimmedOrNil ?? defaultPostcode?.trimmedOrNil) == nil { return .needsPostcode }
        return .eligible
    }

    /// The number, carrier and postcode to send for a delivery.
    public static func query(for delivery: Delivery, carrier: Carrier?, defaultPostcode: String?) -> TrackingQuery? {
        guard let number = delivery.trackingNumber.map(CarrierDetector.normalize), !number.isEmpty else { return nil }
        // The postcode typed for this delivery always goes; the one in Settings only where
        // it's needed: the service doesn't need to know otherwise.
        let postcode = delivery.postcode?.trimmedOrNil
            ?? (needsPostcode(delivery, carrier: carrier) ? defaultPostcode?.trimmedOrNil : nil)
        return TrackingQuery(number: number, carrier: carrier?.providerKey, postcode: postcode, country: postcode == nil ? nil : "PT")
    }

    /// The carrier is known to answer only with the destination postcode, or the service asked
    /// for it for this very number.
    static func needsPostcode(_ delivery: Delivery, carrier: Carrier?) -> Bool {
        carrier?.providerNeedsPostcode == true || delivery.tracking?.wantsPostcode == true
    }

    /// Whether the delivery still has to be registered with `providerID`: never registered, or
    /// its number changed since. Not while the service asked for something only the user can
    /// give and nothing changed.
    public static func needsRegistration(_ delivery: Delivery, providerID: String) -> Bool {
        let number = delivery.trackingNumber.map(CarrierDetector.normalize)
        guard let tracking = delivery.tracking, tracking.providerID == providerID else { return true }
        return !tracking.isRegistered(for: number)
    }

    /// How long to wait between two checks of a registered delivery.
    public static func interval(for delivery: Delivery, now: Date, today: DayStamp) -> TimeInterval {
        let tracking = delivery.tracking
        let status = tracking?.status ?? .unknown
        let base: TimeInterval
        switch status {
        case .outForDelivery, .readyForPickup: base = 3600
        case .inTransit, .infoReceived: base = 3 * 3600
        case .exception: base = 12 * 3600
        case .delivered: base = 24 * 3600
        case .unknown:
            if let registeredAt = tracking?.registeredAt {
                let age = now.timeIntervalSince(registeredAt)
                // The service fetches a new number within seconds to minutes.
                base = age < 15 * 60 ? 120 : age < 7 * 86_400 ? 6 * 3600 : 24 * 3600
            } else {
                base = 6 * 3600
            }
        }
        // On the day it's expected, as often as when it's out for delivery.
        let expectedToday = delivery.expected.map { $0.from <= today && today <= $0.to } ?? false
        let paced = expectedToday && status != .delivered ? min(base, 3600) : base
        return max(paced, backoff(failures: tracking?.failureCount ?? 0))
    }

    /// After failed checks: 5 minutes, doubling, up to 6 hours. Nothing after none.
    public static func backoff(failures: Int) -> TimeInterval {
        guard failures > 0 else { return 0 }
        return min(300 * pow(2, Double(min(failures, 12) - 1)), 6 * 3600)
    }

    /// Whether it's time to ask about a registered delivery again. `force` (the refresh button)
    /// asks whatever the pace, but never more than once a minute.
    public static func isDue(_ delivery: Delivery, now: Date, today: DayStamp, force: Bool = false) -> Bool {
        guard let last = delivery.tracking?.lastCheckedAt else { return true }
        let elapsed = now.timeIntervalSince(last)
        if elapsed < 0 { return true }
        return elapsed >= (force ? 60 : interval(for: delivery, now: now, today: today))
    }

    /// `items` in runs of at most `size`, one per request.
    public static func batches<T>(_ items: [T], size: Int) -> [[T]] {
        guard size > 0 else { return [items] }
        return stride(from: 0, to: items.count, by: size).map { Array(items[$0..<min($0 + size, items.count)]) }
    }
}

/// Puts what the tracking service said into a delivery.
public enum TrackingMerge {
    public struct Options: Equatable, Sendable {
        /// Mark the delivery as delivered when the carrier says so.
        public var autoMarkDelivered: Bool
        /// Take the expected date from the carrier's estimate, unless the user typed one.
        public var useCarrierEstimate: Bool

        public init(autoMarkDelivered: Bool = true, useCarrierEstimate: Bool = true) {
            self.autoMarkDelivered = autoMarkDelivered
            self.useCarrierEstimate = useCarrierEstimate
        }
    }

    /// What changed that the user may want to hear about.
    public struct Change: Equatable, Sendable {
        public let deliveryID: UUID
        public let from: TrackingStatus
        public let to: TrackingStatus
    }

    /// The delivery with the service's news in it, and the status change if there was one.
    public static func apply(_ snapshot: TrackingSnapshot, to delivery: Delivery, now: Date,
                             options: Options = Options()) -> (delivery: Delivery, change: Change?) {
        var delivery = delivery
        var tracking = delivery.tracking ?? TrackingRecord()
        let before = tracking.status
        // The service sometimes loses a number's history for a while; what's known is kept.
        if snapshot.status != .unknown || before == .unknown {
            tracking.status = snapshot.status
        }
        if let detail = snapshot.detail {
            tracking.detail = detail
            tracking.location = snapshot.location
            tracking.eventTime = snapshot.eventTime
        }
        if !snapshot.events.isEmpty { tracking.events = Array(snapshot.events.prefix(TrackingRecord.maxEvents)) }
        if let carrier = snapshot.carrier { tracking.registeredCarrier = carrier }
        tracking.estimatedFrom = snapshot.estimatedFrom ?? tracking.estimatedFrom
        tracking.estimatedTo = snapshot.estimatedTo ?? tracking.estimatedTo
        tracking.lastMileCarrier = snapshot.lastMileCarrier ?? tracking.lastMileCarrier
        tracking.lastMileNumber = snapshot.lastMileNumber ?? tracking.lastMileNumber
        tracking.lastCheckedAt = now
        tracking.failureCount = 0
        tracking.problem = nil
        delivery.tracking = tracking

        if options.useCarrierEstimate, let from = snapshot.estimatedFrom,
           delivery.expected == nil || delivery.expectedIsFromCarrier {
            delivery.expected = ExpectedDate(from: from, to: snapshot.estimatedTo ?? from)
            delivery.expectedIsFromCarrier = true
        }
        if options.autoMarkDelivered, tracking.status == .delivered, delivery.deliveredAt == nil {
            delivery.deliveredAt = snapshot.eventTime ?? now
        }
        let after = tracking.status
        let change = after != before ? Change(deliveryID: delivery.id, from: before, to: after) : nil
        if change != nil || delivery.deliveredAt != nil { delivery.updatedAt = now }
        return (delivery, change)
    }

    /// The delivery after the service couldn't report on it.
    public static func apply(_ failure: TrackingFailure, to delivery: Delivery, now: Date) -> Delivery {
        var delivery = delivery
        var tracking = delivery.tracking ?? TrackingRecord()
        tracking.lastCheckedAt = now
        switch failure {
        case .noInfoYet:
            // Registered and waiting for the carrier's first word: not a failure.
            tracking.failureCount = 0
            tracking.problem = nil
        case .needsCarrier:
            tracking.problem = .needsCarrier
        case .needsPostcode:
            tracking.problem = .needsPostcode
            tracking.wantsPostcode = true
        case .notRegistered:
            // Registered again on the next pass.
            tracking.providerID = nil
            tracking.reference = nil
            tracking.registeredNumber = nil
        case .quotaExhausted:
            tracking.failureCount += 1
        case .rejected:
            tracking.problem = .rejected
            tracking.failureCount += 1
        }
        delivery.tracking = tracking
        return delivery
    }

    /// The delivery after a whole request failed (offline, the service down).
    public static func applyRequestFailure(to delivery: Delivery, now: Date) -> Delivery {
        var delivery = delivery
        var tracking = delivery.tracking ?? TrackingRecord()
        tracking.lastCheckedAt = now
        tracking.failureCount += 1
        delivery.tracking = tracking
        return delivery
    }

    /// The delivery once the service took its number.
    public static func registered(_ delivery: Delivery, outcome: RegistrationOutcome, providerID: String, now: Date) -> Delivery {
        var delivery = delivery
        var tracking = delivery.tracking ?? TrackingRecord()
        // A changed number starts over: the old number's history isn't this parcel's.
        if tracking.registeredNumber != outcome.number { tracking = TrackingRecord() }
        tracking.providerID = providerID
        tracking.reference = outcome.reference
        tracking.registeredNumber = outcome.number
        tracking.registeredCarrier = outcome.carrier
        tracking.registeredAt = now
        tracking.lastCheckedAt = nil
        tracking.failureCount = 0
        tracking.problem = nil
        delivery.tracking = tracking
        return delivery
    }
}

/// Which service follows which parcel, when there's a key for more than one.
public enum TrackingRouting {
    /// The service chosen in Settings first, then the others.
    public static func order(preferred: TrackingService) -> [TrackingService] {
        [preferred] + TrackingService.allCases.filter { $0 != preferred }
    }

    /// The service a new parcel is registered with: the preferred one while it has a key and
    /// nothing is wrong with its account, the next such one otherwise. With something wrong
    /// with every account, the first with a key, so there's one to say what's wrong. Nil
    /// without any key.
    public static func registrar(preferred: TrackingService, withKey: Set<TrackingService>,
                                 troubled: Set<TrackingService>) -> TrackingService? {
        let candidates = order(preferred: preferred).filter(withKey.contains)
        return candidates.first { !troubled.contains($0) } ?? candidates.first
    }

    /// The service new parcels go to when `service` can't take them.
    public static func fallback(for service: TrackingService, preferred: TrackingService,
                                withKey: Set<TrackingService>, troubled: Set<TrackingService>) -> TrackingService? {
        order(preferred: preferred).first { $0 != service && withKey.contains($0) && !troubled.contains($0) }
    }

    /// The service a delivery is registered with, while its key is still here. It stays
    /// there whatever is chosen in Settings: registering it elsewhere would use up another
    /// registration for a parcel that's already followed.
    public static func owner(of delivery: Delivery?, withKey: Set<TrackingService>) -> TrackingService? {
        guard let service = delivery?.tracking?.providerID.flatMap(TrackingService.init(rawValue:)),
              withKey.contains(service) else { return nil }
        return service
    }
}

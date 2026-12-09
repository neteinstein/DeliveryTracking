import Foundation

/// The groups the menu lists deliveries in, soonest first.
public enum DeliverySection: Int, CaseIterable, Sendable, Identifiable {
    case overdue, today, tomorrow, thisWeek, later, noDate, delivered

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .overdue: "Overdue"
        case .today: "Today"
        case .tomorrow: "Tomorrow"
        case .thisWeek: "This week"
        case .later: "Later"
        case .noDate: "No date yet"
        case .delivered: "Delivered"
        }
    }
}

/// Sorts deliveries by expected date and groups them for the menu.
public enum DeliveryPlanner {
    public struct Group: Equatable, Sendable, Identifiable {
        public let section: DeliverySection
        public let deliveries: [Delivery]
        public var id: Int { section.rawValue }
    }

    /// What the menu bar icon can show next to it.
    public struct Summary: Equatable, Sendable {
        /// Not delivered yet.
        public var active = 0
        /// Expected today, out for delivery or waiting at a pickup point.
        public var today = 0
        public var overdue = 0
        /// The soonest expected day still ahead, today included.
        public var next: DayStamp?
        /// Something needs a look: overdue, or the carrier reported a problem.
        public var needsAttention = false
    }

    /// Where a delivery belongs. A range counts as today while today is inside it, and as overdue
    /// once its last day has passed. Out for delivery and ready for pickup count as today
    /// whatever the date says: the parcel is here.
    public static func section(for delivery: Delivery, today: DayStamp, calendar: Calendar = .current) -> DeliverySection {
        if delivery.isDelivered { return .delivered }
        if delivery.status.isImminent { return .today }
        guard let expected = delivery.expected else { return .noDate }
        if expected.to < today { return .overdue }
        if expected.from <= today { return .today }
        let days = today.days(until: expected.from, calendar: calendar)
        if days == 1 { return .tomorrow }
        if days <= 7 { return .thisWeek }
        return .later
    }

    /// The deliveries grouped, sections in order and empty ones left out. Inside a section:
    /// by first expected day, then last, then title; delivered ones newest first.
    public static func groups(_ deliveries: [Delivery], today: DayStamp, calendar: Calendar = .current) -> [Group] {
        var bySection: [DeliverySection: [Delivery]] = [:]
        for delivery in deliveries {
            bySection[section(for: delivery, today: today, calendar: calendar), default: []].append(delivery)
        }
        return DeliverySection.allCases.compactMap { section in
            guard let items = bySection[section], !items.isEmpty else { return nil }
            let sorted = section == .delivered
                ? items.sorted { ($0.deliveredAt ?? .distantPast, $1.title) > ($1.deliveredAt ?? .distantPast, $0.title) }
                : items.sorted(by: comesFirst)
            return Group(section: section, deliveries: sorted)
        }
    }

    /// Every delivery still on its way, soonest first, those without a date last.
    public static func upcoming(_ deliveries: [Delivery]) -> [Delivery] {
        deliveries.filter { !$0.isDelivered }.sorted(by: comesFirst)
    }

    private static func comesFirst(_ a: Delivery, _ b: Delivery) -> Bool {
        switch (a.expected, b.expected) {
        case let (x?, y?):
            if x.from != y.from { return x.from < y.from }
            if x.to != y.to { return x.to < y.to }
        case (_?, nil): return true
        case (nil, _?): return false
        case (nil, nil): break
        }
        let order = a.title.localizedCaseInsensitiveCompare(b.title)
        if order != .orderedSame { return order == .orderedAscending }
        return a.createdAt < b.createdAt
    }

    public static func summary(_ deliveries: [Delivery], today: DayStamp, calendar: Calendar = .current) -> Summary {
        var summary = Summary()
        for delivery in deliveries where !delivery.isDelivered {
            summary.active += 1
            switch section(for: delivery, today: today, calendar: calendar) {
            case .today: summary.today += 1
            case .overdue:
                summary.overdue += 1
                summary.needsAttention = true
            default: break
            }
            if delivery.status == .exception { summary.needsAttention = true }
            if let expected = delivery.expected, expected.to >= today {
                let day = max(expected.from, today)
                summary.next = summary.next.map { min($0, day) } ?? day
            }
        }
        return summary
    }
}

/// Removes deliveries that arrived long enough ago.
public enum Retention {
    /// `deliveries` without those delivered more than `keepDays` days before `now`. nil keeps
    /// them all.
    public static func prune(_ deliveries: [Delivery], now: Date, keepDays: Int?) -> [Delivery] {
        guard let keepDays else { return deliveries }
        let cutoff = now.addingTimeInterval(-Double(max(keepDays, 0)) * 86_400)
        return deliveries.filter { delivery in
            guard let deliveredAt = delivery.deliveredAt else { return true }
            return deliveredAt >= cutoff
        }
    }
}

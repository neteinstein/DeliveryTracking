import Foundation

/// Works out which reminders should be waiting to fire, from the deliveries as they are now.
public enum NotificationPlanner {
    public struct Options: Equatable, Sendable {
        /// On the morning a delivery is expected.
        public var arrivingToday: Bool
        /// The morning after its last expected day, if it still hasn't come.
        public var overdue: Bool
        /// The hour and minute of the morning reminder.
        public var morningHour: Int
        public var morningMinute: Int

        public init(arrivingToday: Bool = true, overdue: Bool = true, morningHour: Int = 8, morningMinute: Int = 30) {
            self.arrivingToday = arrivingToday
            self.overdue = overdue
            self.morningHour = morningHour
            self.morningMinute = morningMinute
        }
    }

    public struct Planned: Equatable, Sendable, Identifiable {
        /// The same for the same reminder every time, so planning again replaces, not repeats.
        public let id: String
        public let deliveryID: UUID
        public let fireAt: Date
        public let title: String
        public let body: String
    }

    public static let idPrefix = "delivery."

    /// macOS keeps 64 pending notifications per app; the soonest win.
    public static let limit = 60

    /// The reminders still ahead of `now`, soonest first. `describe` gives a delivery's line of
    /// detail (shop and carrier), which only the app can name.
    public static func plan(_ deliveries: [Delivery], now: Date, options: Options, calendar: Calendar = .current,
                            title: (Delivery) -> String, detail: (Delivery) -> String?) -> [Planned] {
        var planned: [Planned] = []
        for delivery in deliveries where !delivery.isDelivered {
            guard let expected = delivery.expected else { continue }
            let name = title(delivery)
            let extra = detail(delivery)
            if options.arrivingToday,
               let fireAt = time(on: expected.from, hour: options.morningHour, minute: options.morningMinute, calendar: calendar),
               fireAt > now {
                let window = expected.isRange ? "Expected from today" : "Expected today"
                planned.append(Planned(id: "\(idPrefix)\(delivery.id.uuidString).arriving", deliveryID: delivery.id, fireAt: fireAt,
                                       title: name, body: [window, extra].compactMap { $0 }.joined(separator: " · ")))
            }
            if options.overdue,
               let fireAt = time(on: expected.to.adding(days: 1, calendar: calendar), hour: max(options.morningHour, 10),
                                 minute: 0, calendar: calendar),
               fireAt > now {
                planned.append(Planned(id: "\(idPrefix)\(delivery.id.uuidString).overdue", deliveryID: delivery.id, fireAt: fireAt,
                                       title: name, body: ["Hasn't arrived yet", extra].compactMap { $0 }.joined(separator: " · ")))
            }
        }
        return Array(planned.sorted { ($0.fireAt, $0.id) < ($1.fireAt, $1.id) }.prefix(limit))
    }

    private static func time(on day: DayStamp, hour: Int, minute: Int, calendar: Calendar) -> Date? {
        calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: hour, minute: minute))
    }
}

/// How a delivery's dates and codes are written out for people.
public enum DeliveryFormatting {
    /// "9 Dec", or "9–12 Dec" for a range within a month, "28 Dec – 3 Jan" across months.
    public static func text(for expected: ExpectedDate, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("d MMM")
        let from = formatter.string(from: expected.from.date(in: calendar))
        guard expected.isRange else { return from }
        let to = formatter.string(from: expected.to.date(in: calendar))
        if expected.from.year == expected.to.year, expected.from.month == expected.to.month {
            // The locale's own order for "9 Dec", with the range in place of the day.
            let day = String(expected.from.day)
            if let range = from.range(of: day) {
                return from.replacingCharacters(in: range, with: "\(expected.from.day)–\(expected.to.day)")
            }
        }
        return "\(from) – \(to)"
    }

    /// How long ago, in a few characters: "now", "12 min ago", "3 h ago", "2 days ago".
    public static func ago(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 90 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 86_400 { return "\(Int(seconds / 3600)) h ago" }
        let days = Int(seconds / 86_400)
        return days == 1 ? "yesterday" : "\(days) days ago"
    }

    /// A tracking number for the log: enough to tell which, not enough to track with.
    public static func redacted(_ code: String) -> String {
        guard code.count > 6 else { return "…" }
        return "\(code.prefix(2))…\(code.suffix(3))"
    }
}

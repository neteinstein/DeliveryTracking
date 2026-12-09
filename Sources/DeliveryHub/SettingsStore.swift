import Combine
import DeliveryHubCore
import Foundation

/// The app's settings, each saved to the defaults as it changes.
@MainActor
final class SettingsStore: ObservableObject {
    /// What the menu bar shows next to the icon.
    enum MenuBarStyle: String, CaseIterable, Identifiable {
        case icon, today, active, nextDate

        var id: Self { self }

        var title: String {
            switch self {
            case .icon: "Icon only"
            case .today: "How many arrive today"
            case .active: "How many are on the way"
            case .nextDate: "The next expected day"
            }
        }
    }

    /// How long a delivered parcel stays in the list. 0 keeps them all.
    static let keepChoices = [7, 14, 30, 90, 0]

    @Published var menuBarStyle: MenuBarStyle { didSet { defaults.set(menuBarStyle.rawValue, forKey: "menuBarStyle") } }
    @Published var keepDeliveredDays: Int { didSet { defaults.set(keepDeliveredDays, forKey: "keepDeliveredDays") } }
    /// The destination postcode, for the carriers that ask for one (GLS, Paack).
    @Published var defaultPostcode: String { didSet { defaults.set(defaultPostcode, forKey: "defaultPostcode") } }

    /// Ask the tracking service for statuses, when a key is set.
    @Published var tracksAutomatically: Bool { didSet { defaults.set(tracksAutomatically, forKey: "tracksAutomatically") } }
    /// The tracking service new parcels are followed with.
    @Published var trackingService: TrackingService { didSet { defaults.set(trackingService.rawValue, forKey: "trackingService") } }
    @Published var autoMarkDelivered: Bool { didSet { defaults.set(autoMarkDelivered, forKey: "autoMarkDelivered") } }
    @Published var usesCarrierEstimate: Bool { didSet { defaults.set(usesCarrierEstimate, forKey: "usesCarrierEstimate") } }

    @Published var notifiesArrivingToday: Bool { didSet { defaults.set(notifiesArrivingToday, forKey: "notifiesArrivingToday") } }
    @Published var notifiesStatusChanges: Bool { didSet { defaults.set(notifiesStatusChanges, forKey: "notifiesStatusChanges") } }
    @Published var notifiesOverdue: Bool { didSet { defaults.set(notifiesOverdue, forKey: "notifiesOverdue") } }

    /// Built-in carriers left out of the form's carrier list.
    @Published var hiddenCarrierIDs: Set<String> { didSet { defaults.set(Array(hiddenCarrierIDs).sorted(), forKey: "hiddenCarrierIDs") } }
    /// Tracking links the user put in place of a built-in carrier's, by carrier id.
    @Published var linkOverrides: [String: String] { didSet { defaults.set(linkOverrides, forKey: "carrierLinkOverrides") } }

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        menuBarStyle = defaults.string(forKey: "menuBarStyle").flatMap(MenuBarStyle.init) ?? .today
        keepDeliveredDays = defaults.object(forKey: "keepDeliveredDays") as? Int ?? 14
        defaultPostcode = defaults.string(forKey: "defaultPostcode") ?? ""
        tracksAutomatically = bool("tracksAutomatically", true)
        trackingService = defaults.string(forKey: "trackingService").flatMap(TrackingService.init) ?? .seventeenTrack
        autoMarkDelivered = bool("autoMarkDelivered", true)
        usesCarrierEstimate = bool("usesCarrierEstimate", true)
        notifiesArrivingToday = bool("notifiesArrivingToday", true)
        notifiesStatusChanges = bool("notifiesStatusChanges", true)
        notifiesOverdue = bool("notifiesOverdue", true)
        hiddenCarrierIDs = Set(defaults.stringArray(forKey: "hiddenCarrierIDs") ?? [])
        linkOverrides = defaults.dictionary(forKey: "carrierLinkOverrides") as? [String: String] ?? [:]
    }

    /// nil when delivered parcels are kept for good.
    var keepDays: Int? { keepDeliveredDays > 0 ? keepDeliveredDays : nil }

    var reminderOptions: NotificationPlanner.Options {
        NotificationPlanner.Options(arrivingToday: notifiesArrivingToday, overdue: notifiesOverdue)
    }

    var mergeOptions: TrackingMerge.Options {
        TrackingMerge.Options(autoMarkDelivered: autoMarkDelivered, useCarrierEstimate: usesCarrierEstimate)
    }
}

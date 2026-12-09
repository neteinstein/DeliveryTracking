import AppKit
import DeliveryHubCore
import UserNotifications

/// Posts macOS notifications: a parcel's change of status now, and reminders for the morning
/// it's expected. Asks for permission the first time there's one to show, not at launch, so
/// someone who never has any is never asked.
@MainActor
enum Notifier {
    /// A notification that waits for its time.
    struct Reminder {
        let id: String
        let title: String
        let body: String
        let fireAt: Date
    }

    /// Off in the demo, which must show nothing of its own.
    static var isEnabled = true

    private static var center: UNUserNotificationCenter? {
        // UNUserNotificationCenter needs a bundle; a bare `swift run` binary has none and crashes.
        guard isEnabled, Bundle.main.bundleIdentifier != nil else { return nil }
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil { center.delegate = ClickHandler.shared }
        return center
    }

    /// Whether notifications may be shown, asking the first time.
    private static func isAllowed(_ center: UNUserNotificationCenter) async -> Bool {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional: true
        case .notDetermined: (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        default: false
        }
    }

    /// Whether the user turned notifications off for the app in System Settings; nil when
    /// they haven't been asked yet (or there's no bundle to ask for).
    static func isDenied() async -> Bool? {
        guard let center else { return nil }
        switch await center.notificationSettings().authorizationStatus {
        case .denied: return true
        case .notDetermined: return nil
        default: return false
        }
    }

    /// Posts a notification now. `id` replaces an earlier one with the same id still on screen.
    /// With `opens`, clicking it opens that link (the parcel's tracking page).
    static func post(id: String, title: String, body: String, opens url: URL? = nil, sound: Bool = false) {
        guard let center else { return }
        Task {
            guard await isAllowed(center) else {
                AppLog.write("Delivery Hub: notifications aren't allowed, so \"\(title)\" wasn't shown")
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            if let url { content.userInfo = [ClickHandler.urlKey: url.absoluteString] }
            if sound { content.sound = .default }
            do {
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
            } catch {
                AppLog.write("Delivery Hub: couldn't post a notification: \(error)")
            }
        }
    }

    /// Replaces the reminders still waiting whose ids start with `prefix` by `reminders`.
    /// Permission is asked for only when there's a reminder to keep.
    static func schedule(prefix: String, _ reminders: [Reminder]) async {
        guard let center else { return }
        let waiting = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: waiting)
        guard !reminders.isEmpty, await isAllowed(center) else { return }
        for reminder in reminders {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireAt)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
            } catch {
                AppLog.write("Delivery Hub: couldn't plan a reminder: \(error)")
            }
        }
    }
}

/// Opens a notification's link when it's clicked, and shows notifications while Delivery Hub
/// is the active app (the menu open), which macOS otherwise holds back.
private final class ClickHandler: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ClickHandler()
    static let urlKey = "url"

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           let link = response.notification.request.content.userInfo[Self.urlKey] as? String,
           let url = URL(string: link) {
            DispatchQueue.main.async { NSWorkspace.shared.open(url) }
        }
        completionHandler()
    }
}

/// The app's notifications about deliveries: reminders planned from the list, and a note when
/// the tracking service reports a change.
@MainActor
enum DeliveryNotifications {
    private static var pending: Task<Void, Never>?

    /// Plans the reminders again whenever the deliveries or the notification settings change.
    static func start(store: DeliveryStore, settings: SettingsStore) {
        store.onChange = { [weak store, weak settings] in
            guard let store, let settings else { return }
            reschedule(store: store, settings: settings)
        }
        reschedule(store: store, settings: settings)
    }

    /// A moment after the last change, so a burst of them plans once.
    static func reschedule(store: DeliveryStore, settings: SettingsStore) {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            let catalog = store.catalog
            let planned = NotificationPlanner.plan(
                store.deliveries, now: Date(), options: settings.reminderOptions,
                title: { $0.displayTitle(originName: catalog.origin($0.originID)?.name) },
                detail: { delivery in
                    let names = [catalog.origin(delivery.originID)?.name, catalog.carrier(delivery.carrierID)?.name].compactMap { $0 }
                    return names.isEmpty ? nil : names.joined(separator: " · ")
                })
            await Notifier.schedule(prefix: NotificationPlanner.idPrefix, planned.map {
                Notifier.Reminder(id: $0.id, title: $0.title, body: $0.body, fireAt: $0.fireAt)
            })
        }
    }

    /// The tracking service reported a change. Only the ones worth interrupting for: on its
    /// way to the door, waiting to be picked up, arrived, or in trouble.
    static func statusChanged(_ delivery: Delivery, change: TrackingMerge.Change, catalog: Catalog) {
        guard [.outForDelivery, .readyForPickup, .delivered, .exception].contains(change.to) else { return }
        let carrier = catalog.carrier(delivery.carrierID)
        var parts = [change.to.title]
        if let carrier { parts.append(carrier.name) }
        if change.to == .readyForPickup, let code = delivery.pickupCode { parts.append("PIN \(code)") }
        var link: URL?
        if case .url(let url) = TrackingURLBuilder.link(carrier: carrier, code: delivery.trackingNumber, postcode: delivery.postcode) {
            link = url
        }
        Notifier.post(id: "status.\(delivery.id.uuidString)",
                      title: delivery.displayTitle(originName: catalog.origin(delivery.originID)?.name),
                      body: parts.joined(separator: " · "), opens: link, sound: true)
    }
}

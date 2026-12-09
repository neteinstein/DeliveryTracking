import AppKit
import DeliveryHubCore
import SwiftUI

/// Sample deliveries shown in place of the user's own, for screenshots and demos: set
/// `DELIVERY_HUB_DEMO` (or `DELIVERY_HUB_SNAPSHOTS`) in the environment. Nothing is read from or
/// written to the real deliveries file or the keychain, nothing is sent anywhere, and settings
/// go to a defaults domain of the demo's own.
@MainActor
final class Demo {
    static var isRequested: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["DELIVERY_HUB_DEMO"] != nil || environment["DELIVERY_HUB_SNAPSHOTS"] != nil
    }

    let defaults: UserDefaults

    init() {
        Self.removeSuitesOfEndedDemos()
        defaults = Self.defaults()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                               queue: .main) { _ in
            MainActor.assumeIsolated { Self.suites.forEach(Self.remove) }
        }
    }

    // MARK: - Settings

    /// Each demo keeps its settings in a suite named after its process, apart from the real
    /// app's and from other demos'.
    private static let suitePrefix = "org.neteinstein.deliveryhub.demo."
    private static let suiteName = suitePrefix + String(getpid())
    /// The suites this demo made, removed when it quits.
    private static var suites: Set<String> = []

    /// One of this demo's suites, empty the first time: its settings, or `name`'s. The update
    /// check is marked as just done, so a demo never asks GitHub.
    static func defaults(_ name: String? = nil) -> UserDefaults {
        let suite = name.map { "\(suiteName).\($0)" } ?? suiteName
        let isNew = suites.insert(suite).inserted
        if isNew {
            // Left by an earlier process with the same ID that didn't get to quit.
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        let defaults = UserDefaults(suiteName: suite)!
        if isNew { defaults.set(Date(), forKey: "updateCheck.lastChecked") }
        return defaults
    }

    /// The suites of demos that ended without quitting (killed, or crashed), and files the
    /// preferences daemon wrote after a demo quit.
    private static func removeSuitesOfEndedDemos() {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: preferences.path)) ?? []
        for file in files where file.hasPrefix(suitePrefix) && file.hasSuffix(".plist") {
            let suite = String(file.dropLast(".plist".count))
            let process = suite.dropFirst(suitePrefix.count).prefix { $0 != "." }
            guard let pid = pid_t(process), pid != getpid(), kill(pid, 0) == -1, errno == ESRCH else { continue }
            remove(suite)
        }
    }

    /// Emptying a suite leaves an empty file behind, one more per run, so the file goes too.
    private static func remove(_ suite: String) {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: preferences.appendingPathComponent(suite + ".plist"))
    }

    private static var preferences: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Preferences")
    }

    // MARK: - Sample deliveries

    /// The delivery whose details the screenshots show open.
    static let openID = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!

    /// A week of parcels around today: one late, two due today, and the rest further out.
    func library(now: Date = Date()) -> DeliveryLibrary {
        let today = DayStamp(now)
        func day(_ offset: Int) -> ExpectedDate { ExpectedDate(today.adding(days: offset)) }
        func ago(hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
        func record(_ number: String, carrier: Int?, _ status: TrackingStatus, _ events: [TrackingEvent],
                    lastMile: String? = nil) -> TrackingRecord {
            TrackingRecord(providerID: SeventeenTrack.id, registeredNumber: number, registeredCarrier: carrier,
                           registeredAt: ago(hours: 90), status: status, detail: events.first?.text,
                           location: events.first?.location, eventTime: events.first?.time, events: events,
                           lastMileCarrier: lastMile, lastCheckedAt: ago(hours: 0.08))
        }

        let deliveries = [
            Delivery(id: UUID(), title: "Desk lamp", originID: "worten", carrierID: "gls-pt", expected: day(-2),
                     trackingNumber: "50214873921", createdAt: ago(hours: 140),
                     tracking: record("50214873921", carrier: 100316, .inTransit, [
                         TrackingEvent(time: ago(hours: 52), text: "Parcel arrived at the depot", location: "Maia"),
                         TrackingEvent(time: ago(hours: 75), text: "Parcel handed to GLS", location: "Vila Nova de Gaia"),
                     ])),
            Delivery(id: Self.openID, title: "Mechanical keyboard", originID: "amazon", carrierID: "ctt-expresso",
                     expected: day(0), trackingNumber: "DA123456785PT", pickupCode: "4821",
                     notes: "Leave with the neighbour at 3B if I'm out", createdAt: ago(hours: 70),
                     tracking: record("DA123456785PT", carrier: 16101, .outForDelivery, [
                         TrackingEvent(time: ago(hours: 2.5), text: "Out for delivery", location: "Lisboa"),
                         TrackingEvent(time: ago(hours: 9), text: "Arrived at the delivery office", location: "Lisboa"),
                         TrackingEvent(time: ago(hours: 30), text: "Accepted by the carrier", location: "Madrid"),
                     ])),
            Delivery(id: UUID(), title: "Running shoes", originID: "zara", carrierID: "inpost", expected: day(0),
                     trackingNumber: "620018402391740022851364", pickupCode: "730194", notes: "Locker Colombo, floor 0",
                     createdAt: ago(hours: 60),
                     tracking: record("620018402391740022851364", carrier: 100598, .readyForPickup, [
                         TrackingEvent(time: ago(hours: 1.2), text: "Ready for pickup", location: "Lisboa"),
                         TrackingEvent(time: ago(hours: 20), text: "In transit to the locker", location: "Alverca"),
                     ])),
            Delivery(id: UUID(), title: "Phone case", originID: "temu", carrierID: "paack", expected: day(1),
                     trackingNumber: "PK74029183650", postcode: "1000-001", createdAt: ago(hours: 200),
                     tracking: record("PK74029183650", carrier: 100364, .inTransit, [
                         TrackingEvent(time: ago(hours: 6), text: "Arrived at the Lisbon hub", location: "Lisboa"),
                         TrackingEvent(time: ago(hours: 40), text: "Cleared customs", location: "Madrid"),
                     ])),
            Delivery(id: UUID(), title: "Cookbook", originID: "wook", carrierID: "ctt", expected: day(3),
                     notes: "Sent as registered mail", createdAt: ago(hours: 30)),
            Delivery(id: UUID(), title: "LED strips", originID: "aliexpress", carrierID: "cainiao",
                     expected: ExpectedDate(from: today.adding(days: 9), to: today.adding(days: 13)),
                     expectedIsFromCarrier: true, trackingNumber: "LP00612345678901", createdAt: ago(hours: 120),
                     tracking: record("LP00612345678901", carrier: 190271, .inTransit, [
                         TrackingEvent(time: ago(hours: 18), text: "Departed from the country of origin", location: "Shenzhen"),
                         TrackingEvent(time: ago(hours: 60), text: "Accepted by the carrier", location: "Shenzhen"),
                     ], lastMile: "CTT")),
            Delivery(id: UUID(), title: "Vacuum filter", originID: "ebay", createdAt: ago(hours: 20)),
            Delivery(id: UUID(), title: "USB-C hub", originID: "pcdiga", carrierID: "dpd-pt", expected: day(-3),
                     trackingNumber: "09981234567890", deliveredAt: ago(hours: 50), createdAt: ago(hours: 150)),
            Delivery(id: UUID(), title: "T-shirts", originID: "shein", carrierID: "ecoscooting", expected: day(-6),
                     deliveredAt: ago(hours: 130), createdAt: ago(hours: 300)),
        ]
        return DeliveryLibrary(deliveries: deliveries)
    }
}

/// Renders the menu, the form and every Settings pane to PNG files, in light and dark, then
/// quits. Run by `scripts/screenshots.sh` with `DELIVERY_HUB_SNAPSHOTS` set to the folder to
/// write to. Uses the sample deliveries, never the user's.
@MainActor
enum Snapshots {
    struct Context {
        let settings: SettingsStore
        let store: DeliveryStore
        let tracking: TrackingController
        let updates: UpdateChecker
        let defaults: UserDefaults
    }

    /// Set by the app at launch when screenshots were asked for.
    static var context: Context?

    static var folder: URL? {
        ProcessInfo.processInfo.environment["DELIVERY_HUB_SNAPSHOTS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func runIfRequested() {
        guard let folder, let context else { return }
        Task {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                await render(context, appearance: appearance, suffix: suffix, to: folder)
            }
            AppLog.write("Delivery Hub: screenshots written to \(folder.path)")
            NSApp.terminate(nil)
        }
    }

    private static func render(_ context: Context, appearance: NSAppearance.Name, suffix: String, to folder: URL) async {
        func environment<V: View>(_ view: V, store: DeliveryStore? = nil, updates: UpdateChecker? = nil) -> some View {
            view
                .environmentObject(context.settings)
                .environmentObject(store ?? context.store)
                .environmentObject(context.tracking)
                .environmentObject(updates ?? context.updates)
                .defaultAppStorage(context.defaults)
        }
        let state = MenuState.shared

        // The list, as it opens.
        Support.showsNudge = false
        state.expanded = []
        state.showsDelivered = false
        await shoot(environment(MenuDesk { MenuView() }), "menu-\(suffix)", appearance, to: folder)

        // A delivery opened for its codes and the carrier's news.
        state.expanded = [Demo.openID]
        await shoot(environment(MenuDesk { MenuView() }), "menu-details-\(suffix)", appearance, to: folder)
        state.expanded = []

        // The form, as after pasting a tracking number.
        var draft = DeliveryDraft()
        draft.title = "Espresso cups"
        draft.applyTracking("RR123456785PT", catalog: context.store.catalog)
        draft.originID = "el-corte-ingles"
        draft.pickupCode = "5530"
        draft.notes = "Pontos CTT, Rua Augusta 12"
        context.store.editor = draft
        await shoot(environment(MenuDesk { MenuView() }), "menu-form-\(suffix)", appearance, to: folder)
        context.store.editor = nil

        // Nothing on the way.
        let emptyStore = DeliveryStore(settings: context.settings, fileURL: nil, library: DeliveryLibrary())
        await shoot(environment(MenuDesk { MenuView() }, store: emptyStore), "menu-empty-\(suffix)", appearance, to: folder)

        // A newer version out, the delivered ones unfolded, and the ask for a donation.
        let updateDefaults = Demo.defaults("update")
        updateDefaults.set("99.0.0", forKey: "updateCheck.latestVersion")
        Support.showsNudge = true
        context.defaults.set(1.0, forKey: Support.firstRunKey)
        state.showsDelivered = true
        await shoot(environment(MenuDesk { MenuView() }, updates: UpdateChecker(defaults: updateDefaults)),
                    "menu-cards-\(suffix)", appearance, to: folder)
        Support.showsNudge = false
        state.showsDelivered = false

        await shoot(environment(MenuBarStrips(store: context.store)), "menu-bar-\(suffix)", appearance, to: folder)

        for pane in SettingsPane.allCases where pane != .logs {
            await shoot(environment(WindowFrame(title: pane.title) { SettingsView(fixedPane: pane) }),
                        "settings-\(pane.rawValue)-\(suffix)", appearance, to: folder)
        }

        // Live tracking with the other service chosen, which has no key yet.
        let chosen = context.settings.trackingService
        context.settings.trackingService = .ship24
        await shoot(environment(WindowFrame(title: SettingsPane.tracking.title) { SettingsView(fixedPane: .tracking) }),
                    "settings-tracking-ship24-\(suffix)", appearance, to: folder)
        context.settings.trackingService = chosen
    }

    /// Lays `view` out in a borderless window off screen, waits for its animations, and
    /// writes it to `<name>.png` at the screen's scale.
    private static func shoot<V: View>(_ view: V, _ name: String, _ appearance: NSAppearance.Name,
                                       to folder: URL, settle: Double = 1.2) async {
        // Drawn as in the window in front: sidebars and controls otherwise come out dimmed.
        let host = NSHostingView(rootView: view.environment(\.controlActiveState, .key))
        let size = host.fittingSize
        let window = SnapshotWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: max(size.width, 100),
                                                        height: max(size.height, 100)),
                                    styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setContentSize(host.fittingSize)
        // Not activating the app, and not made key: a run would otherwise take the keyboard
        // from whatever the user is typing in, once per screenshot.
        window.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(settle))
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(300))
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?
            .write(to: folder.appendingPathComponent(name + ".png"))
        window.orderOut(nil)
    }
}

/// A borderless window that says it's the key one without being it, so what it shows draws as
/// in the window in front (sidebars and controls otherwise come out dimmed) while the app
/// stays in the background.
private final class SnapshotWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

/// A desktop picture that isn't anyone's.
private struct Wallpaper: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.16, green: 0.33, blue: 0.62), Color(red: 0.45, green: 0.3, blue: 0.62),
                                Color(red: 0.86, green: 0.5, blue: 0.42)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// A slice of desktop under the menu bar, with the menu open below its icon.
private struct MenuDesk<Content: View>: View {
    @ViewBuilder let content: Content
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var store: DeliveryStore

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 14) {
                Spacer()
                MenuBarItemPreview(settings: settings, store: store, highlighted: true)
                Image(systemName: "wifi")
                Image(systemName: "battery.75percent")
                Text(Date(), format: .dateTime.weekday().day().month().hour().minute())
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(height: 28)
            .background(.black.opacity(0.22))
            HStack {
                Spacer()
                content
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.primary.opacity(0.15), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                    .padding(.trailing, 120)
            }
            Spacer(minLength: 48)
        }
        .frame(width: 640)
        .background(Wallpaper())
    }
}

/// The menu bar item as the menu bar draws it.
private struct MenuBarItemPreview: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var store: DeliveryStore
    var highlighted = false
    @StateObject private var clock = Clock()

    var body: some View {
        DeliveryHubApp.MenuBarLabel(settings: settings, store: store, clock: clock)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(highlighted ? Color.white.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 5))
    }
}

/// The menu bar item in each of the styles Settings offers.
private struct MenuBarStrips: View {
    @ObservedObject var store: DeliveryStore

    var body: some View {
        VStack(spacing: 12) {
            ForEach(SettingsStore.MenuBarStyle.allCases) { style in
                strip(style)
            }
        }
        .padding(20)
        .frame(width: 560)
        .background(Wallpaper())
    }

    private func strip(_ style: SettingsStore.MenuBarStyle) -> some View {
        let shown = SettingsStore(defaults: Demo.defaults("strip-\(style.rawValue)"))
        shown.menuBarStyle = style
        return HStack(spacing: 14) {
            Text(style.title).font(.system(size: 12)).opacity(0.8)
            Spacer()
            MenuBarItemPreview(settings: shown, store: store)
            Image(systemName: "wifi")
            Image(systemName: "battery.75percent")
            Text(Date(), format: .dateTime.weekday().day().month().hour().minute())
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// A window around a Settings pane: a title bar with its three buttons, on the desktop.
private struct WindowFrame<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(title).font(.system(size: 13, weight: .semibold))
                HStack(spacing: 8) {
                    Circle().fill(Color(red: 1, green: 0.37, blue: 0.34)).frame(width: 12, height: 12)
                    Circle().fill(Color(red: 1, green: 0.74, blue: 0.18)).frame(width: 12, height: 12)
                    Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25)).frame(width: 12, height: 12)
                    Spacer()
                }
                .padding(.leading, 13)
            }
            .frame(height: 36)
            .background(Color(nsColor: .windowBackgroundColor))
            Divider()
            content
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.primary.opacity(0.18), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
        .padding(40)
        .background(Wallpaper())
    }
}

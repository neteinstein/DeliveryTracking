import DeliveryHubCore
import SwiftUI

@main
struct DeliveryHubApp: App {
    @StateObject private var settings: SettingsStore
    @StateObject private var store: DeliveryStore
    @StateObject private var tracking: TrackingController
    @StateObject private var updates: UpdateChecker
    @StateObject private var clock = Clock()
    @StateObject private var menuBarItem = MenuBarItem.shared
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    /// Held until the process ends. See `InstanceLock`.
    private static var instanceLock: InstanceLock?
    /// The menu bar item's right-click menu, kept for as long as the app runs.
    private static var rightClickMenu: MenuBarRightClickMenu?

    init() {
        // The demo (sample deliveries, for screenshots) runs next to the real app and leaves
        // the real deliveries, settings, keychain and Applications folder alone.
        let demo = Demo.isRequested ? Demo() : nil
        if demo == nil {
            AppLog.start()
            Self.quitIfAlreadyRunning()
            Self.linkIntoApplicationsOnce()
        } else {
            Notifier.isEnabled = false
        }
        let settings = SettingsStore(defaults: demo?.defaults ?? .standard)
        let store = DeliveryStore(settings: settings, fileURL: demo == nil ? DeliveryStore.defaultFileURL : nil,
                                  library: demo?.library())
        let tracking = TrackingController(
            store: store, settings: settings,
            secrets: demo == nil ? KeychainStore(service: "org.neteinstein.deliveryhub") : MemorySecretStore(),
            transport: URLSessionTransport(), defaults: demo?.defaults ?? .standard, runs: demo == nil)
        let updates = UpdateChecker(defaults: demo?.defaults ?? .standard)
        _settings = StateObject(wrappedValue: settings)
        _store = StateObject(wrappedValue: store)
        _tracking = StateObject(wrappedValue: tracking)
        _updates = StateObject(wrappedValue: updates)
        Self.rightClickMenu = MenuBarRightClickMenu(store: store, settings: settings, tracking: tracking)
        if let demo {
            tracking.showSample()
            if Snapshots.folder != nil {
                Snapshots.context = .init(settings: settings, store: store, tracking: tracking, updates: updates,
                                          defaults: demo.defaults)
                // Screenshots need no menu bar icon of their own.
                MenuBarItem.shared.isInserted = false
            }
        } else {
            DeliveryNotifications.start(store: store, settings: settings)
        }
    }

    /// A copy already running would write the same deliveries file and ask the tracking
    /// service twice: an "Open at login" item next to a `brew services` one, or a source build
    /// next to a Homebrew one. Every copy shares the lock file, so a later one quits here,
    /// before it reads or shows anything. Unless the one running is an older version: then this
    /// copy has it quit and carries on, so starting the app after an update is all it takes to
    /// run the new version. If the lock can't be taken at all, running beats not running.
    private static func quitIfAlreadyRunning() {
        guard instanceLock == nil else { return }
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("org.neteinstein.deliveryhub/instance.lock")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        do {
            guard let lock = try InstanceLock.acquire(at: url) ?? takeOver(at: url, version: version) else {
                AppLog.write("Delivery Hub is already running, so this copy quits.")
                AppDelegate.askRunningCopyToShowMenuBarItem()
                exit(0)
            }
            // For the next copy to start, which takes over only from an older one.
            lock.record(InstanceLock.Holder(pid: getpid(), version: version))
            instanceLock = lock
        } catch {
            AppLog.write("Delivery Hub couldn't check for another running copy, so it runs anyway: \(error)")
        }
    }

    /// Has an older copy holding the lock quit, and takes the lock once it's gone. nil when
    /// the running copy is as new as this one, can't be found, or won't go.
    private static func takeOver(at url: URL, version: String) throws -> InstanceLock? {
        let others = NSRunningApplication
            .runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != getpid() }
        // The lock file outlives the copy that wrote it, so only a holder still running counts.
        guard let holder = InstanceLock.holder(at: url), others.contains(where: { $0.processIdentifier == holder.pid }),
              InstanceLock.replaces(holder, version: version) else { return nil }
        let old = others.filter { $0.processIdentifier == holder.pid }
        AppLog.write("Delivery Hub \(version) takes over from the \(holder.version) copy that was running.")

        // Asked to quit first, so it saves what's open; ended if it hasn't after a while (a
        // dialog left open keeps it from quitting).
        old.forEach { $0.terminate() }
        if let lock = try acquire(at: url, within: 5) { return lock }
        old.forEach { $0.forceTerminate() }
        return try acquire(at: url, within: 3)
    }

    /// Tries for the lock until it's free or `seconds` have passed.
    private static func acquire(at url: URL, within seconds: TimeInterval) throws -> InstanceLock? {
        let deadline = Date().addingTimeInterval(seconds)
        while true {
            if let lock = try InstanceLock.acquire(at: url) { return lock }
            guard Date() < deadline else { return nil }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    /// A Homebrew install links itself into ~/Applications, through the opt path so the link
    /// follows upgrades. Skipped when /Applications already has the app, say a link an admin
    /// made. Only once: a link the user removes stays removed. If it fails, the next launch
    /// tries again.
    private static func linkIntoApplicationsOnce() {
        let defaults = UserDefaults.standard
        let key = "linkedIntoApplications"
        let fileManager = FileManager.default
        guard !defaults.bool(forKey: key),
              let target = ApplicationsLink.homebrewOptBundle(
                  forResolvedBundle: Bundle.main.bundleURL.resolvingSymlinksInPath()
              ),
              fileManager.fileExists(atPath: target.path)
        else { return }
        let home = fileManager.urls(for: .applicationDirectory, in: .userDomainMask)[0]
        let system = fileManager.urls(for: .applicationDirectory, in: .localDomainMask)[0]
        do {
            if try ApplicationsLink.ensure(linkTo: target, in: home, unlessIn: [system]) == .created {
                AppLog.write("Delivery Hub linked itself into \(home.path).")
            }
            defaults.set(true, forKey: key)
        } catch {
            AppLog.write("Delivery Hub couldn't link itself into \(home.path): \(error)")
        }
    }

    /// The icon in the menu bar: a parcel, filled when something is due today, and next to it
    /// what Settings chose: how many arrive today, how many are on the way, or the next
    /// expected day. `Clock` keeps it right as the days pass. Not a TimelineView: in a menu bar
    /// label it re-renders the button in an endless loop and the app hangs at launch.
    struct MenuBarLabel: View {
        @ObservedObject var settings: SettingsStore
        @ObservedObject var store: DeliveryStore
        @ObservedObject var clock: Clock
        @Environment(\.openSettings) private var openSettings

        var body: some View {
            // The label is always there, so the right-click menu can open Settings before
            // the popover has ever been shown.
            let _ = AppCommands.openSettings = { [openSettings] in openSettings() }
            let today = DayStamp(clock.now)
            let summary = DeliveryPlanner.summary(store.deliveries, today: today)
            let symbol = summary.today > 0 ? "shippingbox.fill" : "shippingbox"
            if let text = Self.text(for: settings.menuBarStyle, summary: summary, today: today) {
                HStack(spacing: 3) {
                    Image(systemName: symbol)
                    Text(text)
                }
            } else {
                Image(systemName: symbol)
            }
        }

        /// What goes next to the icon; nil when there's nothing worth the room.
        static func text(for style: SettingsStore.MenuBarStyle, summary: DeliveryPlanner.Summary, today: DayStamp) -> String? {
            switch style {
            case .icon:
                return nil
            case .today:
                return summary.today > 0 ? "\(summary.today) today" : nil
            case .active:
                return summary.active > 0 ? "\(summary.active)" : nil
            case .nextDate:
                guard let next = summary.next else { return nil }
                switch today.days(until: next) {
                case 0: return "Today"
                case 1: return "Tomorrow"
                default: return DeliveryFormatting.text(for: ExpectedDate(next))
                }
            }
        }
    }

    var body: some Scene {
        MenuBarExtra(isInserted: $menuBarItem.isInserted) {
            MenuView()
                .environmentObject(settings)
                .environmentObject(store)
                .environmentObject(tracking)
                .environmentObject(updates)
        } label: {
            MenuBarLabel(settings: settings, store: store, clock: clock)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(settings)
                .environmentObject(store)
                .environmentObject(tracking)
                .environmentObject(updates)
        }
    }
}

/// Whether the menu bar icon is in the menu bar, as the `MenuBarExtra`'s binding. Without a
/// binding, SwiftUI quits the app when the icon is removed: hidden in System Settings › Menu Bar,
/// or ⌘-dragged out. With it the app keeps running (statuses, reminders) without the icon, and
/// opening the app again puts the icon back.
@MainActor
final class MenuBarItem: ObservableObject {
    static let shared = MenuBarItem()

    /// Publishes only real changes: SwiftUI writes the binding back while it updates the scene,
    /// and publishing every write re-renders the scene, which writes it again, without end.
    var isInserted: Bool {
        get { inserted }
        set {
            guard newValue != inserted else { return }
            objectWillChange.send()
            inserted = newValue
            AppLog.write(newValue
                  ? "Delivery Hub's menu bar icon is back."
                  : "Delivery Hub's menu bar icon was removed. The app keeps running; open it again to bring the icon back.")
        }
    }

    private var inserted = true
}

/// Puts the menu bar icon back when the app is opened again while it runs.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Posted by a later copy as it quits, so opening the app again works whichever way it was
    /// started.
    nonisolated private static let showMenuBarItem = Notification.Name("org.neteinstein.deliveryhub.showMenuBarItem")

    nonisolated static func askRunningCopyToShowMenuBarItem() {
        DistributedNotificationCenter.default().postNotificationName(
            showMenuBarItem, object: nil, userInfo: nil, deliverImmediately: true
        )
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Snapshots.runIfRequested()
        guard !Demo.isRequested else { return }
        Support.recordFirstRun()
        DistributedNotificationCenter.default().addObserver(
            forName: Self.showMenuBarItem, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { MenuBarItem.shared.isInserted = true }
        }
    }

    /// Opening the app while it runs: Finder, Spotlight or `open`.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MenuBarItem.shared.isInserted = true
        return true
    }
}

/// The current minute, for the menu bar label. Ticks on the minute, so what it shows changes
/// when the day does, and the label redraws at most once a minute.
@MainActor
final class Clock: ObservableObject {
    @Published private(set) var now = Clock.minute(of: Date())
    private var timer: Timer?

    init() {
        // On the main run loop, so the block runs on the main actor; in the common modes, so
        // it keeps ticking while the menu is open.
        let timer = Timer(fire: now + 60, interval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func refresh() {
        let minute = Self.minute(of: Date())
        if minute != now { now = minute }
    }

    /// `date` with its seconds dropped.
    private static func minute(of date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60)
    }
}

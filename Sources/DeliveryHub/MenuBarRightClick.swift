import AppKit
import DeliveryHubCore

/// The menu bar item's right-click menu: add a delivery, open the page of one of the next few,
/// refresh, Settings and Quit, without opening the popover.
///
/// `MenuBarExtra` has no right-click menu of its own, and opens its window on any click. So a
/// right-click (or Control-click) on the app's own status bar window is caught before it gets
/// there, and this menu pops up under the item instead.
@MainActor
final class MenuBarRightClickMenu: NSObject {
    private let store: DeliveryStore
    private let settings: SettingsStore
    private let tracking: TrackingController
    private var monitor: Any?

    init(store: DeliveryStore, settings: SettingsStore, tracking: TrackingController) {
        self.store = store
        self.settings = settings
        self.tracking = tracking
        super.init()
        // A local monitor sees only this app's events, so only our own menu bar item.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
            guard event.type == .rightMouseDown || event.modifierFlags.contains(.control) else { return event }
            let windowNumber = event.windowNumber
            let shown = MainActor.assumeIsolated { self?.popUp(inWindowNumber: windowNumber) ?? false }
            return shown ? nil : event
        }
    }

    /// Pops the menu up under the menu bar item, if the window is the item's. False otherwise.
    private func popUp(inWindowNumber number: Int) -> Bool {
        guard let window = NSApp.window(withWindowNumber: number), AppCommands.isStatusItem(window),
              let view = window.contentView else { return false }
        menu().popUp(positioning: nil, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 5 : -5), in: view)
        return true
    }

    private func menu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item("Add Delivery…", #selector(add)))
        let paste = item("Add From Clipboard", #selector(addFromClipboard))
        paste.toolTip = "Starts a delivery with the tracking number or tracking link you copied"
        menu.addItem(paste)

        let next = DeliveryPlanner.upcoming(store.deliveries).prefix(5)
        if !next.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: "Next deliveries"))
            for delivery in next {
                var title = delivery.displayTitle(originName: store.catalog.origin(delivery.originID)?.name)
                if let expected = delivery.expected { title = "\(DeliveryFormatting.text(for: expected)) · \(title)" }
                let entry: NSMenuItem
                if case .url(let url) = AppCommands.trackingPage(for: delivery, catalog: store.catalog, settings: settings) {
                    entry = item(title, #selector(open(_:)))
                    entry.representedObject = url
                    entry.toolTip = "Opens its tracking page"
                } else {
                    entry = item(title, #selector(showMenu))
                }
                menu.addItem(entry)
            }
        }

        menu.addItem(.separator())
        if tracking.isOn {
            menu.addItem(item("Check for News Now", #selector(refresh)))
        }
        menu.addItem(item("Settings…", #selector(showSettings)))
        menu.addItem(item("Quit Delivery Hub", #selector(quit)))
        return menu
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func add() {
        store.startAdding()
        AppCommands.openMenu()
    }

    /// Read only now, on the user's own click: macOS tells them when an app reads the
    /// clipboard unasked.
    @objc private func addFromClipboard() {
        store.startAdding(trackingText: Clipboard.trackingText)
        AppCommands.openMenu()
    }

    @objc private func open(_ item: NSMenuItem) {
        guard let url = item.representedObject as? URL else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func showMenu() {
        AppCommands.openMenu()
    }

    @objc private func refresh() {
        Task { await tracking.refresh(force: true) }
    }

    @objc private func showSettings() {
        // The action that opens Settings comes from a view; until one has been shown, the
        // menu is the way in.
        if AppCommands.openSettings == nil { return AppCommands.openMenu() }
        AppCommands.showSettings()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

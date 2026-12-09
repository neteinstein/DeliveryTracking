import AppKit
import DeliveryHubCore
import SwiftUI

/// The popover shown from the menu bar icon: the deliveries by expected day, or the form for
/// one of them, and the footer.
struct MenuView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var store: DeliveryStore
    @EnvironmentObject private var tracking: TrackingController
    @EnvironmentObject private var updates: UpdateChecker
    @Environment(\.openSettings) private var openSettings
    @AppStorage(Support.firstRunKey) private var supportFirstRun = 0.0
    @AppStorage(Support.putAwayKey) private var supportPutAway = 0.0
    @AppStorage(Support.stoppedKey) private var supportStopped = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.editor != nil {
                DeliveryEditor()
            } else {
                // A TimelineView is fine in the menu; only in the menu bar label does it loop.
                TimelineView(.everyMinute) { context in
                    let today = DayStamp(context.date)
                    VStack(alignment: .leading, spacing: 10) {
                        header(today: today)
                        DeliveryListView(today: today)
                    }
                }
                problemCards
                if Support.nudgeIsDue(now: Date(), firstRun: supportFirstRun, putAway: supportPutAway, stopped: supportStopped) {
                    supportCard
                }
            }

            Divider()
            footer
        }
        .padding(14)
        .frame(width: 360)
        .hoverTips()
        // The menu window's own material lets a white window behind it wash the text out; the
        // window background, nearly opaque, keeps it readable while still hinting at the desktop.
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.92).ignoresSafeArea())
        .background(WindowTopAnchor())
        .onAppear {
            AppCommands.openSettings = { openSettings() }
            // Opening the menu is a good moment for news, when the last is a while old.
            if let last = tracking.lastRefresh, Date().timeIntervalSince(last) < 600 { return }
            tracking.refreshSoon(after: 0.3)
        }
    }

    // MARK: - Header

    private func header(today: DayStamp) -> some View {
        let summary = DeliveryPlanner.summary(store.deliveries, today: today)
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Deliveries").font(.headline)
                Text(Self.subtitle(summary))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                store.startAdding()
            } label: {
                Label("Add", systemImage: "plus")
            }
            .buttonStyle(PillButtonStyle())
            .keyboardShortcut("n")
            .help("Add a delivery (⌘N)")
        }
    }

    private static func subtitle(_ summary: DeliveryPlanner.Summary) -> String {
        guard summary.active > 0 else { return "Nothing on the way" }
        var parts = ["\(summary.active) on the way"]
        if summary.today > 0 { parts.append("\(summary.today) today") }
        if summary.overdue > 0 { parts.append("\(summary.overdue) overdue") }
        return parts.joined(separator: " · ")
    }

    // MARK: - Cards

    /// What needs the user: a file that couldn't be used, a key that stopped working, parcels
    /// the tracking service wants more for.
    @ViewBuilder
    private var problemCards: some View {
        switch store.loadProblem {
        case .newerVersion:
            card("exclamationmark.triangle.fill", .orange,
                 "These deliveries were saved by a newer Delivery Hub",
                 "Changes made here aren't saved. Update to carry on.") {
                Button("Update…") { AppCommands.showSettings(at: .about) }
            }
        case .corrupt(let keptAs):
            card("exclamationmark.triangle.fill", .orange,
                 "The deliveries file couldn't be read",
                 keptAs.map { "A new one was started. The old one is kept as \($0)." } ?? "A new one was started.") {
                Button("Show in Finder") { store.revealFile() }
            }
        case nil:
            EmptyView()
        }

        if settings.tracksAutomatically {
            ForEach(tracking.problems, id: \.service) { service, problem in
                switch problem {
                case .invalidKey:
                    card("key.slash", .orange, "\(service.name) no longer accepts your key",
                         "The parcels it follows stopped updating. Paste the key again from your \(service.name) account.") {
                        Button("Open Settings") { AppCommands.showSettings(at: .tracking) }
                    }
                case .quotaExhausted:
                    // With another service to take the new ones, nothing needs doing.
                    if !tracking.hasFallback(for: service) {
                        let text = tracking.exhaustedText(service)
                        card("gauge.with.dots.needle.0percent", .orange, text.title, text.detail) {
                            Button("Open Settings") { AppCommands.showSettings(at: .tracking) }
                        }
                    }
                case .keychain(let message):
                    card("lock.trianglebadge.exclamationmark", .orange, "The \(service.name) key couldn't be read",
                         message) {
                        Button("Try Again") { tracking.refreshSoon(after: 0, force: true) }
                    }
                }
            }

            let needPostcode = tracking.isOn ? store.deliveries.filter {
                !$0.isDelivered && $0.autoTrack && $0.tracking?.problem == .needsPostcode
            }.count : 0
            if needPostcode > 0 {
                card("mappin.and.ellipse", .orange,
                     needPostcode == 1 ? "A delivery needs your postcode" : "\(needPostcode) deliveries need your postcode",
                     "Their carrier only answers with the destination postcode. Set yours once in Settings.") {
                    Button("Open Settings") { AppCommands.showSettings(at: .general) }
                }
            }
        }
    }

    private func card<Actions: View>(_ symbol: String, _ color: Color, _ title: String, _ text: String,
                                     @ViewBuilder actions: () -> Actions) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .font(.system(size: 13))
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(text)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack { actions() }
                    .controlSize(.small)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(color.opacity(0.3), lineWidth: 0.5))
    }

    /// Now and then, a gentle ask for a donation; see `SupportNudge` for when.
    private var supportCard: some View {
        card("heart.fill", .pink, "Enjoying Delivery Hub?",
             "It's free and open source. If it saves you time, a donation helps keep it going.") {
            Button("Donate") { Support.donate() }
            Button("Later") { supportPutAway = Date().timeIntervalSince1970 }
            Button("Don't Ask Again") { supportStopped = true }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 2) {
            statusText
            Spacer()
            if let latest = updates.available {
                IconButton("arrow.down.circle.fill", help: "Update to version \(latest.version)", tint: .accentColor) {
                    confirmUpdate(to: latest)
                }
            }
            IconButton("heart", help: "Support Delivery Hub") {
                Support.donate()
            }
            if tracking.isOn {
                IconButton("arrow.triangle.2.circlepath", help: "Check for news now (⌘R)", shortcut: "r") {
                    Task { await tracking.refresh(force: true) }
                }
                .disabled(tracking.isRefreshing)
            }
            IconButton("gearshape", help: "Settings… (⌘,)", shortcut: ",") {
                AppCommands.showSettings()
            }
            IconButton("power", help: "Quit Delivery Hub (⌘Q)", shortcut: "q", action: confirmQuit)
        }
    }

    /// When the carriers were last asked, or the way to turn that on.
    @ViewBuilder
    private var statusText: some View {
        if tracking.isOn {
            TimelineView(.everyMinute) { context in
                Group {
                    if tracking.isRefreshing {
                        Text("Checking for news…")
                    } else if let error = tracking.lastError {
                        Text(error).help(error)
                    } else if let last = tracking.lastRefresh {
                        Text("Updated \(DeliveryFormatting.ago(last, now: context.date))")
                    } else {
                        Text("Live tracking is on")
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.leading, 4)
            }
        } else if !tracking.hasAnyKey {
            Button {
                AppCommands.showSettings(at: .tracking)
            } label: {
                Text("Set up live tracking…")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHandCursor()
            .help("Have Delivery Hub fetch each parcel's status, with a 17TRACK or Ship24 key of your own")
        }
    }

    /// Quits once the user confirms, so a stray click next to Settings doesn't end the
    /// reminders. An alert of its own rather than a SwiftUI dialog: the menu window closes as
    /// soon as anything else takes focus, and would take a dialog of its own with it.
    private func confirmQuit() {
        // After the click is handled, so the menu has closed and the alert comes to the front.
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Quit Delivery Hub?"
            alert.informativeText = "Statuses stop updating, and the menu bar no longer shows what arrives today, until you open it again."
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                NSApp.terminate(nil)
            }
        }
    }

    /// Asks first, like Quit, then runs the update in Terminal. A source build moved out of its
    /// clone can't update by itself, so Settings shows how instead.
    private func confirmUpdate(to latest: UpdateCheck.Latest) {
        if UpdateChecker.isDownloadInstall { return confirmDownload(of: latest) }
        guard UpdateChecker.canUpdateInTerminal else { return AppCommands.showSettings(at: .general) }
        let current = updates.currentVersion
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Update Delivery Hub to version \(latest.version)?"
            alert.informativeText = "You have version \(current). " + UpdateChecker.updateSummary
            alert.addButton(withTitle: "Update")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            Task { @MainActor in
                do {
                    try await UpdateChecker.updateInTerminal()
                } catch {
                    NSAlert(error: error).runModal()
                }
            }
        }
    }

    /// A copy installed from the disk image updates by downloading the new one.
    private func confirmDownload(of latest: UpdateCheck.Latest) {
        let current = updates.currentVersion
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Download Delivery Hub \(latest.version)?"
            alert.informativeText = "You have version \(current). " + UpdateChecker.downloadSummary
            alert.addButton(withTitle: "Download")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            NSWorkspace.shared.open(UpdateChecker.downloadDMG)
        }
    }
}

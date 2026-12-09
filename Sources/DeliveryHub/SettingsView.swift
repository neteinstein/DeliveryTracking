import AppKit
import DeliveryHubCore
import ServiceManagement
import SwiftUI

/// Settings, one pane per part of the app, picked from a sidebar.
struct SettingsView: View {
    @EnvironmentObject private var tracking: TrackingController
    /// The pane shown, kept between openings. The menu sets it to open Settings at a given pane.
    @AppStorage(SettingsPane.defaultsKey) private var pane: SettingsPane = .general
    /// Logs is listed only while debug logging is on.
    @AppStorage(AppLog.enabledKey) private var logging = false
    /// Shows this pane whatever was left open: for the README's screenshots, which mustn't
    /// wait for the saved pane to reach the view.
    var fixedPane: SettingsPane?

    private var shown: SettingsPane { fixedPane ?? (pane == .logs && !logging ? .general : pane) }

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases.filter { $0 != .logs || logging },
                 selection: Binding(get: { shown }, set: { if let picked = $0 { pane = picked } })) { pane in
                HStack(spacing: 4) {
                    Label {
                        Text(pane.title)
                    } icon: {
                        Image(systemName: pane.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(pane.color.gradient, in: RoundedRectangle(cornerRadius: 5))
                    }
                    Spacer(minLength: 0)
                    if pane == .tracking, !tracking.problems.isEmpty {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                    }
                }
                .tag(pane)
            }
            .navigationSplitViewColumnWidth(215)
            .frame(minWidth: 215)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            shown.content
                .navigationTitle(shown.title)
        }
        .frame(width: 780, height: 540)
        .toggleStyle(AccentSwitchStyle())
        // Not while rendering the README's screenshots, which must leave the user's app in front.
        .onAppear { if Snapshots.folder == nil { NSApp.activate(ignoringOtherApps: true) } }
    }
}

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, tracking, carriers, notifications, about, logs

    /// Where the shown pane is kept.
    static let defaultsKey = "settingsPane"

    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .tracking: "Live tracking"
        case .carriers: "Carriers & shops"
        case .notifications: "Notifications"
        case .about: "About"
        case .logs: "Logs"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .tracking: "dot.radiowaves.left.and.right"
        case .carriers: "shippingbox.fill"
        case .notifications: "bell.fill"
        case .about: "info"
        case .logs: "doc.text.magnifyingglass"
        }
    }

    var color: Color {
        switch self {
        case .general, .about: .gray
        case .tracking: .blue
        case .carriers: .orange
        case .notifications: .red
        case .logs: .brown
        }
    }

    @MainActor @ViewBuilder
    var content: some View {
        switch self {
        case .general: GeneralTab()
        case .tracking: TrackingTab()
        case .carriers: CarriersTab()
        case .notifications: NotificationsTab()
        case .about: AboutTab()
        case .logs: LogsTab()
        }
    }
}

// MARK: - General

private struct GeneralTab: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var store: DeliveryStore
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            UpdateBanner()

            Section("Menu bar") {
                Picker("Next to the icon", selection: $settings.menuBarStyle) {
                    ForEach(SettingsStore.MenuBarStyle.allCases) { Text($0.title).tag($0) }
                }
            }

            Section {
                Picker("Keep delivered parcels for", selection: $settings.keepDeliveredDays) {
                    ForEach(SettingsStore.keepChoices, id: \.self) { days in
                        Text(days == 0 ? "Always" : "\(days) days").tag(days)
                    }
                }
                TextField("Your postcode", text: $settings.defaultPostcode, prompt: Text("1000-001"))
                LabeledContent("Deliveries file") {
                    Button("Show in Finder") { store.revealFile() }
                }
            } header: {
                Text("Deliveries")
            } footer: {
                Text("GLS and Paack only show a parcel with the destination postcode. Yours is used for every delivery that doesn't have its own. Everything is kept in one file on this Mac, PINs included.")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section("Startup") {
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Live tracking

private struct TrackingTab: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var tracking: TrackingController
    @Environment(\.openURL) private var openURL
    @State private var key = ""
    @State private var isWorking = false
    /// What Save or Test said: an error, or that all is well.
    @State private var message: String?
    @State private var messageIsError = false

    /// The service whose key and allowance are shown: the one new parcels go to.
    private var service: TrackingService { settings.trackingService }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Delivery Hub can ask a tracking service where each parcel is, and show its status, the carrier's estimated day and who delivers the last mile.")
                    Text("It uses an account of your own at 17TRACK or Ship24. Each parcel followed uses one registration of the account's allowance, and checking its status afterwards is free. Without a key everything else works: you set the dates and open the carriers' pages yourself.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                Picker("Follow new parcels with", selection: $settings.trackingService) {
                    ForEach(TrackingService.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(isWorking)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(allowance)
                    if let routing { Text(routing) }
                }
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section("\(service.name) key") {
                if tracking.hasKey(service) {
                    LabeledContent("Key") {
                        HStack {
                            Label("Saved in your keychain", systemImage: "checkmark.seal.fill")
                                .foregroundStyle(.green)
                            Button("Test") {
                                let service = service
                                run { await tracking.checkKey(service) }
                            }
                            Button("Remove", role: .destructive) {
                                tracking.removeKey(service)
                                message = nil
                            }
                        }
                        .disabled(isWorking)
                    }
                    if let quota = tracking.quota(service) {
                        LabeledContent(service.renewsMonthly ? "Parcels left this month" : "Registrations left",
                                       value: quota.isUnlimited ? "No limit" : "\(quota.remaining) of \(quota.total)")
                        if let renewal = tracking.renewal(service) {
                            LabeledContent("Starts over", value: renewal)
                        }
                    }
                } else {
                    SecureField("API key", text: $key, prompt: Text("Paste the key from your \(service.name) account"))
                        .onSubmit(save)
                    HStack {
                        Button("Get a \(service.name) key…") { openURL(service.accountPage) }
                        Spacer()
                        if isWorking { ProgressView().controlSize(.small) }
                        Button("Save", action: save)
                            .disabled(key.trimmedOrNil == nil || isWorking)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                if let message {
                    Label(message, systemImage: messageIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(messageIsError ? .orange : .green)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let problem = problemText {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section {
                Toggle("Fetch delivery statuses automatically", isOn: $settings.tracksAutomatically)
                Toggle("Mark a parcel as delivered when its carrier says so", isOn: $settings.autoMarkDelivered)
                Toggle("Use the carrier's estimated day when I haven't set one", isOn: $settings.usesCarrierEstimate)
            } footer: {
                Text("Only the tracking number is sent to the tracking service, with the postcode for the carriers that need it. Names, shops, PINs and notes never leave this Mac. Each delivery has its own switch in its form.")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(!tracking.hasAnyKey)
        }
        .formStyle(.grouped)
        .onChange(of: settings.trackingService) {
            // The other service's key and what was said about it.
            key = ""
            message = nil
        }
    }

    /// What an account at the chosen service allows.
    private var allowance: String {
        switch service {
        case .seventeenTrack:
            "A 17TRACK API account starts with free registrations (200 when this was written), given once and not renewed. Signing up asks for a few details about a company."
        case .ship24:
            "Ship24's free plan follows 10 parcels a month (when this was written), and starts over every month. The key works once a plan is chosen in its dashboard."
        }
    }

    /// Where parcels go when it isn't simply to the chosen service.
    private var routing: String? {
        let others = TrackingService.allCases.filter { $0 != service && tracking.hasKey($0) }
        guard let other = others.first else { return nil }
        if !tracking.hasKey(service) {
            return "Until \(service.name) has a key, new parcels go to \(other.name)."
        }
        return "Parcels \(other.name) already follows stay with it, so none is counted twice."
    }

    private var problemText: String? {
        switch tracking.problem(service) {
        case .invalidKey: "\(service.name) no longer accepts this key. Remove it and paste it again from your account."
        case .quotaExhausted: tracking.exhaustedText(service).detail
        case .keychain(let text): "The key couldn't be read from your keychain: \(text)"
        case nil: nil
        }
    }

    private func save() {
        let text = key
        let service = service
        run {
            let error = await tracking.setKey(text, for: service)
            if error == nil { key = "" }
            return error
        }
    }

    /// Runs a check with the service and shows what it said.
    private func run(_ work: @escaping () async -> String?) {
        guard !isWorking else { return }
        isWorking = true
        message = nil
        Task {
            let error = await work()
            isWorking = false
            messageIsError = error != nil
            message = error ?? "The key works."
        }
    }
}

// MARK: - Carriers & shops

private struct CarriersTab: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var store: DeliveryStore
    @State private var linkCarrier = "ctt"
    @State private var newCarrier = ""
    @State private var newCarrierLink = ""
    @State private var newShop = ""

    var body: some View {
        Form {
            Section {
                ForEach(store.catalog.carriers.filter(\.isCustom)) { carrier in
                    LabeledContent {
                        Button("Remove", role: .destructive) { store.removeCarrier(carrier.id) }
                    } label: {
                        dot(carrier.colorHex, carrier.name)
                        if let link = carrier.trackingURL {
                            Text(link).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
                TextField("Name", text: $newCarrier, prompt: Text("A carrier that isn't in the list"))
                TextField("Tracking link", text: $newCarrierLink, prompt: Text("https://example.com/track?id={code}"))
                HStack {
                    if let problem = newCarrierProblem {
                        Text(problem).font(.caption).foregroundStyle(.orange)
                    }
                    Spacer()
                    Button("Add carrier") {
                        store.addCarrier(named: newCarrier, link: newCarrierLink.trimmedOrNil)
                        newCarrier = ""
                        newCarrierLink = ""
                    }
                    .disabled(newCarrier.trimmedOrNil == nil || newCarrierProblem != nil)
                }
            } header: {
                Text("Your carriers")
            } footer: {
                Text("The link is optional: {code} stands for the tracking number, {postcode} for the destination postcode. Without one, the parcel opens in 17TRACK's own page.")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section("Your shops") {
                ForEach(store.catalog.origins.filter(\.isCustom)) { origin in
                    LabeledContent {
                        Button("Remove", role: .destructive) { store.removeOrigin(origin.id) }
                    } label: {
                        dot(origin.colorHex, origin.name)
                    }
                }
                HStack {
                    TextField("Name", text: $newShop, prompt: Text("A shop that isn't in the list"))
                        .onSubmit(addShop)
                    Button("Add shop", action: addShop)
                        .disabled(newShop.trimmedOrNil == nil || store.catalog.origin(named: newShop) != nil)
                }
            }

            Section {
                Picker("Carrier", selection: $linkCarrier) {
                    ForEach(store.catalog.carriers.filter { !$0.isCustom }) { Text($0.name).tag($0.id) }
                }
                TextField("Link", text: linkOverride, prompt: Text(BuiltInCarriers.all.first { $0.id == linkCarrier }?.trackingURL ?? "17TRACK's page"),
                          axis: .vertical)
                    .lineLimit(1...3)
                HStack {
                    if let text = settings.linkOverrides[linkCarrier]?.trimmedOrNil, !TrackingURLBuilder.isValidTemplate(text) {
                        Text("A link needs https:// and {code}. The built-in one is used until it has both.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    Spacer()
                    Button("Use the built-in link") { settings.linkOverrides[linkCarrier] = nil }
                        .disabled(settings.linkOverrides[linkCarrier] == nil)
                }
            } header: {
                Text("Tracking links")
            } footer: {
                Text("Carriers change their sites. When a carrier's page stops opening the right parcel, put its new link here instead of waiting for an update.")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            ForEach([Carrier.Group.portugal, .worldwide, .crossBorder], id: \.self) { group in
                Section(group == .portugal ? "Carriers in the form: \(group.title)" : group.title) {
                    ForEach(store.catalog.carriers.filter { $0.group == group }) { carrier in
                        Toggle(isOn: Binding(
                            get: { !settings.hiddenCarrierIDs.contains(carrier.id) },
                            set: { shown in
                                if shown { settings.hiddenCarrierIDs.remove(carrier.id) } else { settings.hiddenCarrierIDs.insert(carrier.id) }
                            })) {
                            dot(carrier.colorHex, carrier.name)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    /// What's typed for a built-in carrier's link; emptying it goes back to the built-in one.
    private var linkOverride: Binding<String> {
        Binding(get: { settings.linkOverrides[linkCarrier] ?? "" },
                set: { settings.linkOverrides[linkCarrier] = $0.trimmedOrNil == nil ? nil : $0 })
    }

    private var newCarrierProblem: String? {
        if let name = newCarrier.trimmedOrNil, store.catalog.carrier(named: name) != nil {
            return "There's already a carrier with this name."
        }
        if let link = newCarrierLink.trimmedOrNil, !TrackingURLBuilder.isValidTemplate(link) {
            return "A link needs https:// and {code}."
        }
        return nil
    }

    private func addShop() {
        guard let name = newShop.trimmedOrNil, store.catalog.origin(named: name) == nil else { return }
        store.addOrigin(named: name)
        newShop = ""
    }

    private func dot(_ hex: String, _ name: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(Color(hex: hex)).frame(width: 9, height: 9)
            Text(name)
        }
    }
}

// MARK: - Notifications

private struct NotificationsTab: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var store: DeliveryStore
    @EnvironmentObject private var tracking: TrackingController
    @Environment(\.openURL) private var openURL
    /// Notifications are turned off for the app in System Settings.
    @State private var isDenied = false

    var body: some View {
        Form {
            if isDenied {
                Section {
                    HStack {
                        Label("Notifications are turned off for Delivery Hub in System Settings.", systemImage: "bell.slash.fill")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Open…") {
                            openURL(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                        }
                    }
                }
            }
            Section {
                Toggle("The morning a delivery is expected", isOn: $settings.notifiesArrivingToday)
                Toggle("The morning after, if it hasn't come", isOn: $settings.notifiesOverdue)
            } header: {
                Text("From the dates")
            } footer: {
                Text("At 8:30 on the expected day (the first one of a range), and at 10:00 the day after the last.")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                Toggle("When a parcel is out for delivery, ready for pickup, delivered or in trouble", isOn: $settings.notifiesStatusChanges)
                    .disabled(!tracking.hasAnyKey)
            } header: {
                Text("From the carrier")
            } footer: {
                Text(tracking.hasAnyKey
                     ? "As soon as the tracking service reports it. A click opens the parcel's tracking page."
                     : "Needs live tracking, set up in its own pane.")
                    .font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .task { isDenied = await Notifier.isDenied() ?? false }
        .onChange(of: settings.notifiesArrivingToday) { _, _ in DeliveryNotifications.reschedule(store: store, settings: settings) }
        .onChange(of: settings.notifiesOverdue) { _, _ in DeliveryNotifications.reschedule(store: store, settings: settings) }
    }
}

// MARK: - About

/// In a scroll view, like the other panes: without one, the Settings sidebar went blank.
private struct AboutTab: View {
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var updates: UpdateChecker
    @AppStorage(AppLog.enabledKey) private var logging = false
    @AppStorage(SettingsPane.defaultsKey) private var pane: SettingsPane = .about
    @AppStorage(Support.stoppedKey) private var supportStopped = false

    var body: some View {
        ScrollView {
            content
                .padding(.horizontal, 24)
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity)
        }
    }

    private var content: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 88, height: 88)
            VStack(spacing: 2) {
                Text("Delivery Hub").font(.title2.bold())
                Text("Version \(updates.currentVersion)").foregroundStyle(.secondary)
            }

            UpdateStatus()

            VStack(spacing: 4) {
                Text("Made by Pedro Vicente").font(.headline)
                Link("pedrovicente.pt", destination: URL(string: "https://pedrovicente.pt")!)
            }

            HStack(spacing: 10) {
                Button {
                    AppLog.shared.sendFeedback(openURL: openURL)
                } label: {
                    Label("Send feedback or report a bug", systemImage: "ladybug")
                }
                Button {
                    AppLog.shared.setEnabled(true)
                    pane = .logs
                } label: {
                    Label(logging ? "Show debug logs" : "Enable debug logs", systemImage: "doc.text.magnifyingglass")
                }
                .help("Keeps a log of what Delivery Hub does, in Settings › Logs, and sends it with your feedback.")
            }
            if logging {
                Text("Debug logging is on: feedback includes the log.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Divider().frame(width: 280)

            Text("If Delivery Hub saves you time, a donation helps me keep developing open source and free software.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 400)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Support.donate()
            } label: {
                Label("Support Delivery Hub", systemImage: "heart.fill")
            }
            .controlSize(.large)
            Toggle("Ask now and then in the menu", isOn: Binding(get: { !supportStopped }, set: { supportStopped = !$0 }))
                .toggleStyle(.checkbox)
                .help("Every few months, a short note in the menu asks for a donation. It stops once you donate.")
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }
}

// MARK: - Logs

/// The debug log, live: new lines appear at the bottom as Delivery Hub works.
private struct LogsTab: View {
    @Environment(\.openURL) private var openURL
    @ObservedObject private var appLog = AppLog.shared
    @AppStorage(SettingsPane.defaultsKey) private var pane: SettingsPane = .logs
    /// Off while the user scrolls back through older lines.
    @State private var follow = true

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if appLog.log.entries.isEmpty {
                            Text("Nothing logged yet. Lines appear here as Delivery Hub saves deliveries, asks for statuses and plans reminders. Tracking numbers are shortened, and PINs and the tracking key are never logged.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(appLog.log.entries) { entry in
                            Text(DebugLog.line(entry))
                                .font(.system(size: 11, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(entry.id)
                        }
                    }
                    .textSelection(.enabled)
                    .padding(12)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .onChange(of: appLog.log.entries.last?.id) { _, last in
                    if follow, let last { proxy.scrollTo(last, anchor: .bottom) }
                }
                .onAppear {
                    if let last = appLog.log.entries.last?.id { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
            Divider()
            HStack {
                Toggle("Follow new lines", isOn: $follow)
                    .toggleStyle(.checkbox)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(appLog.log.text(), forType: .string)
                }
                Button("Show in Finder") { appLog.revealFile() }
                    .help("The log is also saved in ~/Library/Logs/Delivery Hub, with the lines from earlier launches.")
                Button("Clear") { appLog.clear() }
                Button("Turn off") {
                    appLog.setEnabled(false)
                    pane = .about
                }
                Button {
                    appLog.sendFeedback(openURL: openURL)
                } label: {
                    Label("Send feedback", systemImage: "ladybug")
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
    }
}

// MARK: - Updates

/// A warning row shown in General while a newer version is published.
private struct UpdateBanner: View {
    @EnvironmentObject private var updates: UpdateChecker
    @State private var showingInstructions = false

    var body: some View {
        if let latest = updates.available {
            Section {
                HStack {
                    Label("Version \(latest.version) is available. You have \(updates.currentVersion).",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("Update…") { showingInstructions = true }
                }
            }
            .sheet(isPresented: $showingInstructions) { UpdateInstructionsSheet(latest: latest) }
        }
    }
}

/// The update line in About: the warning when a newer version is out, otherwise a
/// manual check.
private struct UpdateStatus: View {
    @EnvironmentObject private var updates: UpdateChecker
    @State private var showingInstructions = false

    var body: some View {
        HStack(spacing: 10) {
            if let latest = updates.available {
                Label("Version \(latest.version) is available", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Button("Update…") { showingInstructions = true }
                    .sheet(isPresented: $showingInstructions) { UpdateInstructionsSheet(latest: latest) }
            } else {
                Button("Check for updates") { Task { await updates.check() } }
                    .disabled(updates.isChecking)
                if updates.isChecking {
                    ProgressView().controlSize(.small)
                } else if updates.lastCheckFailed {
                    Text("Couldn't reach GitHub.").foregroundStyle(.secondary)
                } else if updates.lastChecked != nil {
                    Text("Up to date.").foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// How to update: Delivery Hub is built from source, so the "update" is a pull and a rebuild.
/// The commands to run by hand, or Terminal runs them.
private struct UpdateInstructionsSheet: View {
    let latest: UpdateCheck.Latest
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var updateError: String?

    private var homebrew: UpdateCheck.Homebrew? { UpdateChecker.installation.homebrew }
    private var isHomebrewInstall: Bool { homebrew != nil }
    private var brewOwner: String? { homebrew?.owner }
    /// `brew upgrade` doesn't restart services.
    private var isBrewService: Bool { homebrew?.serviceLabel != nil }

    private let upgradeCommands = "brew update\nbrew upgrade delivery-hub"
    private let restartCommand = "brew services restart delivery-hub"

    private let sourceCommands = """
        cd DeliveryTracking
        git pull
        scripts/build-app.sh
        open "build/Delivery Hub.app"
        """

    /// Every build is signed anew, which the keychain notices.
    private let keychainNote = "Your deliveries and settings are kept. The build is ad-hoc signed, so if you use live tracking macOS may ask once more to let Delivery Hub read its key from your keychain."

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Update to version \(latest.version)").font(.headline)
            if UpdateChecker.isDownloadInstall {
                instruction(UpdateChecker.downloadSummary)
                note("Built Delivery Hub from source instead? Pull and rebuild it: “git pull && scripts/build-app.sh”. Installed with Homebrew? Run “brew update && brew upgrade delivery-hub”.")
            } else if !isHomebrewInstall {
                instruction("Delivery Hub is built from source. Quit the app, then run this in Terminal, from the folder you cloned it into:")
                CommandBox(commands: sourceCommands)
                note("That pulls the new version, rebuilds the app and opens it. \(keychainNote) Installed with Homebrew instead? Run “brew update && brew upgrade delivery-hub”.")
            } else if let brewOwner {
                instruction("Delivery Hub was installed with Homebrew from the “\(brewOwner)” account, so the upgrade runs there. Quit the app, then in Terminal, logged in as \(brewOwner) (for example with “su - \(brewOwner)”), run:")
                CommandBox(commands: upgradeCommands)
                if isBrewService {
                    instruction("Then, back in this account (\(NSUserName())), the one that runs the app, restart it:")
                    CommandBox(commands: restartCommand)
                } else {
                    instruction("Then open Delivery Hub again from this account (\(NSUserName())).")
                }
                note("Only the account that owns Homebrew can upgrade it, but “brew services” has to run from the account logged in to the desktop: from the admin account it fails with “Domain does not support specified action”. From this account brew may also print a “Permission denied” error about a lock file in /opt/homebrew/var: it can't refresh the admin account's download cache, which is harmless, and the restart still happens. \(keychainNote)")
            } else {
                instruction("Delivery Hub was installed with Homebrew. Quit the app, then run this in Terminal:")
                CommandBox(commands: upgradeCommands + (isBrewService ? "\n" + restartCommand : ""))
                note("Homebrew in a separate admin account? Run “brew update” and “brew upgrade delivery-hub” from the admin account, and “\(restartCommand)” from the account that runs the app. \(keychainNote)")
            }
            if let updateError {
                Label(updateError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            HStack {
                if let url = latest.url {
                    Button("What's new on GitHub") { openURL(url) }
                }
                Spacer()
                if UpdateChecker.isDownloadInstall {
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Download") { openURL(UpdateChecker.downloadDMG); dismiss() }.keyboardShortcut(.defaultAction)
                } else if UpdateChecker.canUpdateInTerminal {
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Update in Terminal", action: updateInTerminal).keyboardShortcut(.defaultAction)
                } else {
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    /// Runs the commands above in Terminal, then restarts the app.
    private func updateInTerminal() {
        Task {
            do {
                try await UpdateChecker.updateInTerminal()
                dismiss()
            } catch {
                updateError = "Couldn't open Terminal: \(error.localizedDescription)"
            }
        }
    }

    private func instruction(_ text: String) -> some View {
        Text(text).fixedSize(horizontal: false, vertical: true)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Commands to run in Terminal, selectable and with their own copy button, so that commands meant
/// for different accounts are copied separately.
private struct CommandBox: View {
    let commands: String

    var body: some View {
        GroupBox {
            HStack(alignment: .top) {
                Text(commands)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(commands, forType: .string)
                }
            }
            .padding(4)
        }
    }
}

/// A switch that stays in the accent color when it's on. The system switch turns gray whenever
/// the Settings window isn't the key window, which happens often for a menu bar app, and makes
/// it hard to tell which options are on.
private struct AccentSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer()
            Capsule()
                .fill(configuration.isOn ? Color.accentColor : Color.secondary.opacity(0.25))
                .overlay(Capsule().strokeBorder(.black.opacity(0.1), lineWidth: 0.5))
                .frame(width: 26, height: 15)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle()
                        .fill(.white)
                        .shadow(color: .black.opacity(0.25), radius: 0.5, y: 0.5)
                        .frame(width: 13, height: 13)
                        .padding(1)
                }
                .animation(.easeOut(duration: 0.15), value: configuration.isOn)
                .opacity(isEnabled ? 1 : 0.5)
                .contentShape(Capsule())
                .onTapGesture { configuration.isOn.toggle() }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
        .accessibilityAction { configuration.isOn.toggle() }
    }
}

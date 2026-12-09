import AppKit
import Combine
import DeliveryHubCore
import Foundation

/// The deliveries, the user's own carriers and shops, and the form being filled in. Saved to
/// one file in Application Support after every change.
@MainActor
final class DeliveryStore: ObservableObject {
    /// Why the file couldn't be used as it was found.
    enum LoadProblem: Equatable {
        /// Written by a newer version: shown, but nothing is saved over it.
        case newerVersion
        /// Unreadable. Moved aside under this name, and a new file started.
        case corrupt(keptAs: String?)
    }

    static var defaultFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("org.neteinstein.deliveryhub/deliveries.json")
    }

    @Published private(set) var library: DeliveryLibrary
    /// The carriers and shops to pick from: built-in, then the user's own.
    @Published private(set) var catalog: Catalog
    /// The form's contents while it's open. Kept here, not in the view: the menu closes when
    /// another app is clicked (to copy a number from an email), and the form must still be
    /// there, as it was, when the menu opens again.
    @Published var editor: DeliveryDraft?
    @Published private(set) var loadProblem: LoadProblem?

    /// After any saved change: reminders are planned again.
    var onChange: (() -> Void)?
    /// After a change the user made (not the tracking service's news): statuses are fetched.
    var onUserChange: (() -> Void)?

    private let fileURL: URL?
    private let settings: SettingsStore
    private var isReadOnly = false
    private var cancellables: Set<AnyCancellable> = []
    private var pruneTimer: Timer?

    /// `fileURL` nil keeps everything in memory (the demo). `library` is used in place of the
    /// file's contents.
    init(settings: SettingsStore, fileURL: URL?, library: DeliveryLibrary? = nil) {
        self.settings = settings
        self.fileURL = fileURL
        var problem: LoadProblem?
        var loaded = library ?? DeliveryLibrary()
        if library == nil, let fileURL {
            do {
                loaded = try DeliveryFile.read(from: fileURL)
            } catch DeliveryFile.ReadError.newerVersion(let version) {
                AppLog.write("Delivery Hub: the deliveries file is from a newer version (format \(version)); it's left as it is.")
                problem = .newerVersion
            } catch {
                let kept = Self.moveAside(fileURL)
                AppLog.write("Delivery Hub: the deliveries file couldn't be read (\(error)); kept as \(kept ?? "nothing").")
                problem = .corrupt(keptAs: kept)
            }
        }
        self.library = loaded
        catalog = Catalog(customCarriers: loaded.customCarriers, customOrigins: loaded.customOrigins,
                          linkOverrides: settings.linkOverrides)
        loadProblem = problem
        isReadOnly = problem == .newerVersion

        settings.$linkOverrides.dropFirst().sink { [weak self] overrides in
            MainActor.assumeIsolated { self?.rebuildCatalog(linkOverrides: overrides) }
        }.store(in: &cancellables)
        settings.$keepDeliveredDays.dropFirst().sink { [weak self] _ in
            // After the setting has its new value.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.prune() } }
        }.store(in: &cancellables)
        // Delivered parcels leave the list as their days run out, without a relaunch.
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.prune() }
        }
        pruneTimer?.tolerance = 300
        prune()
    }

    var deliveries: [Delivery] { library.deliveries }

    func delivery(_ id: UUID) -> Delivery? { library.deliveries.first { $0.id == id } }

    // MARK: - Deliveries

    /// Adds the delivery, or replaces the one with its id. A changed number drops what the
    /// tracking service said, which was about another parcel; a changed carrier or postcode
    /// clears what it complained about, so it's tried again.
    func save(_ delivery: Delivery) {
        var delivery = delivery
        delivery.updatedAt = Date()
        if let index = library.deliveries.firstIndex(where: { $0.id == delivery.id }) {
            let old = library.deliveries[index]
            if old.trackingNumber != delivery.trackingNumber {
                delivery.tracking = nil
            } else if old.carrierID != delivery.carrierID || old.postcode != delivery.postcode {
                delivery.tracking?.problem = nil
                delivery.tracking?.failureCount = 0
            }
            library.deliveries[index] = delivery
        } else {
            library.deliveries.append(delivery)
        }
        persist(byUser: true)
    }

    func delete(_ id: UUID) {
        library.deliveries.removeAll { $0.id == id }
        persist(byUser: true)
    }

    func setDelivered(_ id: UUID, _ delivered: Bool) {
        guard let index = library.deliveries.firstIndex(where: { $0.id == id }) else { return }
        library.deliveries[index].deliveredAt = delivered ? Date() : nil
        library.deliveries[index].updatedAt = Date()
        persist(byUser: true)
    }

    /// Puts the tracking service's news in: each delivery replaces the one with its id, if
    /// it's still there.
    func merge(_ deliveries: [Delivery]) {
        var changed = false
        for delivery in deliveries {
            guard let index = library.deliveries.firstIndex(where: { $0.id == delivery.id }),
                  library.deliveries[index] != delivery else { continue }
            library.deliveries[index] = delivery
            changed = true
        }
        if changed { persist(byUser: false) }
    }

    /// Tracking problems that a postcode in Settings may have fixed are forgotten, so those
    /// deliveries are tried again.
    func clearPostcodeProblems() {
        var changed = false
        for index in library.deliveries.indices where library.deliveries[index].tracking?.problem == .needsPostcode {
            library.deliveries[index].tracking?.problem = nil
            changed = true
        }
        if changed { persist(byUser: true) }
    }

    /// Has the numbers a service refused, or couldn't tell the carrier of, tried again:
    /// another service may take them.
    func clearRefusals() {
        var changed = false
        for index in library.deliveries.indices {
            guard let problem = library.deliveries[index].tracking?.problem, problem != .needsPostcode else { continue }
            library.deliveries[index].tracking?.problem = nil
            changed = true
        }
        if changed { persist(byUser: true) }
    }

    /// Drops parcels delivered longer ago than Settings keeps them.
    func prune() {
        let kept = Retention.prune(library.deliveries, now: Date(), keepDays: settings.keepDays)
        guard kept.count != library.deliveries.count else { return }
        AppLog.write("Delivery Hub: removed \(library.deliveries.count - kept.count) delivered a while ago.")
        library.deliveries = kept
        persist(byUser: false)
    }

    // MARK: - The form

    func startAdding(trackingText: String? = nil) {
        var draft = DeliveryDraft()
        if let trackingText { draft.applyTracking(trackingText, catalog: catalog) }
        editor = draft
    }

    func startEditing(_ delivery: Delivery) {
        editor = DeliveryDraft(delivery)
    }

    /// Saves the form and closes it. A shop typed as new is added to the user's shops first.
    func commitEditor() {
        guard var draft = editor else { return }
        if draft.isAddingOrigin {
            draft.originID = draft.newOriginName.trimmedOrNil.map { name in
                (catalog.origin(named: name) ?? addOrigin(named: name)).id
            }
            draft.isAddingOrigin = false
        }
        save(draft.delivery(replacing: draft.id.flatMap(delivery)))
        editor = nil
    }

    // MARK: - The user's own carriers and shops

    @discardableResult
    func addOrigin(named name: String) -> Origin {
        let origin = Origin.custom(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        library.customOrigins.append(origin)
        rebuildCatalog()
        persist(byUser: false)
        return origin
    }

    func removeOrigin(_ id: String) {
        library.customOrigins.removeAll { $0.id == id }
        rebuildCatalog()
        persist(byUser: false)
    }

    @discardableResult
    func addCarrier(named name: String, link: String?) -> Carrier {
        let carrier = Carrier.custom(name: name.trimmingCharacters(in: .whitespacesAndNewlines), trackingURL: link)
        library.customCarriers.append(carrier)
        rebuildCatalog()
        persist(byUser: false)
        return carrier
    }

    func removeCarrier(_ id: String) {
        library.customCarriers.removeAll { $0.id == id }
        rebuildCatalog()
        persist(byUser: false)
    }

    // MARK: - Saving

    private func rebuildCatalog(linkOverrides: [String: String]? = nil) {
        catalog = Catalog(customCarriers: library.customCarriers, customOrigins: library.customOrigins,
                          linkOverrides: linkOverrides ?? settings.linkOverrides)
    }

    private func persist(byUser: Bool) {
        if let fileURL, !isReadOnly {
            do {
                try DeliveryFile.write(library, to: fileURL)
            } catch {
                AppLog.write("Delivery Hub: couldn't save the deliveries: \(error)")
            }
        }
        onChange?()
        if byUser { onUserChange?() }
    }

    /// Renames an unreadable file so it isn't lost when a new one is written. Returns the new
    /// name, nil if it couldn't be moved.
    private static func moveAside(_ url: URL) -> String? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "deliveries.unreadable-\(formatter.string(from: Date())).json"
        do {
            try FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent(name))
            return name
        } catch {
            return nil
        }
    }

    /// Shows the file in Finder: for a look at what's kept, or a backup.
    func revealFile() {
        guard let fileURL else { return }
        if FileManager.default.fileExists(atPath: fileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
        } else {
            NSWorkspace.shared.open(fileURL.deletingLastPathComponent())
        }
    }
}

/// What the add/edit form holds while it's being filled in.
struct DeliveryDraft: Equatable {
    /// The delivery being edited; nil for a new one.
    var id: UUID?
    var title = ""
    var trackingNumber = ""
    var carrierID: String?
    /// The user chose the carrier, so the number's shape no longer changes it.
    var carrierWasPicked = false
    var originID: String?
    /// "New shop…" was chosen, and its name is typed in `newOriginName`.
    var isAddingOrigin = false
    var newOriginName = ""
    var hasDate = true
    var date = Date()
    var isRange = false
    var endDate = Date()
    var pickupCode = ""
    var postcode = ""
    var notes = ""
    var autoTrack = true
    /// What Save found missing, shown under the buttons.
    var error: String?

    init() {}

    init(_ delivery: Delivery, calendar: Calendar = .current) {
        id = delivery.id
        title = delivery.title
        trackingNumber = delivery.trackingNumber ?? ""
        carrierID = delivery.carrierID
        carrierWasPicked = delivery.carrierID != nil
        originID = delivery.originID
        if let expected = delivery.expected {
            hasDate = true
            date = expected.from.date(in: calendar)
            isRange = expected.isRange
            endDate = expected.to.date(in: calendar)
        } else {
            hasDate = false
        }
        pickupCode = delivery.pickupCode ?? ""
        postcode = delivery.postcode ?? ""
        notes = delivery.notes ?? ""
        autoTrack = delivery.autoTrack
    }

    var isNew: Bool { id == nil }

    /// Enough to tell the delivery apart in the list: a name, a number or a shop.
    var hasSomethingToSave: Bool {
        title.trimmedOrNil != nil || trackingNumber.trimmedOrNil != nil || originID != nil
            || (isAddingOrigin && newOriginName.trimmedOrNil != nil)
    }

    /// Takes typed or pasted tracking text: a tracking link is reduced to its number, and the
    /// carrier follows the number's shape unless the user already picked one.
    mutating func applyTracking(_ text: String, catalog: Catalog) {
        let parsed = CarrierDetector.parse(text)
        let isLink = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("http")
        if isLink {
            // A link without a number in it leaves the field as it was typed.
            guard !parsed.code.isEmpty else { return }
            trackingNumber = parsed.code
        } else {
            trackingNumber = text
        }
        guard !carrierWasPicked else { return }
        let detected = parsed.carrierID ?? CarrierDetector.best(for: parsed.code)
        carrierID = detected.flatMap { catalog.carrier($0)?.id }
    }

    /// The carriers the number could belong to when none is sure: offered under the field.
    func suggestions(catalog: Catalog) -> [Carrier] {
        guard carrierID == nil else { return [] }
        return CarrierDetector.candidates(for: trackingNumber).prefix(3).compactMap { catalog.carrier($0.carrierID) }
    }

    /// The delivery the form describes. Editing keeps what the form doesn't show: when it was
    /// added, whether it arrived, and what the tracking service said.
    func delivery(replacing existing: Delivery?, calendar: Calendar = .current) -> Delivery {
        var delivery = existing ?? Delivery(title: "")
        delivery.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = CarrierDetector.normalize(trackingNumber)
        delivery.trackingNumber = number.isEmpty ? nil : number
        delivery.carrierID = carrierID
        delivery.originID = originID
        let expected: ExpectedDate? = hasDate
            ? ExpectedDate(from: DayStamp(date, calendar: calendar), to: DayStamp(isRange ? endDate : date, calendar: calendar))
            : nil
        if expected != existing?.expected {
            delivery.expected = expected
            // A date typed here is the user's: the carrier's estimate no longer replaces it.
            // Clearing it hands the date back to the carrier.
            delivery.expectedIsFromCarrier = false
        }
        delivery.pickupCode = pickupCode.trimmedOrNil
        delivery.postcode = postcode.trimmedOrNil
        delivery.notes = notes.trimmedOrNil
        delivery.autoTrack = autoTrack
        return delivery
    }
}

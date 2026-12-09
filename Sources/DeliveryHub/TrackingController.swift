import AppKit
import Combine
import DeliveryHubCore
import Foundation
import Security

/// Keeps deliveries' statuses up to date through a tracking service, with the user's own key.
/// Without a key it does nothing at all: no timers that reach the network, no keychain
/// reads, and the app works by hand.
///
/// There can be a key for more than one service. A parcel stays with the service it was
/// registered with, as registering it elsewhere would use up another registration; new ones
/// go to the service chosen in Settings, and to the other when that one has none left.
@MainActor
final class TrackingController: ObservableObject {
    /// What stops a service altogether, shown as a card in the menu and in Settings.
    enum Problem: Equatable {
        /// The service no longer accepts the key.
        case invalidKey
        /// No registrations left: deliveries already registered are still followed.
        case quotaExhausted
        /// The key couldn't be read from the keychain.
        case keychain(String)
    }

    /// What's known of the account at one service.
    private struct Account {
        var key: String?
        var quota: TrackingQuota?
        var quotaCheckedAt: Date?
        var problem: Problem?
    }

    private typealias Item = (id: UUID, query: TrackingQuery)

    /// Where a service's key is kept in the keychain.
    static func keyAccount(_ service: TrackingService) -> String { "tracking.\(service.rawValue).apiKey" }

    /// Whether a key is saved, kept in the defaults so the keychain isn't touched (and macOS
    /// doesn't ask about it) until there's something to track. 17TRACK's keeps the name it
    /// had when it was the only service.
    private static func savedDefault(_ service: TrackingService) -> String {
        service == .seventeenTrack ? "trackingKeySaved" : "trackingKeySaved.\(service.rawValue)"
    }

    /// The services with a key saved.
    @Published private(set) var saved: Set<TrackingService>
    @Published private var accounts: [TrackingService: Account] = [:]
    @Published private(set) var isRefreshing = false
    /// When a service last answered.
    @Published private(set) var lastRefresh: Date?
    /// Why the last request failed (offline, the service down); nil once one works.
    @Published private(set) var lastError: String?

    private let store: DeliveryStore
    private let settings: SettingsStore
    private let secrets: SecretStore
    private let transport: HTTPTransport
    private let defaults: UserDefaults
    private var timer: Timer?
    private var kick: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    /// False in the demo, which never reaches the network or the keychain.
    private let runs: Bool

    /// `runs` false (the demo) never reaches the network.
    init(store: DeliveryStore, settings: SettingsStore, secrets: SecretStore, transport: HTTPTransport,
         defaults: UserDefaults = .standard, runs: Bool = true) {
        self.store = store
        self.settings = settings
        self.secrets = secrets
        self.transport = transport
        self.defaults = defaults
        self.runs = runs
        saved = Set(TrackingService.allCases.filter { defaults.bool(forKey: Self.savedDefault($0)) })
        guard runs else { return }

        store.onUserChange = { [weak self] in self?.refreshSoon(after: 1.5) }
        // Every minute: cheap, as a pass with nothing due sends nothing.
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.refresh() }
            }
        }
        timer?.tolerance = 10
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSoon(after: 5) }
        }
        settings.$defaultPostcode.dropFirst().debounce(for: .seconds(1), scheduler: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.store.clearPostcodeProblems() }
        }.store(in: &cancellables)
        settings.$tracksAutomatically.dropFirst().sink { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSoon(after: 0.5) }
        }.store(in: &cancellables)
        // What's shown of this controller depends on the service chosen there. A number one
        // service refused may be one the other takes.
        settings.$trackingService.dropFirst().removeDuplicates().sink { [weak self] _ in
            MainActor.assumeIsolated {
                self?.objectWillChange.send()
                self?.store.clearRefusals()
                self?.refreshSoon(after: 0.5)
            }
        }.store(in: &cancellables)
        refreshSoon(after: 3)
    }

    // MARK: - Which service

    /// The services something is wrong with: their key, or nothing left to register with.
    private var troubled: Set<TrackingService> {
        Set(saved.filter { accounts[$0]?.problem != nil })
    }

    /// The service a new parcel is registered with: the one chosen in Settings while it has a
    /// key and registrations left, the other one otherwise. Nil without any key.
    var registrar: TrackingService? {
        TrackingRouting.registrar(preferred: settings.trackingService, withKey: saved, troubled: troubled)
    }

    /// The service that follows this delivery: the one it's registered with, or the one it
    /// would be registered with.
    func service(for delivery: Delivery?) -> TrackingService? {
        owner(of: delivery) ?? registrar
    }

    /// The service a delivery is registered with, while its key is still here.
    private func owner(of delivery: Delivery?) -> TrackingService? {
        TrackingRouting.owner(of: delivery, withKey: saved)
    }

    var hasAnyKey: Bool { !saved.isEmpty }
    /// A key is set and tracking is switched on.
    var isOn: Bool { hasAnyKey && settings.tracksAutomatically }

    func hasKey(_ service: TrackingService) -> Bool { saved.contains(service) }
    func quota(_ service: TrackingService) -> TrackingQuota? { accounts[service]?.quota }
    func problem(_ service: TrackingService) -> Problem? { accounts[service]?.problem }

    /// Every service with a key that something is wrong with, the chosen one first.
    var problems: [(service: TrackingService, problem: Problem)] {
        TrackingRouting.order(preferred: settings.trackingService).compactMap { service in
            guard saved.contains(service), let problem = accounts[service]?.problem else { return nil }
            return (service, problem)
        }
    }

    /// Whether new parcels still have a service to go to when `service` has none left.
    func hasFallback(for service: TrackingService) -> Bool {
        fallback(for: service) != nil
    }

    /// The service new parcels go to when `service` has none left.
    func fallback(for service: TrackingService) -> TrackingService? {
        TrackingRouting.fallback(for: service, preferred: settings.trackingService, withKey: saved, troubled: troubled)
    }

    /// The day a service's allowance starts over ("1 January"), where it does and is known.
    func renewal(_ service: TrackingService) -> String? {
        guard service.renewsMonthly, let date = accounts[service]?.quota?.renews else { return nil }
        return date.formatted(.dateTime.day().month(.wide))
    }

    /// What having none left means at a service, for the menu and Settings.
    func exhaustedText(_ service: TrackingService) -> (title: String, detail: String) {
        var detail = "The parcels already followed still update. "
        if let other = fallback(for: service) {
            detail += "New ones go to \(other.name)."
        } else if service.renewsMonthly {
            detail += "New ones are followed when the month starts over\(renewal(service).map { ", on \($0)" } ?? "")."
        } else {
            detail += "New ones aren't followed until you add more to your account."
        }
        return (service.renewsMonthly ? "No \(service.name) parcels left this month" : "No \(service.name) registrations left", detail)
    }

    // MARK: - The keys

    /// Checks the key with the service and, if it's accepted, saves it in the keychain.
    /// Returns what went wrong, nil when all is well.
    func setKey(_ text: String, for service: TrackingService) async -> String? {
        guard let candidate = text.trimmedOrNil else { return "Paste the key from your \(service.name) account." }
        do {
            let quota = try await service.provider(key: candidate, transport: transport).quota()
            try secrets.write(candidate, account: Self.keyAccount(service))
            accounts[service] = Account(key: candidate, quota: quota, quotaCheckedAt: Date(), problem: nil)
            saved.insert(service)
            defaults.set(true, forKey: Self.savedDefault(service))
            lastError = nil
            AppLog.write("Delivery Hub: \(service.name) key saved. \(Self.describe(quota)).")
            refreshSoon(after: 0.5)
            return nil
        } catch let error as TrackingError {
            switch error {
            case .invalidKey:
                return "\(service.name) didn't accept this key. Copy it again from your account."
            case .noPlan:
                return "The key is right, but the account has no plan for following parcels yet. Choose one in your \(service.name) dashboard (the free plan is enough), then save the key again."
            default:
                return error.message
            }
        } catch let error as KeychainError {
            return "The key works, but it couldn't be saved in your keychain: \(error.localizedDescription)"
        } catch {
            return "Couldn't reach \(service.name): \(error.localizedDescription)"
        }
    }

    /// Asks the service how many registrations are left, to check a saved key still works.
    func checkKey(_ service: TrackingService) async -> String? {
        guard let provider = provider(for: service) else {
            if case .keychain(let message) = accounts[service]?.problem { return message }
            return "No key is saved."
        }
        do {
            let quota = try await provider.quota()
            noteQuota(quota, for: service)
            if accounts[service]?.problem == .invalidKey { accounts[service]?.problem = nil }
            lastError = nil
            return nil
        } catch let error as TrackingError {
            if error == .invalidKey { accounts[service, default: Account()].problem = .invalidKey }
            return error.message
        } catch {
            return "Couldn't reach \(service.name): \(error.localizedDescription)"
        }
    }

    /// Forgets a service's key. Numbers already registered stay registered at the service,
    /// and are recognized if the same account's key is set again; meanwhile they go to the
    /// other service, if it has a key.
    func removeKey(_ service: TrackingService) {
        do {
            try secrets.delete(Self.keyAccount(service))
        } catch {
            AppLog.write("Delivery Hub: couldn't remove the \(service.name) key from the keychain: \(error)")
        }
        accounts[service] = nil
        saved.remove(service)
        defaults.set(false, forKey: Self.savedDefault(service))
        lastError = nil
        AppLog.write("Delivery Hub: \(service.name) key removed.")
    }

    /// The service with its saved key, read from the keychain the first time it's needed.
    private func provider(for service: TrackingService) -> TrackingProvider? {
        guard saved.contains(service) else { return nil }
        var account = accounts[service] ?? Account()
        if account.key == nil {
            do {
                account.key = try secrets.read(Self.keyAccount(service))
                if account.key == nil {
                    // Removed from the keychain behind the app's back.
                    accounts[service] = nil
                    saved.remove(service)
                    defaults.set(false, forKey: Self.savedDefault(service))
                    return nil
                }
                if case .keychain = account.problem { account.problem = nil }
                accounts[service] = account
            } catch {
                account.problem = .keychain(error.localizedDescription)
                accounts[service] = account
                AppLog.write("Delivery Hub: couldn't read the \(service.name) key from the keychain: \(error)")
                return nil
            }
        }
        return account.key.map { service.provider(key: $0, transport: transport) }
    }

    private static func describe(_ quota: TrackingQuota) -> String {
        quota.isUnlimited ? "No limit on registrations" : "\(quota.remaining) of \(quota.total) registrations left"
    }

    /// Keeps what the service said is left; with something left, it's no longer used up.
    private func noteQuota(_ quota: TrackingQuota, for service: TrackingService) {
        var account = accounts[service] ?? Account()
        account.quota = quota
        account.quotaCheckedAt = Date()
        if account.problem == .quotaExhausted, quota.remaining > 0 { account.problem = nil }
        accounts[service] = account
    }

    // MARK: - Refreshing

    /// A refresh a moment from now, so a burst of changes makes one request.
    func refreshSoon(after seconds: Double, force: Bool = false) {
        kick?.cancel()
        kick = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            await self?.refresh(force: force)
        }
    }

    /// A service that can be asked now: with a key the service takes. A keychain that refused
    /// is asked again only when the user asks.
    private func isUsable(_ service: TrackingService, force: Bool) -> Bool {
        guard saved.contains(service) else { return false }
        switch accounts[service]?.problem {
        case .invalidKey: return false
        case .keychain: return force
        case .quotaExhausted, nil: return true
        }
    }

    /// Registers the deliveries that need it and asks about the ones due. `force` (the refresh
    /// button) asks about all of them, at most once a minute each.
    func refresh(force: Bool = false) async {
        guard runs, isOn, !isRefreshing else { return }
        let now = Date()
        let today = DayStamp(now)
        let catalog = store.catalog
        let usable = TrackingService.allCases.filter { isUsable($0, force: force) }
        guard !usable.isEmpty else { return }

        var toRegister: [Item] = []
        var toFetch: [TrackingService: [Item]] = [:]
        var flagged: [Delivery] = []
        for delivery in store.deliveries {
            let carrier = catalog.carrier(delivery.carrierID)
            switch TrackingSchedule.eligibility(delivery, carrier: carrier, defaultPostcode: settings.defaultPostcode) {
            case .notWanted, .unsupportedCarrier:
                continue
            case .needsPostcode:
                if delivery.tracking?.problem != .needsPostcode {
                    var changed = delivery
                    var tracking = changed.tracking ?? TrackingRecord()
                    tracking.problem = .needsPostcode
                    changed.tracking = tracking
                    flagged.append(changed)
                }
                continue
            case .eligible:
                break
            }
            guard var query = TrackingSchedule.query(for: delivery, carrier: carrier, defaultPostcode: settings.defaultPostcode) else { continue }
            if let owner = owner(of: delivery), !TrackingSchedule.needsRegistration(delivery, providerID: owner.rawValue) {
                guard usable.contains(owner), TrackingSchedule.isDue(delivery, now: now, today: today, force: force) else { continue }
                query.carrier = delivery.tracking?.registeredCarrier ?? query.carrier
                query.reference = delivery.tracking?.reference
                toFetch[owner, default: []].append((delivery.id, query))
            } else if delivery.tracking?.problem == nil {
                // One the service refused waits for the user to change something.
                toRegister.append((delivery.id, query))
            }
        }
        store.merge(flagged)

        // An allowance that ran out may have started over (Ship24's does every month) or been
        // added to: worth a look when parcels are waiting for it.
        var stale: [TrackingService] = []
        if !toRegister.isEmpty {
            stale = usable.filter { service in
                guard accounts[service]?.problem == .quotaExhausted else { return false }
                let checked = accounts[service]?.quotaCheckedAt ?? .distantPast
                let renewed = accounts[service]?.quota?.renews.map { $0 <= now && checked < $0 } ?? false
                return force || renewed || now.timeIntervalSince(checked) > 6 * 3600
            }
        }
        var registrar = self.registrar.flatMap { usable.contains($0) && accounts[$0]?.problem != .quotaExhausted ? $0 : nil }
        guard !toFetch.isEmpty || !stale.isEmpty || (registrar != nil && !toRegister.isEmpty) else { return }

        isRefreshing = true
        defer { isRefreshing = false }
        for service in stale {
            guard let provider = provider(for: service), let quota = try? await provider.quota() else { continue }
            noteQuota(quota, for: service)
        }
        registrar = self.registrar.flatMap { usable.contains($0) && accounts[$0]?.problem != .quotaExhausted ? $0 : nil }

        var answered: Set<TrackingService> = []
        var registered = 0
        var offline = false

        if let service = registrar, !toRegister.isEmpty, let provider = provider(for: service) {
            batches: for batch in TrackingSchedule.batches(toRegister, size: provider.maxBatch) {
                do {
                    let outcomes = try await provider.register(batch.map(\.query))
                    answered.insert(service)
                    registered += apply(registrations: outcomes, to: batch, service: service, now: now)
                    // Nothing left: the rest would be refused the same way.
                    if accounts[service]?.problem == .quotaExhausted { break batches }
                } catch {
                    switch handle(error, numbers: batch.map(\.id), service: service, now: now) {
                    case .goOn: break
                    case .stopService: break batches
                    case .stopAll:
                        offline = true
                        break batches
                    }
                }
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
        services: for service in usable where !offline {
            guard let items = toFetch[service], let provider = provider(for: service) else { continue }
            for batch in TrackingSchedule.batches(items, size: provider.maxBatch) {
                do {
                    let outcomes = try await provider.fetch(batch.map(\.query))
                    answered.insert(service)
                    apply(outcomes, to: batch, now: now)
                } catch {
                    switch handle(error, numbers: batch.map(\.id), service: service, now: now) {
                    case .goOn: break
                    case .stopService: continue services
                    case .stopAll: break services
                    }
                }
                try? await Task.sleep(for: .milliseconds(400))
            }
        }

        if !answered.isEmpty {
            lastRefresh = Date()
            lastError = nil
        }
        // The count of registrations left, after using some and now and then.
        for service in answered {
            let account = accounts[service]
            let used = registered > 0 && service == registrar
            guard used || account?.quota == nil || force || now.timeIntervalSince(account?.quotaCheckedAt ?? .distantPast) > 6 * 3600,
                  let provider = provider(for: service), let quota = try? await provider.quota() else { continue }
            noteQuota(quota, for: service)
        }
        if registered > 0 {
            // A number just registered usually has its first news within the minute.
            refreshSoon(after: 20)
        } else if let service = registrar, accounts[service]?.problem == .quotaExhausted, hasFallback(for: service) {
            // It ran out just now: the parcels still waiting go to the other service.
            refreshSoon(after: 2)
        }
    }

    /// Puts registration results into their deliveries. Returns how many were registered.
    private func apply(registrations outcomes: [RegistrationOutcome], to batch: [Item], service: TrackingService, now: Date) -> Int {
        let byNumber = Dictionary(outcomes.map { (CarrierDetector.normalize($0.number), $0) }, uniquingKeysWith: { first, _ in first })
        var changed: [Delivery] = []
        var registered = 0
        for (id, query) in batch {
            // As the delivery is now: it may have been edited or removed while the request ran.
            guard let delivery = store.delivery(id), let outcome = byNumber[query.number],
                  delivery.trackingNumber.map(CarrierDetector.normalize) == query.number else { continue }
            switch outcome.result {
            case .registered(let detected):
                registered += 1
                changed.append(TrackingMerge.registered(delivery, outcome: outcome, providerID: service.rawValue, now: now))
                AppLog.write("Delivery Hub: \(service.name) follows \(DeliveryFormatting.redacted(query.number))\(detected ? " (it chose the carrier)" : "").")
            case .failed(.quotaExhausted):
                accounts[service, default: Account()].problem = .quotaExhausted
                AppLog.write("Delivery Hub: no \(service.name) registrations left, so \(DeliveryFormatting.redacted(query.number)) isn't followed by it.")
            case .failed(let failure):
                var updated = TrackingMerge.apply(failure, to: delivery, now: now)
                // It wants a postcode that wasn't sent, and Settings has one: the next pass
                // sends it. Only once: with a postcode sent, the complaint stays.
                if failure == .needsPostcode, query.postcode == nil, settings.defaultPostcode.trimmedOrNil != nil {
                    updated.tracking?.problem = nil
                }
                changed.append(updated)
                AppLog.write("Delivery Hub: \(service.name) wouldn't follow \(DeliveryFormatting.redacted(query.number)): \(failure).")
            }
        }
        store.merge(changed)
        return registered
    }

    /// Puts statuses into their deliveries, and notifies of the changes worth a notification.
    private func apply(_ outcomes: [TrackingOutcome], to batch: [Item], now: Date) {
        let byNumber = Dictionary(outcomes.map { (CarrierDetector.normalize($0.number), $0) }, uniquingKeysWith: { first, _ in first })
        var changed: [Delivery] = []
        var changes: [(Delivery, TrackingMerge.Change)] = []
        for (id, query) in batch {
            guard let delivery = store.delivery(id), let outcome = byNumber[query.number],
                  delivery.trackingNumber.map(CarrierDetector.normalize) == query.number else { continue }
            switch outcome {
            case .info(let snapshot):
                let result = TrackingMerge.apply(snapshot, to: delivery, now: now, options: settings.mergeOptions)
                changed.append(result.delivery)
                if let change = result.change {
                    changes.append((result.delivery, change))
                    AppLog.write("Delivery Hub: \(DeliveryFormatting.redacted(query.number)) is now \(change.to.rawValue).")
                }
            case .failed(_, let failure):
                changed.append(TrackingMerge.apply(failure, to: delivery, now: now))
                if failure != .noInfoYet {
                    AppLog.write("Delivery Hub: no status for \(DeliveryFormatting.redacted(query.number)): \(failure).")
                }
            }
        }
        store.merge(changed)
        if settings.notifiesStatusChanges {
            for (delivery, change) in changes {
                DeliveryNotifications.statusChanged(delivery, change: change, catalog: store.catalog)
            }
        }
    }

    /// What to do after a request failed as a whole.
    private enum Next {
        /// Only this request failed: the next one may work.
        case goOn
        /// The service won't answer anything now: its key, its plan or its pace.
        case stopService
        /// Offline: nothing will answer.
        case stopAll
    }

    /// Notes a request that failed as a whole.
    private func handle(_ error: Error, numbers ids: [UUID], service: TrackingService, now: Date) -> Next {
        guard let error = error as? TrackingError else {
            lastError = "Couldn't reach \(service.name): \(error.localizedDescription)"
            AppLog.write("Delivery Hub: couldn't reach \(service.name): \(error.localizedDescription)")
            store.merge(ids.compactMap(store.delivery).map { TrackingMerge.applyRequestFailure(to: $0, now: now) })
            return .stopAll
        }
        lastError = error.message
        AppLog.write("Delivery Hub: \(service.name) refused a request: \(error)")
        switch error {
        case .invalidKey:
            accounts[service, default: Account()].problem = .invalidKey
            return .stopService
        case .rateLimited, .noPlan:
            return .stopService
        case .server, .badResponse, .service:
            store.merge(ids.compactMap(store.delivery).map { TrackingMerge.applyRequestFailure(to: $0, now: now) })
            return .goOn
        }
    }

    /// The demo's state: a key set, most of the allowance left, news a few minutes old.
    func showSample() {
        guard !runs else { return }
        saved = [.seventeenTrack]
        accounts[.seventeenTrack] = Account(quota: TrackingQuota(total: 200, used: 57, remaining: 143))
        lastRefresh = Date().addingTimeInterval(-300)
    }
}

// MARK: - Keychain and network

struct KeychainError: LocalizedError {
    let status: OSStatus
    var errorDescription: String? {
        (SecCopyErrorMessageString(status, nil) as String?) ?? "Keychain error \(status)"
    }
}

/// The login keychain, as generic passwords under the app's own service name.
struct KeychainStore: SecretStore {
    let service: String

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func read(_ account: String) throws -> String? {
        var query = query(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return (result as? Data).map { String(decoding: $0, as: UTF8.self) }
    }

    func write(_ secret: String, account: String) throws {
        let data = Data(secret.utf8)
        let status = SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw KeychainError(status: status) }
        var item = query(account)
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = "Delivery Hub tracking key"
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw KeychainError(status: added) }
    }

    func delete(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}

/// Keeps secrets for as long as the app runs: the demo's stand-in for the keychain.
final class MemorySecretStore: SecretStore, @unchecked Sendable {
    private var secrets: [String: String] = [:]
    private let lock = NSLock()

    func read(_ account: String) throws -> String? { lock.withLock { secrets[account] } }
    func write(_ secret: String, account: String) throws { lock.withLock { secrets[account] = secret } }
    func delete(_ account: String) throws { lock.withLock { secrets[account] = nil } }
}

/// Sends the tracking service's requests. No cookies, no cache: nothing of a request is kept.
struct URLSessionTransport: HTTPTransport {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await Self.session.data(for: urlRequest)
        return HTTPResponse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }
}

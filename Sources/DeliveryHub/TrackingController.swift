import AppKit
import Combine
import DeliveryHubCore
import Foundation
import Security

/// Keeps deliveries' statuses up to date through the tracking service, with the user's own
/// key. Without a key it does nothing at all: no timers that reach the network, no keychain
/// reads, and the app works by hand.
@MainActor
final class TrackingController: ObservableObject {
    /// What stops tracking altogether, shown as a card in the menu and in Settings.
    enum Problem: Equatable {
        /// The service no longer accepts the key.
        case invalidKey
        /// No registrations left: deliveries already registered are still followed.
        case quotaExhausted
        /// The key couldn't be read from the keychain.
        case keychain(String)
    }

    static let keyAccount = "tracking.17track.apiKey"
    /// Whether a key is saved, kept in the defaults so the keychain isn't touched (and macOS
    /// doesn't ask about it) until there's something to track.
    private static let hasKeyDefault = "trackingKeySaved"

    @Published private(set) var hasKey: Bool
    @Published private(set) var quota: TrackingQuota?
    @Published private(set) var problem: Problem?
    @Published private(set) var isRefreshing = false
    /// When the service last answered.
    @Published private(set) var lastRefresh: Date?
    /// Why the last request failed (offline, the service down); nil once one works.
    @Published private(set) var lastError: String?

    private let store: DeliveryStore
    private let settings: SettingsStore
    private let secrets: SecretStore
    private let transport: HTTPTransport
    private let defaults: UserDefaults
    private var key: String?
    private var timer: Timer?
    private var kick: Task<Void, Never>?
    private var quotaCheckedAt: Date?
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
        hasKey = defaults.bool(forKey: Self.hasKeyDefault)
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
        refreshSoon(after: 3)
    }

    /// A key is set and tracking is switched on.
    var isOn: Bool { hasKey && settings.tracksAutomatically }

    // MARK: - The key

    /// Checks the key with the service and, if it's accepted, saves it in the keychain.
    /// Returns what went wrong, nil when all is well.
    func setKey(_ text: String) async -> String? {
        guard let candidate = text.trimmedOrNil else { return "Paste the key from your 17TRACK account." }
        do {
            let quota = try await SeventeenTrackProvider(key: candidate, transport: transport).quota()
            try secrets.write(candidate, account: Self.keyAccount)
            key = candidate
            self.quota = quota
            quotaCheckedAt = Date()
            hasKey = true
            defaults.set(true, forKey: Self.hasKeyDefault)
            problem = nil
            lastError = nil
            AppLog.write("Delivery Hub: tracking key saved. \(quota.remaining) of \(quota.total) registrations left.")
            refreshSoon(after: 0.5)
            return nil
        } catch let error as TrackingError {
            return error == .invalidKey ? "17TRACK didn't accept this key. Copy it again from your account's settings." : error.message
        } catch let error as KeychainError {
            return "The key works, but it couldn't be saved in your keychain: \(error.localizedDescription)"
        } catch {
            return "Couldn't reach 17TRACK: \(error.localizedDescription)"
        }
    }

    /// Asks the service how many registrations are left, to check a saved key still works.
    func checkKey() async -> String? {
        guard let provider = provider() else {
            if case .keychain(let message) = problem { return message }
            return "No key is saved."
        }
        do {
            quota = try await provider.quota()
            quotaCheckedAt = Date()
            if problem == .invalidKey { problem = nil }
            if problem == .quotaExhausted, (quota?.remaining ?? 0) > 0 { problem = nil }
            lastError = nil
            return nil
        } catch let error as TrackingError {
            if error == .invalidKey { problem = .invalidKey }
            return error.message
        } catch {
            return "Couldn't reach 17TRACK: \(error.localizedDescription)"
        }
    }

    /// Forgets the key. Numbers already registered stay registered at the service, and are
    /// recognized if the same account's key is set again.
    func removeKey() {
        do {
            try secrets.delete(Self.keyAccount)
        } catch {
            AppLog.write("Delivery Hub: couldn't remove the tracking key from the keychain: \(error)")
        }
        key = nil
        hasKey = false
        defaults.set(false, forKey: Self.hasKeyDefault)
        quota = nil
        problem = nil
        lastError = nil
        AppLog.write("Delivery Hub: tracking key removed.")
    }

    /// The service with the saved key, read from the keychain the first time it's needed.
    private func provider() -> SeventeenTrackProvider? {
        guard hasKey else { return nil }
        if key == nil {
            do {
                key = try secrets.read(Self.keyAccount)
                if key == nil {
                    // Removed from the keychain behind the app's back.
                    hasKey = false
                    defaults.set(false, forKey: Self.hasKeyDefault)
                    return nil
                }
                if case .keychain = problem { problem = nil }
            } catch {
                problem = .keychain(error.localizedDescription)
                AppLog.write("Delivery Hub: couldn't read the tracking key from the keychain: \(error)")
                return nil
            }
        }
        return key.map { SeventeenTrackProvider(key: $0, transport: transport) }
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

    /// Registers the deliveries that need it and asks about the ones due. `force` (the refresh
    /// button) asks about all of them, at most once a minute each.
    func refresh(force: Bool = false) async {
        guard runs, isOn, !isRefreshing, problem != .invalidKey else { return }
        // A keychain that refused is asked again only when the user asks.
        if case .keychain = problem, !force { return }

        let now = Date()
        let today = DayStamp(now)
        let catalog = store.catalog
        var toRegister: [(id: UUID, query: TrackingQuery)] = []
        var toFetch: [(id: UUID, query: TrackingQuery)] = []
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
            if TrackingSchedule.needsRegistration(delivery, providerID: SeventeenTrack.id) {
                // One the service refused waits for the user to change something.
                if delivery.tracking?.problem == nil, problem != .quotaExhausted {
                    toRegister.append((delivery.id, query))
                }
            } else if TrackingSchedule.isDue(delivery, now: now, today: today, force: force) {
                query.carrier = delivery.tracking?.registeredCarrier ?? query.carrier
                toFetch.append((delivery.id, query))
            }
        }
        store.merge(flagged)
        guard !toRegister.isEmpty || !toFetch.isEmpty else { return }
        guard let provider = provider() else { return }

        isRefreshing = true
        defer { isRefreshing = false }
        var answered = false
        var registered = 0

        for batch in TrackingSchedule.batches(toRegister, size: provider.maxBatch) {
            do {
                let outcomes = try await provider.register(batch.map(\.query))
                answered = true
                registered += apply(registrations: outcomes, to: batch, now: now)
            } catch {
                if handle(error, numbers: batch.map(\.id), now: now) { return }
            }
            try? await Task.sleep(for: .milliseconds(400))
        }
        for batch in TrackingSchedule.batches(toFetch, size: provider.maxBatch) {
            do {
                let outcomes = try await provider.fetch(batch.map(\.query))
                answered = true
                apply(outcomes, to: batch, now: now)
            } catch {
                if handle(error, numbers: batch.map(\.id), now: now) { return }
            }
            try? await Task.sleep(for: .milliseconds(400))
        }

        if answered {
            lastRefresh = Date()
            lastError = nil
        }
        // The count of registrations left, after using some and now and then.
        if answered, registered > 0 || quota == nil || force || now.timeIntervalSince(quotaCheckedAt ?? .distantPast) > 6 * 3600 {
            if let fresh = try? await provider.quota() {
                quota = fresh
                quotaCheckedAt = Date()
                if problem == .quotaExhausted, fresh.remaining > 0 { problem = nil }
            }
        }
        // A number just registered usually has its first news within the minute.
        if registered > 0 { refreshSoon(after: 20) }
    }

    /// Puts registration results into their deliveries. Returns how many were registered.
    private func apply(registrations outcomes: [RegistrationOutcome], to batch: [(id: UUID, query: TrackingQuery)], now: Date) -> Int {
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
                changed.append(TrackingMerge.registered(delivery, outcome: outcome, providerID: SeventeenTrack.id, now: now))
                AppLog.write("Delivery Hub: tracking \(DeliveryFormatting.redacted(query.number))\(detected ? " (the service chose the carrier)" : "").")
            case .failed(.quotaExhausted):
                problem = .quotaExhausted
                AppLog.write("Delivery Hub: no tracking registrations left, so \(DeliveryFormatting.redacted(query.number)) isn't tracked.")
            case .failed(let failure):
                var updated = TrackingMerge.apply(failure, to: delivery, now: now)
                // It wants a postcode that wasn't sent, and Settings has one: the next pass
                // sends it. Only once: with a postcode sent, the complaint stays.
                if failure == .needsPostcode, query.postcode == nil, settings.defaultPostcode.trimmedOrNil != nil {
                    updated.tracking?.problem = nil
                }
                changed.append(updated)
                AppLog.write("Delivery Hub: the service wouldn't track \(DeliveryFormatting.redacted(query.number)): \(failure).")
            }
        }
        store.merge(changed)
        return registered
    }

    /// Puts statuses into their deliveries, and notifies of the changes worth a notification.
    private func apply(_ outcomes: [TrackingOutcome], to batch: [(id: UUID, query: TrackingQuery)], now: Date) {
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

    /// Notes a request that failed as a whole. True when nothing more should be tried now.
    private func handle(_ error: Error, numbers ids: [UUID], now: Date) -> Bool {
        if let error = error as? TrackingError {
            lastError = error.message
            AppLog.write("Delivery Hub: the tracking service refused a request: \(error)")
            if error == .invalidKey {
                problem = .invalidKey
                return true
            }
            if error == .rateLimited { return true }
        } else {
            lastError = "Couldn't reach 17TRACK: \(error.localizedDescription)"
            AppLog.write("Delivery Hub: couldn't reach the tracking service: \(error.localizedDescription)")
        }
        store.merge(ids.compactMap(store.delivery).map { TrackingMerge.applyRequestFailure(to: $0, now: now) })
        // Offline: the other batches would fail the same way.
        return !(error is TrackingError)
    }

    /// The demo's state: a key set, most of the allowance left, news a few minutes old.
    func showSample() {
        guard !runs else { return }
        hasKey = true
        quota = TrackingQuota(total: 200, used: 57, remaining: 143)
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

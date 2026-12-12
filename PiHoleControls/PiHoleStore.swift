import Foundation
import SwiftUI
import Combine
import Network
import PiHoleKit

@MainActor
final class PiHoleStore: ObservableObject {
    /// Factory closure type for creating Pi-hole clients
    typealias ClientFactory = (String, String, Bool) -> (any PiHoleClientProtocol)?

    @Published var host: String {
        didSet {
            defaults.set(host, forKey: "piholeHost")
            if oldValue != host { configurationDidChange() }
        }
    }
    @Published var allowSelfSignedCert: Bool {
        didSet {
            defaults.set(allowSelfSignedCert, forKey: "allowSelfSignedCert")
            if oldValue != allowSelfSignedCert { configurationDidChange() }
        }
    }
    @Published var defaultDisableMinutes: Int {
        didSet { defaults.set(defaultDisableMinutes, forKey: "defaultDisableMinutes") }
    }

    // Token with Keychain backing
    @Published var token: String {
        didSet {
            if oldValue != token {
                configurationDidChange()
                do { try tokenStorage.save(token) }
                catch { lastError = "Could not save API token: \(error.localizedDescription)" }
            }
        }
    }

    // UI state
    @Published var isBlockingEnabled: Bool?
    @Published var isLoading: Bool = false
    @Published var lastError: String?
    @Published var remainingDisableSeconds: Int?
    private var isNetworkAvailable = true

    // Auto refresh
    private var refreshTask: Task<Void, Never>?
    private var operation: Task<Void, Never>?
    private var countdownTimer: Timer?
    private var disableDeadline: Date?
    private let refreshIntervalSeconds: TimeInterval = 20

    // Retry configuration (baseRetryDelay injectable for testing)
    let baseRetryDelay: TimeInterval

    // Network monitoring
    private let networkMonitor = NWPathMonitor()
    private let networkMonitorQueue = DispatchQueue(label: "NetworkMonitor")
    private var networkDebounceTask: Task<Void, Never>?
    private let networkDebounceInterval: TimeInterval = 0.5

    // Dependency injection for testing
    private let makeClientFn: ClientFactory
    private let defaults: UserDefaults
    private let tokenStorage: TokenStorage
    private let now: () -> Date
    private var configurationID = UUID()

    private var trimmedHost: String { host.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedToken: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isConfigured: Bool { !trimmedHost.isEmpty && !trimmedToken.isEmpty }
    var primaryAction: BlockingRequest {
        .primaryAction(enabled: isBlockingEnabled, pauseSeconds: defaultDisableMinutes == 0 ? nil : defaultDisableMinutes * 60)
    }
    var preferences: UserDefaults { defaults }

    /// Default client factory that creates real PiHoleClient instances
    static let defaultClientFactory: ClientFactory = { host, token, allowSelfSigned in
        PiHoleClient(host: host, token: token, allowSelfSignedCert: allowSelfSigned)
    }

    init(clientFactory: ClientFactory? = nil, baseRetryDelay: TimeInterval = 1.0,
         defaults: UserDefaults = .standard, tokenStorage: TokenStorage? = nil,
         monitorNetwork: Bool = true, now: @escaping () -> Date = Date.init) {
        let tokenStorage = tokenStorage ?? .keychain
        self.makeClientFn = clientFactory ?? Self.defaultClientFactory
        self.baseRetryDelay = baseRetryDelay
        self.defaults = defaults
        self.tokenStorage = tokenStorage
        self.now = now
        host = defaults.string(forKey: "piholeHost") ?? ""
        allowSelfSignedCert = defaults.bool(forKey: "allowSelfSignedCert")
        let minutes = defaults.object(forKey: "defaultDisableMinutes") as? Int ?? 5
        defaultDisableMinutes = Self.pauseMinutes.contains(minutes) ? minutes : 5

        let legacyKey = "piholeToken"
        var saved = tokenStorage.load()
        if saved == nil, let legacy = defaults.string(forKey: legacyKey), !legacy.isEmpty {
            do {
                try tokenStorage.save(legacy)
                saved = legacy
            } catch {
                // Keep the legacy value for a later migration attempt.
                lastError = "Could not move the API token to Keychain."
            }
        }
        if saved != nil { defaults.removeObject(forKey: legacyKey) }
        // Loading a credential is not an edit. Do not trigger the saving observer.
        _token = Published(initialValue: saved ?? "")

        // Start network monitoring
        if monitorNetwork { startNetworkMonitoring() }
    }

    deinit {
        networkMonitor.cancel()
    }

    static let pauseMinutes = [5, 30, 60, 0] // Zero is the saved "until resumed" option.

    private func configurationDidChange() {
        configurationID = UUID()
        operation?.cancel()
        operation = nil
        stopDisableCountdown()
        isBlockingEnabled = nil
        isLoading = false
        lastError = nil
    }

    // MARK: - Network Monitoring

    private func startNetworkMonitoring() {
        networkMonitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasAvailable = self.isNetworkAvailable
                self.isNetworkAvailable = path.status == .satisfied

                // If network became available, trigger a debounced refresh
                if !wasAvailable && self.isNetworkAvailable {
                    self.scheduleNetworkRefresh()
                }
            }
        }
        networkMonitor.start(queue: networkMonitorQueue)
    }

    private func scheduleNetworkRefresh() {
        networkDebounceTask?.cancel()
        let debounceNanos = UInt64(networkDebounceInterval * 1_000_000_000)
        networkDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: debounceNanos)
            guard !Task.isCancelled, let self else { return }
            self.refreshStatus()
        }
    }

    private func makeClient() -> (any PiHoleClientProtocol)? {
        makeClientFn(trimmedHost, trimmedToken, allowSelfSignedCert)
    }

    // MARK: - Connection test (used by settings UI)

    enum ConnectionTestResult {
        case success
        case failure(String)
    }

    func testConnection() async -> ConnectionTestResult {
        if host != trimmedHost { host = trimmedHost }
        if token != trimmedToken { token = trimmedToken }

        guard let client = makeClient() else {
            return .failure("Enter a valid host and API token first.")
        }
        do {
            _ = try await client.blocking(.status)
            return .success
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return .failure(message)
        }
    }

    // MARK: - Blocking

    @discardableResult
    func toggleBlocking() -> Task<Void, Never>? { perform(primaryAction) }

    @discardableResult
    func refreshStatus() -> Task<Void, Never>? { perform(.status) }

    @discardableResult
    func perform(_ request: BlockingRequest) -> Task<Void, Never>? {
        guard !isLoading else { return nil }
        guard isConfigured, let client = makeClient() else {
            lastError = "Enter a valid host and API token in Settings."
            return nil
        }

        // Reserve the operation synchronously, before another click or settings edit.
        let context = configurationID
        isLoading = true
        lastError = nil
        operation = Task {
            defer {
                if context == configurationID {
                    isLoading = false
                    operation = nil
                }
            }
            do {
                try Task.checkCancellation()
                let enabled = try await send(request, to: client)
                guard context == configurationID else { return }
                isBlockingEnabled = enabled
                let deadline = request.deadline(afterConfirmation: enabled, at: now(), previous: disableDeadline)
                if deadline != disableDeadline { setCountdown(deadline) }
            } catch {
                guard context == configurationID, !Task.isCancelled else { return }
                isBlockingEnabled = nil
                stopDisableCountdown()
                lastError = error.localizedDescription
            }
        }
        return operation
    }

    private func send(_ request: BlockingRequest, to client: any PiHoleClientProtocol) async throws -> Bool {
        // Only reads can be repeated after an ambiguous failure. A second pause
        // could restart the server timer even if the original response was lost.
        var retries = 0
        while true {
            try Task.checkCancellation()
            do {
                return try await client.blocking(request)
            } catch {
                guard request == .status, retries < 2, !Task.isCancelled else { throw error }
                if let api = error as? PiHoleClient.PiHoleError {
                    guard case .invalidResponse(let code?, _, _, _) = api, code >= 500,
                          !api.isLegacyServerError else { throw error }
                } else if let url = error as? URLError {
                    guard [.timedOut, .networkConnectionLost, .cannotConnectToHost].contains(url.code) else { throw error }
                } else { throw error }
                retries += 1
                try await Task.sleep(for: .seconds(baseRetryDelay * Double(retries)))
            }
        }
    }

    // MARK: - Auto refresh

    func startAutoRefresh() {
        stopAutoRefresh()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshStatus()?.value
                try? await Task.sleep(nanoseconds: UInt64(self.refreshIntervalSeconds * 1_000_000_000))
            }
        }
    }

    func stopAutoRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
        networkDebounceTask?.cancel()
    }

    // MARK: - Disable countdown

    private func setCountdown(_ deadline: Date?) {
        stopDisableCountdown()
        guard let deadline else { return }
        disableDeadline = deadline
        updateDisableCountdown()
        guard disableDeadline != nil else { return }

        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateDisableCountdown()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        countdownTimer = timer
    }

    func updateDisableCountdown() {
        guard let disableDeadline else { return }
        let remaining = max(0, Int(ceil(disableDeadline.timeIntervalSince(now()))))
        if remaining == 0 { handleDisableCountdownFinished() }
        else { remainingDisableSeconds = remaining }
    }

    private func handleDisableCountdownFinished() {
        // The server owns expiry. Never override another client's newer blocking decision.
        stopDisableCountdown()
        refreshStatus()
    }

    private func stopDisableCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        disableDeadline = nil
        remainingDisableSeconds = nil
    }
}

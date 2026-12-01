import Foundation

@MainActor
public final class PiHoleWidgetService {
    public enum Action: Sendable { case pause, resume }
    public enum Failure: Error, LocalizedError {
        case missingServer, missingCredential, unavailable, configurationChanged, busy

        public var errorDescription: String? {
            switch self {
            case .missingServer: "Open Pi-hole Controls and choose a saved server."
            case .missingCredential: "Open Pi-hole Controls to make this server's credential available."
            case .unavailable: "Could not confirm the change. Check your network or VPN and refresh the app."
            case .configurationChanged: "The server configuration changed. Refresh the widget and try again."
            case .busy: "A Pi-hole action is already running. Try again in a moment."
            }
        }
    }

    private let store: PiHoleWidgetStore
    private let token: (ServerConfiguration) -> String?
    private let clientFactory: (ServerConfiguration, String) -> (any PiHoleClientProtocol)?
    private let now: () -> Date
    private let timeout: Duration
    private var actionInProgress = false
    private var generation = UUID()

    public init(store: PiHoleWidgetStore, token: @escaping (ServerConfiguration) -> String?,
                clientFactory: @escaping (ServerConfiguration, String) -> (any PiHoleClientProtocol)? = {
                    PiHoleClient(host: $0.host, token: $1, allowSelfSignedCert: $0.allowSelfSignedCert)
                }, now: @escaping () -> Date = Date.init, timeout: Duration = .seconds(10)) {
        self.store = store
        self.token = token
        self.clientFactory = clientFactory
        self.now = now
        self.timeout = timeout
    }

    public func refresh(serverID: UUID?) async -> PiHoleWidgetStatus? {
        guard let server = store.server(id: serverID) else { return nil }
        if actionInProgress { return store.status(for: server) }
        let capturedGeneration = generation
        guard let credential = token(server), !credential.isEmpty,
              let client = clientFactory(server, credential) else {
            return recordFailure(server, issue: .credentialUnavailable)
        }
        do {
            let enabled = try await bounded { try await client.fetchStatus() }
            guard store.server(id: server.id) == server, token(server) == credential else { return nil }
            guard generation == capturedGeneration else { return store.status(for: server) }
            let status = PiHoleWidgetStatus(server: server, isBlockingEnabled: enabled, updatedAt: now())
            store.save(status)
            return status
        } catch {
            guard store.server(id: server.id) == server else { return nil }
            guard !Task.isCancelled, generation == capturedGeneration else { return store.status(for: server) }
            return recordFailure(server, issue: .unreachable)
        }
    }

    public func perform(_ action: Action, serverID: UUID) async throws {
        guard !actionInProgress else { throw Failure.busy }
        guard let server = store.server(id: serverID) else { throw Failure.missingServer }
        guard let credential = token(server), !credential.isEmpty,
              let client = clientFactory(server, credential) else {
            _ = recordFailure(server, issue: .credentialUnavailable)
            throw Failure.missingCredential
        }
        actionInProgress = true
        generation = UUID()
        defer { actionInProgress = false }
        let seconds = store.defaultPauseSeconds
        do {
            let enabled = try await bounded {
                switch action {
                case .pause: try await client.disableBlocking(durationSeconds: seconds)
                case .resume: try await client.enableBlocking()
                }
                return try await client.fetchStatus()
            }
            guard store.server(id: server.id) == server, token(server) == credential else {
                throw Failure.configurationChanged
            }
            store.save(PiHoleWidgetStatus(server: server, isBlockingEnabled: enabled, updatedAt: now()))
        } catch {
            // A timeout can occur after Pi-hole accepted the mutation. Never
            // infer success or retry a pause, which could extend its duration.
            if store.server(id: server.id) == server { _ = recordFailure(server, issue: .unreachable) }
            if let failure = error as? Failure { throw failure }
            throw Failure.unavailable
        }
    }

    private func recordFailure(_ server: ServerConfiguration, issue: PiHoleWidgetStatus.Issue) -> PiHoleWidgetStatus {
        let cached = store.status(for: server)
        let status = PiHoleWidgetStatus(server: server, isBlockingEnabled: cached?.isBlockingEnabled,
                                       updatedAt: cached?.updatedAt, issue: issue)
        store.save(status)
        return status
    }

    private func bounded<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        let timeout = timeout
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw Failure.unavailable
            }
            defer { group.cancelAll() }
            guard let value = try await group.next() else { throw Failure.unavailable }
            return value
        }
    }
}

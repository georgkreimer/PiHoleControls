import Foundation
import Testing
@testable import PiHoleKit

@Suite("Widget controls")
@MainActor
struct PiHoleWidgetTests {
    private func withStore(_ body: (PiHoleWidgetStore, ServerConfiguration) async throws -> Void) async throws {
        let suite = "PiHoleWidgetTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let configurations = ServerConfigurationStore(suiteName: suite)
        let server = ServerConfiguration(name: "Fixture", host: "https://pihole.example.ts.net")
        configurations.add(server)
        try await body(PiHoleWidgetStore(defaults: defaults, configurations: configurations), server)
    }

    @Test func defaultPauseDurationIsValidatedAndPersisted() async throws {
        try await withStore { store, _ in
            #expect(store.defaultPauseSeconds == 300)
            store.defaultPauseSeconds = 900
            #expect(store.defaultPauseSeconds == 900)
            store.defaultPauseSeconds = -1
            #expect(store.defaultPauseSeconds == 300)
            store.defaultPauseSeconds = 0
            #expect(store.defaultPauseSeconds == 300)
        }
    }

    @Test func explicitDeletedServerNeverFallsBackToAnother() async throws {
        try await withStore { store, server in
            #expect(store.server(id: UUID()) == nil)
            #expect(store.server(id: nil) == server)
            let other = ServerConfiguration(name: "Other", host: "https://other.example.ts.net")
            store.configurations.add(other)
            store.preferredServerID = other.id
            #expect(store.server(id: nil) == other)
            #expect(store.server(id: server.id) == server)
        }
    }

    @Test func cachedStatusCannotCrossConfigurationChanges() async throws {
        try await withStore { store, server in
            store.save(PiHoleWidgetStatus(server: server, isBlockingEnabled: true, updatedAt: .now))
            #expect(store.status(for: server)?.isBlockingEnabled == true)
            var changed = server
            changed.host = "https://replacement.example.ts.net"
            store.configurations.update(changed)
            #expect(store.status(for: changed) == nil)
            store.removeStatus(for: server.id)
            #expect(store.status(for: server) == nil)
        }
    }

    @Test func pauseUsesCurrentAppDefaultAndOnlySelectedServer() async throws {
        try await withStore { store, server in
            let client = WidgetMockClient()
            var selected: UUID?
            let service = PiHoleWidgetService(store: store, token: { _ in "fixture-token" }, clientFactory: { config, _ in
                selected = config.id
                return client
            })
            store.defaultPauseSeconds = 900
            try await service.perform(.pause, serverID: server.id)
            #expect(selected == server.id)
            #expect(await client.pauses == [900])
            #expect(await client.enables == 0)
            #expect(store.status(for: server)?.isBlockingEnabled == false)
            store.defaultPauseSeconds = 60
            try await service.perform(.pause, serverID: server.id)
            #expect(await client.pauses == [900, 60])
        }
    }

    @Test func pauseExpiresLocallyEvenAfterARefresh() async throws {
        try await withStore { store, server in
            var date = Date(timeIntervalSince1970: 1_000)
            let expiry = date.addingTimeInterval(300)
            let client = WidgetMockClient()
            let service = PiHoleWidgetService(store: store, token: { _ in "fixture" },
                clientFactory: { _, _ in client }, now: { date })
            try await service.perform(.pause, serverID: server.id)
            #expect(await client.reads == 0)
            date.addTimeInterval(30)
            let refreshed = await service.refresh(serverID: server.id)
            #expect(refreshed?.expiresAt == expiry)
            #expect(refreshed?.state(at: expiry.addingTimeInterval(-1)) == .paused)
            #expect(refreshed?.state(at: expiry) == .unavailable)
            #expect(await client.enables == 0)
            date = expiry
            let stillPaused = await service.refresh(serverID: server.id)
            #expect(stillPaused?.pauseDeadline == nil)
            #expect(stillPaused?.state(at: date) == .paused)
            #expect(await client.enables == 0)
        }
    }

    @Test func resumeIsExplicitRatherThanInvertingCachedStatus() async throws {
        try await withStore { store, server in
            let client = WidgetMockClient()
            store.save(PiHoleWidgetStatus(server: server, isBlockingEnabled: true, updatedAt: .distantPast))
            let service = PiHoleWidgetService(store: store, token: { _ in "fixture-token" }, clientFactory: { _, _ in client })
            try await service.perform(.resume, serverID: server.id)
            #expect(await client.enables == 1)
            #expect(await client.pauses.isEmpty)
            #expect(store.status(for: server)?.isBlockingEnabled == true)
        }
    }

    @Test func missingCredentialsAndDeletedServersCannotMutate() async throws {
        try await withStore { store, server in
            let client = WidgetMockClient()
            let service = PiHoleWidgetService(store: store, token: { _ in nil }, clientFactory: { _, _ in client })
            await #expect(throws: PiHoleWidgetService.Failure.self) { try await service.perform(.pause, serverID: server.id) }
            await #expect(throws: PiHoleWidgetService.Failure.self) { try await service.perform(.resume, serverID: UUID()) }
            #expect(await client.pauses.isEmpty)
            #expect(await client.enables == 0)
            #expect(store.status(for: server)?.issue == .credentialUnavailable)
        }
    }

    @Test func failedRefreshKeepsOriginalTimestampAndMarksCacheAsStale() async throws {
        try await withStore { store, server in
            let client = WidgetMockClient()
            let date = Date(timeIntervalSince1970: 1_000)
            let service = PiHoleWidgetService(store: store, token: { _ in "fixture-token" },
                                             clientFactory: { _, _ in client }, now: { date })
            _ = await service.refresh(serverID: server.id)
            await client.failRequests()
            let status = await service.refresh(serverID: server.id)
            #expect(status?.isBlockingEnabled == true)
            #expect(status?.updatedAt == date)
            #expect(status?.issue == .unreachable)
            #expect(await client.enables == 0)
            #expect(await client.pauses.isEmpty)
        }
    }

    @Test func failedActionDoesNotOptimisticallyFlipOrLeakNetworkErrors() async throws {
        try await withStore { store, server in
            let client = WidgetMockClient()
            await client.failRequests()
            let service = PiHoleWidgetService(store: store, token: { _ in "fixture-token" }, clientFactory: { _, _ in client })
            do {
                try await service.perform(.pause, serverID: server.id)
                Issue.record("Expected a failed mutation")
            } catch {
                #expect(!error.localizedDescription.contains("fixture-token"))
            }
            #expect(store.status(for: server)?.isBlockingEnabled == nil)
            #expect(store.status(for: server)?.issue == .unreachable)
            #expect(await client.pauses.count == 1)
        }
    }

    @Test func totalTimeoutCancelsWithoutRetryOrAutomaticEnable() async throws {
        try await withStore { store, server in
            let client = WidgetMockClient()
            await client.delayRequests()
            let service = PiHoleWidgetService(store: store, token: { _ in "fixture-token" },
                                             clientFactory: { _, _ in client }, timeout: .milliseconds(10))
            await #expect(throws: PiHoleWidgetService.Failure.self) { try await service.perform(.pause, serverID: server.id) }
            #expect(await client.pauses == [300])
            #expect(await client.enables == 0)
            #expect(store.status(for: server)?.isBlockingEnabled == nil)
        }
    }

    @Test func olderRefreshCannotOverwriteCompletedAction() async throws {
        try await withStore { store, server in
            let client = WidgetMockClient()
            let gate = WidgetGate()
            await client.holdNextRequest(gate)
            let service = PiHoleWidgetService(store: store, token: { _ in "fixture-token" }, clientFactory: { _, _ in client })
            let refresh = Task { await service.refresh(serverID: server.id) }
            await gate.waitUntilEntered()
            try await service.perform(.pause, serverID: server.id)
            await gate.release()
            let staleResult = await refresh.value
            #expect(store.status(for: server)?.isBlockingEnabled == false)
            #expect(staleResult?.isBlockingEnabled == false)
        }
    }

    @Test func concurrentActionsDoNotSendConflictingMutations() async throws {
        try await withStore { store, server in
            let client = WidgetMockClient()
            let gate = WidgetGate()
            await client.holdNextRequest(gate)
            let service = PiHoleWidgetService(store: store, token: { _ in "fixture-token" }, clientFactory: { _, _ in client })
            let pause = Task { try await service.perform(.pause, serverID: server.id) }
            await gate.waitUntilEntered()
            await #expect(throws: PiHoleWidgetService.Failure.self) { try await service.perform(.resume, serverID: server.id) }
            await gate.release()
            try await pause.value
            #expect(await client.enables == 0)
            #expect(await client.pauses == [300])
        }
    }
}

private actor WidgetMockClient: PiHoleClientProtocol {
    var pauses: [Int?] = []
    var enables = 0
    private var enabled = true
    private var shouldFail = false
    private var shouldDelay = false
    private var fetchGate: WidgetGate?
    func failRequests() { shouldFail = true }
    func delayRequests() { shouldDelay = true }
    var reads = 0
    func holdNextRequest(_ gate: WidgetGate) { fetchGate = gate }

    func blocking(_ request: BlockingRequest) async throws -> Bool {
        let value = enabled
        let gate = fetchGate
        fetchGate = nil
        if let gate { await gate.enter() }
        switch request {
        case .status: reads += 1
        case .resume: enables += 1
        case .pause(let seconds): pauses.append(seconds)
        }
        if shouldDelay { try await Task.sleep(for: .seconds(60)) }
        if shouldFail { throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "fixture-token"]) }
        if request == .status { return value }
        enabled = request == .resume
        return enabled
    }
    func fetchSummary() async throws -> PiHoleSummary { PiHoleSummary(queriesToday: 0, blockedToday: 0, blockPercentage: 0) }
}

private actor WidgetGate {
    private var entered = false
    private var waiting: CheckedContinuation<Void, Never>?
    private var observer: CheckedContinuation<Void, Never>?
    func enter() async {
        await withCheckedContinuation { continuation in
            waiting = continuation
            entered = true
            observer?.resume()
            observer = nil
        }
    }
    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { observer = $0 }
    }
    func release() { waiting?.resume(); waiting = nil }
}

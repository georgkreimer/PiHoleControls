//
//  PiHoleStoreTests.swift
//  PiHoleControlsTests
//
//  Unit tests for PiHoleStore
//

import Testing
import Foundation
@testable import PiHoleKit
@testable import PiHoleControls

private final class TestStorage {
    let suite = "PiHoleControls.Tests.\(UUID())"
    var token: String?
    var now = Date()
    var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }
}

@MainActor
@Suite("PiHoleStore Tests")
struct PiHoleStoreTests {

    // MARK: - Test Helpers

    /// Creates a store with a mock client factory and zero retry delay for fast tests
    private func makeStore(mockClient: MockPiHoleClient) -> PiHoleStore {
        let storage = TestStorage()
        let store = PiHoleStore(clientFactory: { _, _, _ in mockClient }, baseRetryDelay: 0,
            defaults: storage.defaults,
            tokenStorage: TokenStorage(load: { storage.token }, save: { storage.token = $0 }),
            monitorNetwork: false)
        store.host = "http://test.pi.hole"
        store.token = "test-token"
        return store
    }

    // MARK: - Status Fetch Tests

    @Test("Fetch status success - blocking enabled")
    func fetchStatusBlockingEnabled() async throws {
        let mock = MockPiHoleClient()
        mock.statusToReturn = true
        let store = makeStore(mockClient: mock)

        await store.refreshStatus()?.value

        #expect(store.isBlockingEnabled == true)
        #expect(store.lastError == nil)
        #expect(mock.fetchStatusCallCount >= 1)
    }

    @Test("Fetch status success - blocking disabled")
    func fetchStatusBlockingDisabled() async throws {
        let mock = MockPiHoleClient()
        mock.statusToReturn = false
        let store = makeStore(mockClient: mock)

        await store.refreshStatus()?.value

        #expect(store.isBlockingEnabled == false)
        #expect(store.lastError == nil)
    }

    @Test("Fetch status error sets lastError")
    func fetchStatusError() async throws {
        let mock = MockPiHoleClient()
        mock.errorToThrow = PiHoleClient.PiHoleError.invalidResponse(
            statusCode: 500,
            bodyPreview: nil,
            endpoint: "/api/status",
            diagnostics: nil
        )
        let store = makeStore(mockClient: mock)

        await store.refreshStatus()?.value

        #expect(store.lastError != nil)
        #expect(store.lastError?.contains("500") == true)
        // With zero retry delay and 3 attempts, all retries should complete instantly
        #expect(mock.fetchStatusCallCount == 3)
    }

    @Test("Fetch status legacy 500 surfaces once")
    func fetchStatusLegacy500NoRetry() async throws {
        let mock = MockPiHoleClient()
        mock.errorToThrow = PiHoleClient.PiHoleError.invalidResponse(
            statusCode: 500,
            bodyPreview: nil,
            endpoint: "admin/api.php",
            diagnostics: PiHoleClient.LegacyErrorDiagnostics(
                method: "GET",
                endpoint: "admin/api.php",
                statusCode: 500,
                action: "status refresh",
                authMode: "query token",
                tokenLooksLikeAppPassword: true
            )
        )
        let store = makeStore(mockClient: mock)

        await store.refreshStatus()?.value

        #expect(store.isLoading == false)
        #expect(mock.fetchStatusCallCount == 1)
        #expect(store.lastError?.contains("Next steps") == true)
    }

    // MARK: - Toggle Blocking Tests

    @Test("Toggle from enabled calls disable")
    func toggleFromEnabled() async throws {
        let mock = MockPiHoleClient()
        let store = makeStore(mockClient: mock)
        store.isBlockingEnabled = true

        await store.toggleBlocking()?.value

        #expect(mock.disableBlockingCallCount >= 1)
    }

    @Test("Toggle from disabled calls enable")
    func toggleFromDisabled() async throws {
        let mock = MockPiHoleClient()
        let store = makeStore(mockClient: mock)
        store.isBlockingEnabled = false

        await store.toggleBlocking()?.value

        #expect(mock.enableBlockingCallCount >= 1)
    }

    @Test("Toggle from unknown state refreshes status")
    func toggleFromUnknown() async throws {
        let mock = MockPiHoleClient()
        let store = makeStore(mockClient: mock)
        store.isBlockingEnabled = nil

        await store.toggleBlocking()?.value

        #expect(mock.fetchStatusCallCount >= 1)
        #expect(mock.enableBlockingCallCount == 0)
        #expect(mock.disableBlockingCallCount == 0)
    }

    // MARK: - Enable/Disable Tests

    @Test("Enable blocking updates state to true")
    func enableBlockingUpdatesState() async throws {
        let mock = MockPiHoleClient()
        let store = makeStore(mockClient: mock)
        store.isBlockingEnabled = false

        await store.perform(.resume)?.value

        #expect(store.isBlockingEnabled == true)
        #expect(mock.enableBlockingCallCount >= 1)
    }

    @Test("Disable blocking updates state to false")
    func disableBlockingUpdatesState() async throws {
        let mock = MockPiHoleClient()
        let store = makeStore(mockClient: mock)
        store.isBlockingEnabled = true

        await store.perform(.pause(seconds: 300))?.value

        #expect(store.isBlockingEnabled == false)
        #expect(mock.disableBlockingCallCount >= 1)
        #expect(mock.lastDisableDuration == 300)
    }

    @Test(arguments: [true, false])
    func ambiguousWriteIsNeverReplayed(pause: Bool) async {
        let mock = MockPiHoleClient()
        let store = makeStore(mockClient: mock)
        store.isBlockingEnabled = pause
        mock.errorToThrow = URLError(.timedOut)
        await store.toggleBlocking()?.value
        #expect(mock.disableBlockingCallCount + mock.enableBlockingCallCount == 1)
        #expect(store.isBlockingEnabled == nil)
        #expect(store.remainingDisableSeconds == nil)
        #expect(store.lastError != nil)
        mock.errorToThrow = nil
        await store.toggleBlocking()?.value
        #expect(mock.fetchStatusCallCount == 1)
        #expect(mock.disableBlockingCallCount + mock.enableBlockingCallCount == 1)
    }

    @Test func queuedPauseCannotMoveToAnotherHost() async {
        let mock = MockPiHoleClient()
        let store = makeStore(mockClient: mock)
        store.isBlockingEnabled = true
        let first = store.toggleBlocking()
        let duplicate = store.toggleBlocking()
        store.host = "https://replacement.invalid"
        await first?.value
        await duplicate?.value
        #expect(duplicate == nil)
        #expect(mock.disableBlockingCallCount == 0)
        #expect(store.isBlockingEnabled == nil)
    }

    @Test func failedReadInvalidatesEarlierStatus() async {
        let mock = MockPiHoleClient()
        let store = makeStore(mockClient: mock)
        await store.refreshStatus()?.value
        mock.errorToThrow = URLError(.timedOut)
        await store.refreshStatus()?.value
        #expect(store.isBlockingEnabled == nil)
        #expect(store.lastError != nil)
    }

    // MARK: - Configuration Tests

    @Test("isConfigured returns true when host and token set")
    func isConfiguredTrue() async throws {
        let mock = MockPiHoleClient()
        let store = makeStore(mockClient: mock)

        #expect(store.isConfigured == true)
    }

    @Test("isConfigured returns false when host empty")
    func isConfiguredFalseNoHost() async throws {
        let mock = MockPiHoleClient()
        let store = makeStore(mockClient: mock)
        store.host = ""

        #expect(store.isConfigured == false)
    }

    @Test("isConfigured returns false when token empty")
    func isConfiguredFalseNoToken() async throws {
        let mock = MockPiHoleClient()
        let store = makeStore(mockClient: mock)
        store.token = ""

        #expect(store.isConfigured == false)
    }

    // MARK: - Loading State Tests

    @Test("Toggle blocked while loading")
    func toggleBlockedWhileLoading() async throws {
        let mock = MockPiHoleClient()
        let store = makeStore(mockClient: mock)
        store.isLoading = true
        store.isBlockingEnabled = true

        store.toggleBlocking()

        // Should not have called anything because loading was true
        #expect(mock.disableBlockingCallCount == 0)
        #expect(mock.enableBlockingCallCount == 0)
    }

    @Test func connectionTestReadsStatusOnly() async {
        let mock = MockPiHoleClient()
        let store = makeStore(mockClient: mock)
        let result = await store.testConnection()
        guard case .success = result else { Issue.record("Connection failed"); return }
        #expect(mock.fetchStatusCallCount == 1)
        #expect(mock.enableBlockingCallCount + mock.disableBlockingCallCount == 0)
    }

    @Test func startupNeverWritesAnExistingCredential() {
        let storage = TestStorage()
        storage.defaults.set("old", forKey: "piholeToken")
        let store = PiHoleStore(defaults: storage.defaults, tokenStorage: TokenStorage(
            load: { "current" }, save: { _ in Issue.record("Unexpected Keychain write") }
        ), monitorNetwork: false)
        #expect(store.token == "current")
        #expect(storage.defaults.string(forKey: "piholeToken") == nil)
    }

    @Test(arguments: [false, true])
    func legacyCredentialMovesOnceAndOnlyAfterSave(fails: Bool) {
        let storage = TestStorage()
        storage.defaults.set("old", forKey: "piholeToken")
        var loads = 0
        var saves = 0
        let store = PiHoleStore(defaults: storage.defaults, tokenStorage: TokenStorage(
            load: { loads += 1; return storage.token },
            save: { value in
                saves += 1
                if fails { throw URLError(.cannotWriteToFile) }
                storage.token = value
            }
        ), monitorNetwork: false)
        #expect(loads == 1)
        #expect(saves == 1)
        #expect(storage.defaults.string(forKey: "piholeToken") == (fails ? "old" : nil))
        #expect(store.token == (fails ? "" : "old"))
    }

    @Test(arguments: [0, 5, 30, 60, -1, Int.max])
    func savedPauseDrivesOneConfirmedWrite(minutes: Int) async {
        let storage = TestStorage()
        storage.defaults.set(minutes, forKey: "defaultDisableMinutes")
        storage.defaults.set("https://fixture.invalid", forKey: "piholeHost")
        let mock = MockPiHoleClient()
        let store = PiHoleStore(clientFactory: { _, _, _ in mock }, defaults: storage.defaults,
            tokenStorage: TokenStorage(load: { "fixture" }, save: { _ in }), monitorNetwork: false)
        store.isBlockingEnabled = true
        await store.toggleBlocking()?.value
        let valid = [0, 5, 30, 60].contains(minutes) ? minutes : 5
        #expect(mock.lastDisableDuration == (valid == 0 ? nil : valid * 60))
        #expect(mock.disableBlockingCallCount == 1)
        #expect(mock.fetchStatusCallCount == 0)
        #expect(store.isBlockingEnabled == false)
        store.host = ""
    }

    @Test func storesUseIndependentPreferencesAndTokens() {
        let first = TestStorage()
        let second = TestStorage()
        let a = PiHoleStore(defaults: first.defaults,
            tokenStorage: TokenStorage(load: { first.token }, save: { first.token = $0 }), monitorNetwork: false)
        let b = PiHoleStore(defaults: second.defaults,
            tokenStorage: TokenStorage(load: { second.token }, save: { second.token = $0 }), monitorNetwork: false)
        a.host = "https://first.invalid"
        a.token = "first-token"
        b.token = "second-token"
        a.token = ""
        #expect(b.host.isEmpty)
        #expect(second.token == "second-token")
        #expect(first.defaults.string(forKey: "piholeHost") == "https://first.invalid")
    }

    @Test func testHostHasNoProductionConfiguration() {
        #expect(AppDelegate.isTesting)
        let delegate = AppDelegate()
        #expect(delegate.store.host.isEmpty)
        #expect(delegate.store.token.isEmpty)
    }

    @Test func countdownExpiryDoesNotSendEnable() async {
        let storage = TestStorage()
        let mock = MockPiHoleClient()
        mock.statusToReturn = false
        let store = PiHoleStore(clientFactory: { _, _, _ in mock }, baseRetryDelay: 0,
            defaults: storage.defaults,
            tokenStorage: TokenStorage(load: { storage.token }, save: { storage.token = $0 }),
            monitorNetwork: false, now: { storage.now })
        store.host = "https://first.invalid"
        store.token = "fixture"
        await store.perform(.pause(seconds: 300))?.value
        storage.now.addTimeInterval(301)
        store.updateDisableCountdown()
        await store.refreshStatus()?.value
        #expect(mock.enableBlockingCallCount == 0)
        #expect(store.remainingDisableSeconds == nil)
        store.host = "https://second.invalid"
        store.updateDisableCountdown()
        #expect(mock.enableBlockingCallCount == 0)
        #expect(store.isBlockingEnabled == nil)
    }

    @Test func staleRefreshCannotOverwriteNewConfiguration() async {
        let mock = MockPiHoleClient()
        let store = makeStore(mockClient: mock)
        var finish: CheckedContinuation<Bool, Never>?
        var oldRefresh: Task<Void, Never>?
        await withCheckedContinuation { started in
            mock.onFetch = {
                await withCheckedContinuation { continuation in
                    finish = continuation
                    started.resume()
                }
            }
            oldRefresh = store.refreshStatus()
        }
        store.host = "https://new.invalid"
        mock.onFetch = nil
        mock.statusToReturn = false
        await store.refreshStatus()?.value
        finish?.resume(returning: true)
        // Wait for the old task, not a wall-clock delay.
        await oldRefresh?.value
        #expect(store.isBlockingEnabled == false)
    }
}

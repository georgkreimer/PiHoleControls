import Foundation
import Testing
@testable import PiHoleKit

private final class FixtureProtocol: URLProtocol, @unchecked Sendable {
    static let lock = NSLock()
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, String))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.lock.lock()
        let handler = Self.handler
        Self.lock.unlock()
        do {
            let (status, body) = try handler!(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

@Suite(.serialized)
struct PiHoleClientRequestTests {
    private func client(_ handler: @escaping (URLRequest) throws -> (Int, String)) -> PiHoleClient {
        FixtureProtocol.lock.lock()
        FixtureProtocol.handler = handler
        FixtureProtocol.lock.unlock()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        return PiHoleClient(host: "https://fixture.invalid", token: UUID().uuidString,
                            session: URLSession(configuration: config))!
    }

    private func jsonBody(_ request: URLRequest) throws -> [String: Any] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(contentsOf: buffer.prefix(count))
            }
        }
        return try JSONSerialization.jsonObject(with: data) as! [String: Any]
    }

    @Test func sessionIsReusedAndOnlyRejectedSessionsAreRenewed() async throws {
        var log: [String] = []
        var logins = 0
        let client = client { request in
            if request.url!.path == "/api/auth" {
                logins += 1
                log.append("login")
                return (200, #"{"session":{"valid":true,"sid":"id\#(logins)","csrf":"secret"}}"#)
            }
            #expect(request.value(forHTTPHeaderField: "X-CSRF-Token") == "secret")
            #expect(request.value(forHTTPHeaderField: "Cookie")?.contains("sid=id\(logins)") == true)
            log.append(request.httpMethod!)
            return log.count == 3 ? (401, "{}") : (200, #"{"blocking":"enabled"}"#)
        }
        try await client.enableBlocking()
        #expect(try await client.fetchStatus())
        #expect(log == ["login", "POST", "GET", "login", "GET"])
    }

    @Test func unknownLegacyStatusIsNotPaused() async {
        let client = client { request in
            request.url!.path == "/admin/api.php" ? (200, #"{"status":"unknown"}"#) : (404, "{}")
        }
        await #expect(throws: PiHoleClient.PiHoleError.self) { try await client.fetchStatus() }
    }

    @Test(arguments: [0, -1])
    func invalidPauseCannotBecomeIndefinite(seconds: Int) async {
        let client = client { _ in
            Issue.record("Invalid pause reached transport")
            return (200, #"{"blocking":"disabled"}"#)
        }
        await #expect(throws: PiHoleClient.PiHoleError.self) { try await client.disableBlocking(durationSeconds: seconds) }
    }

    @Test(arguments: ["enabled", "unknown"])
    func v6PauseNeedsExplicitConfirmation(value: String) async {
        let client = client { request in
            request.url!.path == "/api/auth" ? (404, "{}") : (200, #"{"blocking":"\#(value)"}"#)
        }
        await #expect(throws: PiHoleClient.PiHoleError.self) { try await client.disableBlocking(durationSeconds: 300) }
    }

    @MainActor
    @Test func dashboardAndWidgetUseOnlyConfirmedWritesAfterLogin() async throws {
        var requests: [String] = []
        let client = client { request in
            requests.append("\(request.httpMethod!) \(request.url!.path)")
            if request.url!.path == "/api/auth" {
                return (200, #"{"session":{"valid":true,"sid":"fixture","csrf":"fixture"}}"#)
            }
            guard request.url!.path == "/api/dns/blocking", request.httpMethod == "POST" else {
                throw URLError(.badURL)
            }
            let body = try jsonBody(request)
            if body["blocking"] as? Bool == true {
                #expect(body["timer"] is NSNull)
                return (200, #"{"blocking":"enabled","timer":null}"#)
            }
            #expect(body["timer"] as? Int == 300)
            return (200, #"{"blocking":"disabled","timer":300}"#)
        }
        let suite = "PiHoleControls.Flow.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let configs = ServerConfigurationStore(suiteName: suite)
        let server = ServerConfiguration(name: "Fixture", host: "https://fixture.invalid")
        configs.add(server)
        let store = PiHoleWidgetStore(defaults: defaults, configurations: configs)
        let dashboard = PiHoleServerController(clientFactory: { _, _, _ in client })
        dashboard.configure(server: server, token: "fixture")
        await dashboard.perform(.pause(seconds: store.defaultPauseSeconds))
        #expect(dashboard.isBlockingEnabled == false)
        let widget = PiHoleWidgetService(store: store, token: { _ in "fixture" },
                                         clientFactory: { _, _ in client })
        try await widget.perform(.resume, serverID: server.id)
        #expect(store.status(for: server)?.isBlockingEnabled == true)
        #expect(requests == ["POST /api/auth", "POST /api/dns/blocking", "POST /api/dns/blocking"])
    }

    @Test func timedDisableUsesServerTimer() async throws {
        let client = client { request in
            if request.url!.path == "/api/auth" { return (404, "{}") }
            #expect(request.url!.path == "/api/dns/blocking")
            let body = try jsonBody(request)
            #expect(body["timer"] as? Int == 300)
            #expect(body["duration"] == nil)
            #expect(body["blocking"] as? Bool == false)
            return (200, #"{"blocking":"disabled","timer":300}"#)
        }
        try await client.disableBlocking(durationSeconds: 300)
    }

    @Test(arguments: [401, 403, 500, 503])
    func mutationPreservesFailure(status: Int) async {
        let client = client { request in
            if request.url!.path == "/api/auth" { return (404, "{}") }
            #expect(request.url!.path == "/api/dns/blocking")
            #expect(request.httpMethod == "POST")
            return (status, "{}")
        }
        do {
            try await client.enableBlocking()
            Issue.record("Mutation unexpectedly succeeded")
        } catch let PiHoleClient.PiHoleError.invalidResponse(code, _, endpoint, _) {
            #expect(code == status)
            #expect(endpoint == "api/dns/blocking")
        } catch { Issue.record("Unexpected error: \(error)") }
    }

    @Test func transportFailureDoesNotFallBack() async {
        let client = client { request in
            #expect(request.url!.path == "/api/auth")
            throw URLError(.timedOut)
        }
        await #expect(throws: URLError.self) { try await client.enableBlocking() }
    }

    @Test(arguments: ["[]", "{}", "Not authorized!", #"{"status":"disabled"}"#])
    func legacyEnableRequiresConfirmation(body: String) async {
        let client = client { request in
            return request.url!.path == "/admin/api.php" ? (200, body) : (404, "{}")
        }
        await #expect(throws: PiHoleClient.PiHoleError.self) { try await client.enableBlocking() }
    }

    @Test func legacyDisableKeepsDuration() async throws {
        let client = client { request in
            if request.url!.path != "/admin/api.php" { return (404, "{}") }
            let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
            #expect(items.contains(URLQueryItem(name: "disable", value: "300")))
            return (200, #"{"status":"disabled"}"#)
        }
        try await client.disableBlocking(durationSeconds: 300)
    }

    @Test(arguments: [false, true])
    func missingStatisticsFail(legacy: Bool) async {
        let client = client { request in
            if request.url!.path == "/api/auth" { return (404, "{}") }
            if legacy, request.url!.path != "/admin/api.php" { return (404, "{}") }
            return (200, legacy ? #"{"FTLnotrunning":true}"# : #"{"queries":{}}"#)
        }
        await #expect(throws: PiHoleClient.PiHoleError.self) { try await client.fetchSummary() }
    }

    @Test(arguments: [false, true])
    func validZeroStatisticsSucceed(legacy: Bool) async throws {
        let client = client { request in
            if request.url!.path == "/api/auth" { return (404, "{}") }
            if legacy, request.url!.path != "/admin/api.php" { return (404, "{}") }
            return (200, legacy
                ? #"{"dns_queries_today":0,"ads_blocked_today":0,"ads_percentage_today":0}"#
                : #"{"queries":{"total":0,"blocked":0,"percent_blocked":0}}"#)
        }
        #expect(try await client.fetchSummary().queriesToday == 0)
    }
}

import Foundation
import Testing
import PiHoleKit

@Suite("PiHoleServerController Tests")
@MainActor
struct PiHoleServerControllerTests {
    private let server = ServerConfiguration(name: "Test", host: "https://pi.hole", allowSelfSignedCert: true)
    private let summary = PiHoleSummary(queriesToday: 100, blockedToday: 25, blockPercentage: 25)

    private func controller(_ client: ControllerMockClient, now: @escaping () -> Date = Date.init) -> PiHoleServerController {
        let controller = PiHoleServerController(clientFactory: { _, _, _ in client }, now: now)
        controller.configure(server: server, token: "test-secret")
        return controller
    }

    @Test func configurationCapturesClientAndClearsState() async {
        let client = ControllerMockClient()
        var captured: (String, String, Bool)?
        let controller = PiHoleServerController(clientFactory: { host, token, allowSelfSigned in
            captured = (host, token, allowSelfSigned)
            return client
        })
        #expect(controller.isBlockingEnabled == nil)
        #expect(!controller.isBusy)
        controller.configure(server: server, token: "test-secret")
        #expect(captured?.0 == server.host)
        #expect(captured?.1 == "test-secret")
        #expect(captured?.2 == true)
        await controller.disable(seconds: 60)
        controller.configure(server: server, token: "replacement-secret")
        #expect(captured?.1 == "replacement-secret")
        #expect(controller.isBlockingEnabled == nil)
        #expect(controller.summary == nil)
        #expect(controller.errorMessage == nil)
        #expect(controller.summaryError == nil)
        #expect(controller.disableDeadline == nil)
        #expect(!controller.isBusy)
    }

    @Test func refreshLoadsStatusAndSummary() async {
        let client = ControllerMockClient()
        await client.setSummary(.success(summary))
        let controller = controller(client)
        await controller.refresh()
        #expect(controller.isBlockingEnabled == true)
        #expect(controller.summary == summary)
        #expect(controller.errorMessage == nil)
        #expect(controller.summaryError == nil)
        #expect(!controller.isBusy)
    }

    @Test func statusFailureClearsStaleStatusWithoutLosingStatistics() async {
        let client = ControllerMockClient()
        await client.setSummary(.success(summary))
        let controller = controller(client)
        await controller.refresh()
        await client.setStatus(.failure(URLError(.notConnectedToInternet)))
        await controller.refresh()
        #expect(controller.isBlockingEnabled == nil)
        #expect(controller.errorMessage != nil)
        #expect(controller.summary == summary)
        #expect(controller.summaryError == nil)
        await client.setStatus(.success(false))
        await controller.refresh()
        #expect(controller.isBlockingEnabled == false)
        #expect(controller.errorMessage == nil)
    }

    @Test func slowStatisticsDoNotBlockControls() async {
        let client = ControllerMockClient()
        let gate = ControllerGate()
        await client.holdSummary(gate)
        let controller = controller(client)
        let poll = Task { await controller.refresh() }
        await gate.waitUntilEntered()
        #expect(!controller.isBusy)
        await controller.perform(.pause(seconds: 300))
        #expect(await client.disableCalls == [300])
        await gate.release()
        await poll.value
        #expect(controller.isBlockingEnabled == false)
        #expect(controller.summaryUpdatedAt != nil)
    }

    @Test func statisticsFailureDoesNotEraseBlockingStatus() async {
        let client = ControllerMockClient()
        await client.setSummary(.success(summary))
        let controller = controller(client)
        await controller.refresh()
        await client.setSummary(.failure(URLError(.timedOut)))
        await controller.refresh()
        #expect(controller.isBlockingEnabled == true)
        #expect(controller.errorMessage == nil)
        #expect(controller.summary == nil)
        #expect(controller.summaryError != nil)
        await client.setSummary(.success(summary))
        await controller.refresh()
        #expect(controller.summaryError == nil)
    }

    @Test(arguments: [nil, 60] as [Int?])
    func pauseAndResumeUseOnlyTheConfirmedWrite(seconds: Int?) async {
        let client = ControllerMockClient()
        let date = Date(timeIntervalSince1970: 1_000)
        let controller = controller(client, now: { date })
        await controller.disable(seconds: seconds)
        #expect(controller.isBlockingEnabled == false)
        #expect(controller.disableDeadline == seconds.map { date.addingTimeInterval(Double($0)) })
        #expect(await client.disableCalls == [seconds])
        #expect(!controller.isBusy)
        await controller.enable()
        #expect(controller.isBlockingEnabled == true)
        #expect(controller.disableDeadline == nil)
        #expect(await client.enableCalls == 1)
        #expect(await client.statusCalls == 0)
        #expect(await client.summaryCalls == 0)
        #expect(!controller.isBusy)
    }

    @Test(arguments: [0, -1, Int.min])
    func invalidDurationsNeverMutate(seconds: Int) async {
        let client = ControllerMockClient()
        let controller = controller(client)
        await controller.disable(seconds: seconds)
        #expect(await client.disableCalls.isEmpty)
        #expect(await client.statusCalls == 0)
        #expect(controller.errorMessage != nil)
        #expect(controller.disableDeadline == nil)
        #expect(!controller.isBusy)
    }

    @Test func serverAloneOwnsExpiry() async {
        let client = ControllerMockClient()
        var date = Date(timeIntervalSince1970: 1_000)
        let controller = controller(client, now: { date })
        await controller.disable(seconds: 60)
        date = date.addingTimeInterval(120)
        await controller.refresh()
        #expect(controller.isBlockingEnabled == false)
        #expect(await client.enableCalls == 0)
        #expect(controller.disableDeadline == nil)
        await client.setStatus(.success(true))
        await controller.refresh()
        #expect(controller.isBlockingEnabled == true)
        #expect(controller.disableDeadline == nil)
        #expect(await client.enableCalls == 0)
    }

    @Test(arguments: [false, true])
    func concurrentOperationsAreIgnored(mutation: Bool) async {
        let client = ControllerMockClient()
        let gate = ControllerGate()
        if mutation {
            await client.holdMutation(gate)
        } else {
            await client.holdStatus(gate)
        }
        let controller = controller(client)
        let operation = Task {
            if mutation { await controller.enable() } else { await controller.refresh() }
        }
        await gate.waitUntilEntered()
        await controller.refresh()
        await controller.enable()
        await controller.disable(seconds: 60)
        #expect(await client.statusCalls == (mutation ? 0 : 1))
        #expect(await client.enableCalls == (mutation ? 1 : 0))
        #expect(await client.disableCalls.isEmpty)
        #expect(controller.isBusy)
        await gate.release()
        await operation.value
        #expect(!controller.isBusy)
    }

    @Test(arguments: [false, true])
    func oldStatusCannotOverwriteReconfiguredState(fails: Bool) async {
        let oldClient = ControllerMockClient()
        if fails { await oldClient.setStatus(.failure(URLError(.timedOut))) }
        let oldGate = ControllerGate()
        await oldClient.holdStatus(oldGate)
        let newClient = ControllerMockClient()
        await newClient.setStatus(.success(false))
        let newGate = ControllerGate()
        await newClient.holdStatus(newGate)
        let controller = PiHoleServerController(clientFactory: { _, token, _ in
            token == "old" ? oldClient : newClient
        })
        controller.configure(server: server, token: "old")
        let oldOperation = Task { await controller.refresh() }
        await oldGate.waitUntilEntered()
        controller.configure(server: server, token: "new")
        let newOperation = Task { await controller.refresh() }
        await newGate.waitUntilEntered()
        await oldGate.release()
        await oldOperation.value
        #expect(controller.isBusy)
        #expect(controller.isBlockingEnabled == nil)
        #expect(controller.errorMessage == nil)
        #expect(await oldClient.summaryCalls == 0)
        await newGate.release()
        await newOperation.value
        #expect(controller.isBlockingEnabled == false)
        #expect(!controller.isBusy)
    }

    @Test(arguments: [false, true])
    func oldStatisticsAreDiscarded(fails: Bool) async {
        let client = ControllerMockClient()
        await client.setSummary(fails ? .failure(URLError(.timedOut)) : .success(summary))
        let gate = ControllerGate()
        await client.holdSummary(gate)
        let controller = controller(client)
        let operation = Task { await controller.refresh() }
        await gate.waitUntilEntered()
        controller.configure(server: server, token: "new")
        await gate.release()
        await operation.value
        #expect(controller.isBlockingEnabled == nil)
        #expect(controller.summary == nil)
        #expect(controller.summaryError == nil)
        #expect(!controller.isBusy)
    }

    @Test(arguments: [false, true])
    func oldMutationCannotPublishOrRefresh(fails: Bool) async {
        let client = ControllerMockClient()
        if fails { await client.setMutationError(URLError(.timedOut)) }
        let gate = ControllerGate()
        await client.holdMutation(gate)
        let controller = controller(client)
        let operation = Task { await controller.disable(seconds: 60) }
        await gate.waitUntilEntered()
        controller.configure(server: server, token: "new")
        await gate.release()
        await operation.value
        #expect(controller.isBlockingEnabled == nil)
        #expect(controller.disableDeadline == nil)
        #expect(controller.errorMessage == nil)
        #expect(await client.statusCalls == 0)
    }

    @Test func mutationFailureDoesNotPublishSuccess() async {
        let client = ControllerMockClient()
        await client.setMutationError(URLError(.cannotConnectToHost))
        let controller = controller(client)
        await controller.disable(seconds: 60)
        #expect(controller.isBlockingEnabled == nil)
        #expect(controller.disableDeadline == nil)
        #expect(controller.errorMessage != nil)
        #expect(await client.statusCalls == 0)
        #expect(!controller.isBusy)
    }

    @Test func nextPollAfterConfirmedWriteCanInvalidateStatus() async {
        let client = ControllerMockClient()
        let controller = controller(client)
        await controller.enable()
        #expect(controller.isBlockingEnabled == true)
        await client.setStatus(.failure(URLError(.timedOut)))
        await controller.refresh()
        #expect(controller.isBlockingEnabled == nil)
        #expect(controller.errorMessage != nil)
        #expect(!controller.isBusy)
    }

    @Test func missingClientIsActionableWithoutNetworkAccess() async {
        let controller = PiHoleServerController(clientFactory: { _, _, _ in nil })
        await controller.refresh()
        #expect(controller.errorMessage != nil)
        controller.configure(server: server, token: "")
        await controller.enable()
        #expect(controller.errorMessage != nil)
        await controller.disable(seconds: nil)
        #expect(controller.errorMessage != nil)
        #expect(!controller.isBusy)
    }

    @Test func errorsNeverExposeBodiesCredentialsOrArbitraryDescriptions() async {
        let errors: [any Error] = [
            URLError(.timedOut, userInfo: [NSLocalizedDescriptionKey: "test-secret"]),
            URLError(.notConnectedToInternet),
            URLError(.serverCertificateUntrusted),
            PiHoleClient.PiHoleError.invalidResponse(statusCode: 401, bodyPreview: "test-secret", endpoint: "https://test-secret", diagnostics: nil),
            NSError(domain: "test-secret", code: 7, userInfo: [NSLocalizedDescriptionKey: "test-secret"])
        ]
        for error in errors {
            let client = ControllerMockClient()
            await client.setStatus(.failure(error))
            await client.setSummary(.failure(error))
            let controller = controller(client)
            await controller.refresh()
            let message = controller.errorMessage
            #expect(message?.isEmpty == false)
            #expect(message?.contains("test-secret") == false)
            #expect(controller.summaryError?.contains("test-secret") == false)
        }
    }
}

private actor ControllerGate {
    private var entered = false
    private var entryWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func pause() async {
        entered = true
        entryWaiter?.resume()
        entryWaiter = nil
        await withCheckedContinuation { releaseWaiter = $0 }
    }

    func waitUntilEntered() async {
        if !entered { await withCheckedContinuation { entryWaiter = $0 } }
    }

    func release() {
        releaseWaiter?.resume()
        releaseWaiter = nil
    }
}

private actor ControllerMockClient: PiHoleClientProtocol {
    private var status: Result<Bool, any Error> = .success(true)
    private var statistics: Result<PiHoleSummary, any Error> = .success(
        PiHoleSummary(queriesToday: 0, blockedToday: 0, blockPercentage: 0)
    )
    private var mutationError: (any Error)?
    private var statusGate: ControllerGate?
    private var summaryGate: ControllerGate?
    private var mutationGate: ControllerGate?
    private(set) var statusCalls = 0
    private(set) var summaryCalls = 0
    private(set) var enableCalls = 0
    private(set) var disableCalls: [Int?] = []

    func setStatus(_ result: Result<Bool, any Error>) { status = result }
    func setSummary(_ result: Result<PiHoleSummary, any Error>) { statistics = result }
    func setMutationError(_ error: any Error) { mutationError = error }
    func holdStatus(_ gate: ControllerGate) { statusGate = gate }
    func holdSummary(_ gate: ControllerGate) { summaryGate = gate }
    func holdMutation(_ gate: ControllerGate) { mutationGate = gate }

    func blocking(_ request: BlockingRequest) async throws -> Bool {
        switch request {
        case .status:
            statusCalls += 1
            await statusGate?.pause()
            return try status.get()
        case .pause(let seconds):
            disableCalls.append(seconds)
        case .resume:
            enableCalls += 1
        }
        await mutationGate?.pause()
        if let mutationError { throw mutationError }
        let enabled = request == .resume
        status = .success(enabled)
        return enabled
    }

    func fetchSummary() async throws -> PiHoleSummary {
        summaryCalls += 1
        await summaryGate?.pause()
        return try statistics.get()
    }

}

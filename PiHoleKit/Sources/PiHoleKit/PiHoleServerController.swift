import Foundation
import Observation

/// UI state for one configured server. The caller owns refresh scheduling.
@MainActor
@Observable
public final class PiHoleServerController {
    public private(set) var isBlockingEnabled: Bool?
    public private(set) var summary: PiHoleSummary?
    public private(set) var errorMessage: String?
    public private(set) var summaryError: String?
    public private(set) var isBusy = false
    /// A display estimate only. Pi-hole, not the UI, owns timed-disable expiry.
    public private(set) var disableDeadline: Date?

    @ObservationIgnored private let clientFactory: (String, String, Bool) -> (any PiHoleClientProtocol)?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var client: (any PiHoleClientProtocol)?
    @ObservationIgnored private var generation = UUID()

    public init(
        clientFactory: @escaping (String, String, Bool) -> (any PiHoleClientProtocol)? = {
            PiHoleClient(host: $0, token: $1, allowSelfSignedCert: $2)
        },
        now: @escaping () -> Date = Date.init
    ) {
        self.clientFactory = clientFactory
        self.now = now
    }

    /// Captures a private client with these credentials and invalidates in-flight results.
    public func configure(server: ServerConfiguration, token: String) {
        generation = UUID()
        client = clientFactory(server.host, token, server.allowSelfSignedCert)
        isBlockingEnabled = nil
        summary = nil
        errorMessage = nil
        summaryError = nil
        isBusy = false
        disableDeadline = nil
    }

    public func refresh() async {
        await perform(.refresh)
    }

    public func enable() async {
        await perform(.enable)
    }

    public func disable(seconds: Int?) async {
        await perform(.disable(seconds))
    }

    private enum Operation {
        case refresh
        case enable
        case disable(Int?)
    }

    private func perform(_ operation: Operation) async {
        guard !isBusy else { return }
        if case .disable(let seconds) = operation, let seconds, seconds <= 0 {
            errorMessage = Self.localized("Choose a disable duration greater than zero, or disable indefinitely.")
            return
        }
        guard let client else {
            errorMessage = Self.localized("Configure a Pi-hole server with an http:// or https:// address and an API token, then try again.")
            isBlockingEnabled = nil
            disableDeadline = nil
            return
        }

        let context = generation
        isBusy = true
        errorMessage = nil
        // An old operation must not unlock a request started for a new configuration.
        defer {
            if context == generation { isBusy = false }
        }

        do {
            try Task.checkCancellation()
            switch operation {
            case .refresh:
                break
            case .enable:
                try await client.enableBlocking()
                guard context == generation else { return }
                isBlockingEnabled = true
                disableDeadline = nil
            case .disable(let seconds):
                try await client.disableBlocking(durationSeconds: seconds)
                guard context == generation else { return }
                isBlockingEnabled = false
                disableDeadline = seconds.map { now().addingTimeInterval(Double($0)) }
            }
        } catch {
            guard context == generation else { return }
            isBlockingEnabled = nil
            disableDeadline = nil
            errorMessage = Self.message(for: error)
            return
        }

        await refresh(client: client, context: context)
    }

    private func refresh(client: any PiHoleClientProtocol, context: UUID) async {
        do {
            let enabled = try await client.fetchStatus(allowLegacyFallback: true)
            guard context == generation else { return }
            isBlockingEnabled = enabled
            errorMessage = nil
            if enabled { disableDeadline = nil }
        } catch {
            guard context == generation else { return }
            isBlockingEnabled = nil
            disableDeadline = nil
            errorMessage = Self.message(for: error)
        }

        do {
            let statistics = try await client.fetchSummary()
            guard context == generation else { return }
            summary = statistics
            summaryError = nil
        } catch {
            guard context == generation else { return }
            summary = nil
            summaryError = Self.message(for: error)
        }
    }

    private static func localized(_ message: String) -> String {
        NSLocalizedString(message, bundle: .main, comment: "Pi-hole server controller message")
    }

    private static func message(for error: any Error) -> String {
        // Never forward descriptions or userInfo: they can contain tokens or response bodies.
        if error is CancellationError {
            return localized("The request was cancelled. Refresh to check Pi-hole's current status.")
        }
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost:
                return localized("The network connection is unavailable. Check your Wi-Fi or VPN connection and try again.")
            case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost:
                return localized("Cannot reach Pi-hole. Check the server address and your Wi-Fi or VPN connection, then try again.")
            case .timedOut:
                return localized("Pi-hole did not respond in time. Check the server and your connection, then try again.")
            case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
                 .clientCertificateRejected, .clientCertificateRequired:
                return localized("The secure connection failed. Check the server certificate and HTTPS settings, then try again.")
            case .appTransportSecurityRequiresSecureConnection:
                return localized("The connection requires HTTPS. Check the server address and connection settings.")
            case .badURL, .unsupportedURL:
                return localized("Check the Pi-hole server address. Include http:// or https://, then try again.")
            case .cancelled:
                return localized("The request was cancelled. Refresh to check Pi-hole's current status.")
            default:
                return localized("Could not connect to Pi-hole. Check the server address and network connection, then try again.")
            }
        }
        if let error = error as? PiHoleClient.PiHoleError {
            switch error {
            case .invalidURL:
                return localized("Check the Pi-hole server address. Include http:// or https://, then try again.")
            case .notConfigured:
                return localized("Configure a Pi-hole server and API token, then try again.")
            case .invalidResponse(let code, _, _, _):
                if code == 401 || code == 403 {
                    return localized("Pi-hole rejected authentication. Check the API token or app password, then try again.")
                }
                return localized("Pi-hole returned an unexpected response. Check the server's API availability and try again.")
            }
        }
        return localized("The Pi-hole request failed. Check the server settings and connection, then try again.")
    }
}

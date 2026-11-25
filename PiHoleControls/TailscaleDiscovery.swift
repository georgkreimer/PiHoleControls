#if os(macOS)
import Darwin
import Foundation

nonisolated struct TailscalePeer: Decodable, Identifiable, Equatable, Sendable {
    let nodeID: String?
    let hostName: String?
    let dnsName: String?
    let tailscaleIPs: [String]?
    let online: Bool?
    let os: String?

    enum CodingKeys: String, CodingKey {
        case nodeID = "ID", hostName = "HostName", dnsName = "DNSName"
        case tailscaleIPs = "TailscaleIPs", online = "Online", os = "OS"
    }

    // The enclosing status supplies a unique key even for older clients without ID.
    var id: String { nodeID ?? dnsName ?? hostName ?? "unknown" }
    var displayName: String { hostName.flatMap { $0.isEmpty ? nil : $0 } ?? dnsName ?? "Unnamed device" }
}

nonisolated struct TailscaleDiscovery: Sendable {
    nonisolated struct Device: Identifiable, Equatable, Sendable {
        let id: String
        let peer: TailscalePeer
        let isSelf: Bool
    }

    nonisolated struct Status: Decodable, Sendable {
        nonisolated struct Tailnet: Decodable, Sendable {
            let magicDNSSuffix: String?
            let magicDNSEnabled: Bool?

            enum CodingKeys: String, CodingKey {
                case magicDNSSuffix = "MagicDNSSuffix", magicDNSEnabled = "MagicDNSEnabled"
            }
        }

        let backendState: String?
        let selfPeer: TailscalePeer?
        let peers: [String: TailscalePeer]?
        let currentTailnet: Tailnet?
        let legacyMagicDNSSuffix: String?

        enum CodingKeys: String, CodingKey {
            case backendState = "BackendState", selfPeer = "Self", peers = "Peer"
            case currentTailnet = "CurrentTailnet", legacyMagicDNSSuffix = "MagicDNSSuffix"
        }

        var tailnetSuffix: String? {
            let selfSuffix = selfPeer?.dnsName.map { $0.split(separator: ".").dropFirst().joined(separator: ".") }
            for candidate in [currentTailnet?.magicDNSSuffix, legacyMagicDNSSuffix, selfSuffix] {
                if let candidate {
                    let suffix = TailscaleDiscovery.normalized(candidate)
                    if suffix.contains("."), TailscaleDiscovery.validDNS(suffix) { return suffix }
                }
            }
            return nil
        }

        var devices: [Device] {
            guard let suffix = tailnetSuffix else { return [] }
            var result = peers?.map { Device(id: "peer:\($0.key)", peer: $0.value, isSelf: false) } ?? []
            if let selfPeer { result.append(Device(id: "self", peer: selfPeer, isSelf: true)) }
            // VPN providers and shared foreign-tailnet nodes are also peers. Only
            // host.<our suffix> is a device in the current tailnet, not every peer.
            result = result.filter {
                let dns = TailscaleDiscovery.normalized($0.peer.dnsName ?? "")
                guard TailscaleDiscovery.validDNS(dns), dns.hasSuffix("." + suffix) else { return false }
                let label = dns.dropLast(suffix.count + 1)
                return !label.isEmpty && !label.contains(".")
            }
            return result.sorted {
                let comparison = $0.peer.displayName.localizedStandardCompare($1.peer.displayName)
                return comparison == .orderedSame ? $0.id < $1.id : comparison == .orderedAscending
            }
        }

        func devices(matching host: String) -> [Device] {
            func rank(_ device: Device) -> Int {
                switch TailscaleDiscovery.match(host: host, peer: device.peer) {
                case .exact: return 0
                case .nameCandidate: return 1
                case .none: return 2
                }
            }
            // Preserve the alphabetical order for equally plausible candidates.
            return devices.enumerated().sorted {
                let left = rank($0.element), right = rank($1.element)
                return left == right ? $0.offset < $1.offset : left < right
            }.map(\.element)
        }
    }

    enum Match: String, Sendable { case exact, nameCandidate, none }

    enum Failure: Error, LocalizedError, Equatable {
        case notInstalled, unavailable, timedOut, outputTooLarge, invalidStatus, invalidHost, invalidAddress
        case exited(Int32)

        var errorDescription: String? {
            switch self {
            case .notInstalled:
                return "Tailscale CLI was not found in Applications or the supported Homebrew/CLI locations."
            case .unavailable:
                return "Cannot launch or read local Tailscale status. macOS sandbox permissions may block the CLI, local socket, or VPN XPC service."
            case .timedOut:
                return "Reading Tailscale status timed out. The local service may be unavailable or blocked by the app sandbox."
            case .exited(let code):
                return "Tailscale status exited with code \(code). The service may be stopped, signed out, or inaccessible to this sandboxed app."
            case .outputTooLarge: return "Tailscale status exceeded the safe output limit."
            case .invalidStatus: return "Tailscale returned an unsupported or incomplete status response."
            case .invalidHost: return "The configured address must be an HTTP or HTTPS server URL without embedded credentials."
            case .invalidAddress: return "This device has no usable Tailscale address."
            }
        }
    }

    private let readStatus: @Sendable () async throws -> Data

    init(readStatus: @escaping @Sendable () async throws -> Data = { try await TailscaleStatusProcess.read() }) {
        self.readStatus = readStatus
    }

    func discover() async throws -> Status {
        try Task.checkCancellation()
        let data = try await readStatus()
        try Task.checkCancellation()
        return try Self.decode(data)
    }

    static func decode(_ data: Data) throws -> Status {
        guard let status = try? JSONDecoder().decode(Status.self, from: data),
              let state = status.backendState, !state.isEmpty else { throw Failure.invalidStatus }
        return status
    }

    static func match(host: String, peer: TailscalePeer) -> Match {
        guard let configured = try? configuredURL(host), let hostname = configured.host else { return .none }
        let name = normalized(hostname)
        if let address = canonicalIP(name) {
            return (peer.tailscaleIPs ?? []).contains {
                isTailnetIP($0) && canonicalIP($0) == address
            } ? .exact : .none
        }
        let dns = normalized(peer.dnsName ?? "")
        if !dns.isEmpty, dns.contains("."), name == dns { return .exact }
        let shortName = dns.split(separator: ".").first.map(String.init)
        if name == normalized(peer.hostName ?? "") || name == shortName { return .nameCandidate }
        return .none
    }

    static func addresses(for peer: TailscalePeer) -> [String] {
        var result: [String] = []
        let dns = normalized(peer.dnsName ?? "")
        if validDNS(dns) { result.append(dns) }
        for address in peer.tailscaleIPs ?? [] where isTailnetIP(address) {
            if !result.contains(address) { result.append(address) }
        }
        return result
    }

    static func suggestedURL(host: String, peer: TailscalePeer, address: String) throws -> String {
        guard addresses(for: peer).contains(address) else { throw Failure.invalidAddress }
        let configured = try configuredURL(host)
        var result = URLComponents()
        result.scheme = configured.scheme?.lowercased()
        result.host = address.contains(":") ? "[\(address)]" : address
        result.port = configured.port
        // Only the origin is carried to pairing, never query tokens, fragments, or credentials.
        guard let url = result.url, let scheme = url.scheme, ["http", "https"].contains(scheme) else {
            throw Failure.invalidAddress
        }
        return url.absoluteString
    }

    private static func configuredURL(_ host: String) throws -> URLComponents {
        let value = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let input = value.contains("://") ? value : "http://\(value)"
        guard !value.isEmpty, let components = URLComponents(string: input),
              ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
              let name = components.host, !name.isEmpty,
              components.user == nil, components.password == nil,
              components.port.map({ (1...65535).contains($0) }) ?? true,
              canonicalIP(normalized(name)) != nil || validDNS(normalized(name)) else { throw Failure.invalidHost }
        return components
    }

    private static func normalized(_ value: String) -> String {
        let unbracketed = value.hasPrefix("[") && value.hasSuffix("]") ? String(value.dropFirst().dropLast()) : value
        return unbracketed.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    private static func validDNS(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 253 else { return false }
        return value.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-" &&
            label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }
    }

    private static func canonicalIP(_ value: String) -> Data? {
        var v4 = in_addr()
        if inet_pton(AF_INET, value, &v4) == 1 { return withUnsafeBytes(of: v4) { Data($0) } }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, value, &v6) == 1 { return withUnsafeBytes(of: v6) { Data($0) } }
        return nil
    }

    private static func isTailnetIP(_ value: String) -> Bool {
        guard let bytes = canonicalIP(value) else { return false }
        if bytes.count == 4 { return bytes[0] == 100 && (64...127).contains(bytes[1]) }
        return Array(bytes.prefix(6)) == [0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0]
    }
}

// No shell or arbitrary PATH search. Only standard, installed CLI entry points are used.
nonisolated enum TailscaleStatusProcess {
    static let executablePaths = [
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
        "/opt/homebrew/bin/tailscale", "/usr/local/bin/tailscale", "/usr/bin/tailscale"
    ]

    static func read() async throws -> Data {
        guard let path = executablePaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw TailscaleDiscovery.Failure.notInstalled
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["status", "--json"]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        // Do not pass inherited socket overrides, auth variables, or dynamic-loader settings.
        process.environment = ["TAILSCALE_BE_CLI": "1", "PATH": "/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin"]
        return try await capture(process, timeout: 8)
    }

    private final class Cancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        func cancel() { lock.lock(); cancelled = true; lock.unlock() }
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    }

    static func capture(_ process: Process, timeout: TimeInterval) async throws -> Data {
        let cancellation = Cancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try captureBlocking(process, timeout: timeout, cancellation: cancellation) })
                }
            }
        } onCancel: { cancellation.cancel() }
    }

    private static func captureBlocking(_ process: Process, timeout: TimeInterval, cancellation: Cancellation) throws -> Data {
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        let handles = [output.fileHandleForReading, errors.fileHandleForReading]
        defer {
            handles.forEach { try? $0.close() }
            try? output.fileHandleForWriting.close()
            try? errors.fileHandleForWriting.close()
            // SIGKILL bounds cleanup even when a child ignores SIGTERM. Never wait on the main actor.
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        for handle in handles {
            let flags = fcntl(handle.fileDescriptor, F_GETFL)
            guard flags >= 0, fcntl(handle.fileDescriptor, F_SETFL, flags | O_NONBLOCK) >= 0 else {
                throw TailscaleDiscovery.Failure.unavailable
            }
        }
        if cancellation.isCancelled { throw CancellationError() }
        do { try process.run() } catch { throw TailscaleDiscovery.Failure.unavailable }
        try? output.fileHandleForWriting.close()
        try? errors.fileHandleForWriting.close()
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var data = Data(), errorData = Data()
        while true {
            if cancellation.isCancelled { throw CancellationError() }
            if ProcessInfo.processInfo.systemUptime >= deadline { throw TailscaleDiscovery.Failure.timedOut }
            try drain(handles[0], into: &data)
            try drain(handles[1], into: &errorData)
            if !process.isRunning {
                try drain(handles[0], into: &data)
                try drain(handles[1], into: &errorData)
                guard process.terminationReason == .exit, process.terminationStatus == 0 else {
                    throw TailscaleDiscovery.Failure.exited(process.terminationStatus)
                }
                return data
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
    }

    private static func drain(_ handle: FileHandle, into data: inout Data) throws {
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = Darwin.read(handle.fileDescriptor, &buffer, buffer.count)
            if count == 0 { return }
            if count < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK { return }
                if errno == EINTR { continue }
                throw TailscaleDiscovery.Failure.unavailable
            }
            guard data.count + count <= 4 * 1_024 * 1_024 else { throw TailscaleDiscovery.Failure.outputTooLarge }
            data.append(contentsOf: buffer.prefix(count))
        }
    }
}
#endif

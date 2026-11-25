import Foundation
import Darwin

/// A credential-bearing, five-minute import link. Expiry does not revoke the credential.
public struct PairingConfiguration: Equatable, Sendable {
    public let name: String
    public let host: String
    public let token: String
    public let allowSelfSignedCert: Bool
    public let createdAt: Date
    public let expiresAt: Date

    public enum PairingError: LocalizedError {
        case malformed, unsupportedVersion, invalidName, invalidHost, invalidToken, tooLarge, expired, future

        public var errorDescription: String? {
            switch self {
            case .malformed: return "This pairing code is malformed. Generate a new code on your Mac."
            case .unsupportedVersion: return "This pairing code requires a different app version."
            case .invalidName: return "Use a server name between 1 and 128 UTF-8 bytes."
            case .invalidHost: return "Use an http:// or https:// server address with no credentials, path, query, or fragment."
            case .invalidToken: return "Use an API token between 1 and 512 UTF-8 bytes, without whitespace or control characters."
            case .tooLarge: return "This configuration is too large for a pairing QR code."
            case .expired: return "This pairing code has expired. Generate a new code on your Mac."
            case .future: return "This pairing code is dated in the future. Check both devices' clocks."
            }
        }
    }

    private static let prefix = "piholecontrols://pair?data="
    private static let maximumURLBytes = 2048
    private static let lifetime: TimeInterval = 300

    // Unix seconds, not Foundation's reference-date epoch; shared by all consumers.
    private struct Payload: Codable {
        let version: Int
        let name: String
        let host: String
        let token: String
        let allowSelfSignedCert: Bool
        let createdAt: Date
        let expiresAt: Date
    }

    public init(name: String, host: String, token: String, allowSelfSignedCert: Bool, now: Date = Date()) throws {
        guard now.timeIntervalSince1970.isFinite else { throw PairingError.malformed }
        self.name = name
        self.host = host
        self.token = token
        self.allowSelfSignedCert = allowSelfSignedCert
        self.createdAt = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970))
        self.expiresAt = createdAt.addingTimeInterval(Self.lifetime)
        try validateFields()
        _ = try encodedString()
    }

    private init(_ payload: Payload) {
        name = payload.name
        host = payload.host
        token = payload.token
        allowSelfSignedCert = payload.allowSelfSignedCert
        createdAt = payload.createdAt
        expiresAt = payload.expiresAt
    }

    /// Preserves the original timestamps; an expired link may be encoded but cannot be imported.
    public func encodedString() throws -> String {
        try validateFields()
        let payload = Payload(version: 1, name: name, host: host, token: token,
                              allowSelfSignedCert: allowSelfSignedCert, createdAt: createdAt, expiresAt: expiresAt)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let encoded = try encoder.encode(payload).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let value = Self.prefix + encoded
        guard value.utf8.count <= Self.maximumURLBytes else { throw PairingError.tooLarge }
        return value
    }

    public static func decode(_ value: String, now: Date = Date()) throws -> Self {
        guard value.utf8.count <= maximumURLBytes else { throw PairingError.tooLarge }
        guard value.hasPrefix(prefix) else { throw PairingError.malformed }
        let encoded = String(value.dropFirst(prefix.count))
        guard !encoded.isEmpty,
              encoded.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }),
              encoded.count % 4 != 1 else { throw PairingError.malformed }
        let base64 = encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            + String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let data = Data(base64Encoded: base64),
              data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") == encoded,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(json.keys) == Set(["version", "name", "host", "token", "allowSelfSignedCert", "createdAt", "expiresAt"])
        else { throw PairingError.malformed }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let payload = try? decoder.decode(Payload.self, from: data) else { throw PairingError.malformed }
        guard payload.version == 1 else { throw PairingError.unsupportedVersion }
        let result = Self(payload)
        try result.validateFields()
        guard now.timeIntervalSince1970.isFinite,
              result.createdAt.timeIntervalSince1970.isFinite,
              result.expiresAt.timeIntervalSince1970.isFinite,
              result.expiresAt.timeIntervalSince(result.createdAt) == lifetime
        else { throw PairingError.malformed }
        guard result.createdAt <= now else { throw PairingError.future }
        guard now < result.expiresAt else { throw PairingError.expired }
        return result
    }

    private func validateFields() throws {
        guard (1...128).contains(name.utf8.count), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { throw PairingError.invalidName }
        guard (1...512).contains(token.utf8.count),
              !token.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains($0) })
        else { throw PairingError.invalidToken }
        guard (1...512).contains(host.utf8.count), host.utf8.allSatisfy({ $0 > 32 && $0 < 127 }),
              !host.contains("%"), !host.contains("\\"), !host.hasSuffix(":"),
              let components = URLComponents(string: host),
              components.scheme == "http" || components.scheme == "https",
              components.user == nil, components.password == nil,
              components.path.isEmpty, components.query == nil, components.fragment == nil,
              components.url != nil, let hostname = components.host, !hostname.isEmpty,
              components.port.map({ (1...65535).contains($0) }) ?? true
        else { throw PairingError.invalidHost }
        if hostname.hasPrefix("[") && hostname.hasSuffix("]") {
            var address = in6_addr()
            guard String(hostname.dropFirst().dropLast()).withCString({ inet_pton(AF_INET6, $0, &address) }) == 1
            else { throw PairingError.invalidHost }
        } else {
            let labels = hostname.split(separator: ".", omittingEmptySubsequences: false)
            guard hostname.utf8.count <= 253, labels.allSatisfy({ label in
                (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                    && label.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 })
            }) else { throw PairingError.invalidHost }
        }
    }
}

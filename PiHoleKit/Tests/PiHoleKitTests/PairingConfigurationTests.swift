import Foundation
import Testing
@testable import PiHoleKit

@Suite("Pairing configuration")
struct PairingConfigurationTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func configuration(host: String = "https://pi.hole:8443", token: String = "secret-token") throws -> PairingConfiguration {
        try PairingConfiguration(name: "Home Pi", host: host, token: token, allowSelfSignedCert: false, now: now)
    }

    private func payload(_ changes: [String: Any] = [:]) throws -> String {
        var json: [String: Any] = [
            "version": 1, "name": "Home Pi", "host": "https://pi.hole", "token": "secret-token",
            "allowSelfSignedCert": false, "createdAt": now.timeIntervalSince1970,
            "expiresAt": now.addingTimeInterval(300).timeIntervalSince1970
        ]
        json.merge(changes) { _, replacement in replacement }
        return "piholecontrols://pair?data=" + base64URL(try JSONSerialization.data(withJSONObject: json))
    }

    private func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    @Test func roundTripUnicode() throws {
        let original = try PairingConfiguration(name: "Zuhause \u{1F3E0} / \u{6771}\u{4EAC}", host: "https://pi.hole", token: "secret-token", allowSelfSignedCert: true, now: now)
        let encoded = try original.encodedString()
        #expect(encoded.hasPrefix("piholecontrols://pair?data="))
        #expect(!encoded.dropFirst("piholecontrols://pair?data=".count).contains("="))
        #expect(try PairingConfiguration.decode(encoded, now: now) == original)
        #expect(original.expiresAt.timeIntervalSince(original.createdAt) == 300)
    }

    @Test func expirationBoundary() throws {
        let encoded = try configuration().encodedString()
        #expect(throws: Never.self) { try PairingConfiguration.decode(encoded, now: now.addingTimeInterval(299.999)) }
        #expect(throws: (any Error).self) { try PairingConfiguration.decode(encoded, now: now.addingTimeInterval(300)) }
        #expect(throws: (any Error).self) { try PairingConfiguration.decode(encoded, now: now.addingTimeInterval(301)) }
        #expect(throws: (any Error).self) { try PairingConfiguration.decode(encoded, now: now.addingTimeInterval(-0.001)) }
    }

    @Test func reencodingPreservesOriginalExpiry() throws {
        let original = try configuration()
        let imported = try PairingConfiguration.decode(original.encodedString(), now: now.addingTimeInterval(299))
        #expect(imported.createdAt == original.createdAt)
        #expect(imported.expiresAt == original.expiresAt)
        #expect(try imported.encodedString() == original.encodedString())
        #expect(throws: (any Error).self) {
            try PairingConfiguration.decode(imported.encodedString(), now: now.addingTimeInterval(300))
        }
        let historical = try PairingConfiguration(name: "Old", host: "https://pi.hole", token: "secret", allowSelfSignedCert: false,
                                                  now: Date(timeIntervalSince1970: 0))
        #expect(throws: Never.self) { try historical.encodedString() }
        #expect(throws: (any Error).self) { try PairingConfiguration.decode(historical.encodedString(), now: now) }
    }

    @Test func rejectsInvalidEnvelopeAndVersion() throws {
        let valid = try payload()
        for value in ["", "not a URL", "piholecontrols://pair?data=%%%", "piholecontrols://pair?data=e30",
                      "piholecontrols://pair?data=" + base64URL(Data("null".utf8)),
                      valid + "&other=value", valid + "&data=e30", valid + "#fragment",
                      valid.replacingOccurrences(of: "://pair?", with: "://pair/?"),
                      valid.replacingOccurrences(of: "piholecontrols:", with: "https:"),
                      try payload(["version": 2]), try payload(["version": "1"]),
                      try payload(["version": NSNull()]), try payload(["token": NSNull()]),
                      try payload(["createdAt": now.addingTimeInterval(1).timeIntervalSince1970]),
                      try payload(["expiresAt": now.addingTimeInterval(301).timeIntervalSince1970]),
                      try payload(["expiresAt": now.timeIntervalSince1970]),
                      try payload(["extra": true])] {
            #expect(throws: (any Error).self) { try PairingConfiguration.decode(value, now: now) }
        }
    }

    @Test(arguments: ["pi.hole", "ftp://pi.hole", "https://", "https://user:pass@pi.hole", "https://@pi.hole",
                      "https://pi.hole/", "https://pi.hole/admin", "https://pi.hole?x=1", "https://pi.hole#x",
                      "https://pi.hole:0", "https://pi.hole:65536", "https://pi.hole:abc", "https://pi.hole:",
                      " https://pi.hole", "https://pi.hole\n", "https://pi%2ehole", "https://bad_host", "https://-bad.host"])
    func rejectsInvalidHost(_ host: String) throws {
        #expect(throws: (any Error).self) { try configuration(host: host) }
        #expect(throws: (any Error).self) { try PairingConfiguration.decode(payload(["host": host]), now: now) }
    }

    @Test(arguments: ["http://pi.hole", "https://192.168.1.2:8080", "https://[2001:db8::1]:443", "https://localhost"])
    func acceptsOrigins(_ host: String) throws {
        #expect(try configuration(host: host).host == host)
    }

    @Test(arguments: ["", " ", "abc def", "abc\n", "abc\r\nheader", "abc\u{0000}"])
    func rejectsInvalidCredential(_ token: String) throws {
        #expect(throws: (any Error).self) { try configuration(token: token) }
        #expect(throws: (any Error).self) { try PairingConfiguration.decode(payload(["token": token]), now: now) }
    }

    @Test func boundsFieldsAndQRCode() throws {
        #expect(throws: (any Error).self) { try configuration(token: String(repeating: "s", count: 513)) }
        #expect(throws: (any Error).self) { try PairingConfiguration(name: String(repeating: "n", count: 129), host: "https://pi.hole", token: "secret", allowSelfSignedCert: false, now: now) }
        #expect(throws: (any Error).self) { try PairingConfiguration(name: " ", host: "https://pi.hole", token: "secret", allowSelfSignedCert: false, now: now) }
        #expect(throws: (any Error).self) { try PairingConfiguration.decode(String(repeating: "x", count: 2049), now: now) }
        #expect(throws: (any Error).self) { try PairingConfiguration.decode(payload(["token": String(repeating: "s", count: 513)]), now: now) }
        let largest = try PairingConfiguration(name: String(repeating: "n", count: 128), host: "https://pi.hole", token: String(repeating: "s", count: 512), allowSelfSignedCert: true, now: now)
        #expect(try largest.encodedString().utf8.count <= 2048)
        #expect(throws: (any Error).self) {
            try PairingConfiguration(name: String(repeating: "\\", count: 128),
                                     host: "https://" + String(repeating: "a", count: 63) + "." + String(repeating: "b", count: 63),
                                     token: String(repeating: "\\", count: 512), allowSelfSignedCert: false, now: now)
        }
    }
}

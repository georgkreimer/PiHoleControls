#if os(macOS)
import Foundation
import Testing
@testable import PiHoleControls

@Suite("Tailscale Discovery")
struct TailscaleDiscoveryTests {
    private static let fixture = Data(#"""
    {"BackendState":"Running","Self":{"ID":"self-id","HostName":"mac","DNSName":"mac.example.ts.net.","TailscaleIPs":["100.64.0.1"],"Online":true,"OS":"macOS"},
     "Peer":{"nodekey:a":{"ID":"peer-id","HostName":"pihole","DNSName":"pihole.example.ts.net.","TailscaleIPs":["100.100.1.2","fd7a:115c:a1e0::1234"],"Online":false,"OS":"linux"},"nodekey:b":{"HostName":"other","DNSName":"other.example.ts.net."}}}
    """#.utf8)

    private func peer() throws -> TailscalePeer {
        try #require(TailscaleDiscovery.decode(Self.fixture).peers?["nodekey:a"])
    }

    @Test func decodesSelfAndPeersIncludingOfflineAndMissingFields() throws {
        let status = try TailscaleDiscovery.decode(Self.fixture)
        #expect(status.devices.count == 3)
        #expect(status.devices.first(where: \.isSelf)?.peer.nodeID == "self-id")
        let peer = try peer()
        #expect(peer.nodeID == "peer-id")
        #expect(peer.hostName == "pihole")
        #expect(peer.dnsName == "pihole.example.ts.net.")
        #expect(peer.tailscaleIPs?.count == 2)
        #expect(peer.online == false)
        #expect(peer.os == "linux")
        #expect(status.devices.first(where: { $0.id == "peer:nodekey:b" })?.peer.online == nil)
    }

    @Test func handlesEmptyAndStoppedStatus() throws {
        let status = try TailscaleDiscovery.decode(Data(#"{"BackendState":"Stopped","Self":null,"Peer":null}"#.utf8))
        #expect(status.backendState == "Stopped")
        #expect(status.devices.isEmpty)
        #expect(throws: TailscaleDiscovery.Failure.invalidStatus) { try TailscaleDiscovery.decode(Data("{}".utf8)) }
        #expect(throws: TailscaleDiscovery.Failure.invalidStatus) { try TailscaleDiscovery.decode(Data("invalid".utf8)) }
    }

    @Test func excludesVPNProvidersAndOtherTailnetsButKeepsPersonalExitNodes() throws {
        let status = try TailscaleDiscovery.decode(Data(#"""
        {"BackendState":"Running","CurrentTailnet":{"MagicDNSSuffix":"Example.TS.NET.","MagicDNSEnabled":true},
         "Peer":{
          "own":{"HostName":"pihole","DNSName":"pihole.example.ts.net.","ExitNodeOption":true},
          "mullvad":{"HostName":"nl-ams-wg-004","DNSName":"nl-ams-wg-004.mullvad.ts.net.","ExitNodeOption":true},
          "shared":{"DNSName":"pihole.other.ts.net."},
          "suffix-trick":{"DNSName":"pihole.notexample.ts.net."},
          "nested":{"DNSName":"pihole.nested.example.ts.net."},
          "bare":{"DNSName":"example.ts.net."},
          "unknown":{"HostName":"unknown","TailscaleIPs":["100.64.0.2"]}
         }}
        """#.utf8))
        #expect(status.devices.map(\.id) == ["peer:own"])
    }

    @Test func unknownTailnetDoesNotExposeEveryVPNPeer() throws {
        let status = try TailscaleDiscovery.decode(Data(#"{"BackendState":"Running","Peer":{"vpn":{"DNSName":"nl-ams-wg-004.mullvad.ts.net."}}}"#.utf8))
        #expect(status.devices.isEmpty)
    }

    @Test func supportsLegacySuffixAndPrefersCurrentTailnetMetadata() throws {
        let legacy = try TailscaleDiscovery.decode(Data(#"{"BackendState":"Running","MagicDNSSuffix":"example.ts.net","Peer":{"own":{"DNSName":"pihole.example.ts.net."}}}"#.utf8))
        #expect(legacy.devices.count == 1)
        let current = try TailscaleDiscovery.decode(Data(#"{"BackendState":"Running","MagicDNSSuffix":"old.ts.net","CurrentTailnet":{"MagicDNSSuffix":"example.ts.net"},"Self":{"DNSName":"mac.old.ts.net."},"Peer":{"own":{"DNSName":"pihole.example.ts.net."}}}"#.utf8))
        #expect(current.devices.map(\.id) == ["peer:own"])
    }

    @Test func usesReportedMagicDNSNameBeforeIPsAndKeepsItsDeviceLabel() throws {
        #expect(TailscaleDiscovery.addresses(for: try peer()) == ["pihole.example.ts.net", "100.100.1.2", "fd7a:115c:a1e0::1234"])
        let renamed = try JSONDecoder().decode(TailscalePeer.self, from: Data(#"{"HostName":"Original Name","DNSName":"renamed.example.ts.net.","TailscaleIPs":["100.64.0.1"]}"#.utf8))
        #expect(TailscaleDiscovery.addresses(for: renamed).first == "renamed.example.ts.net")
    }

    @Test func matchingConfiguredHostComesFirstWithoutAutoSelecting() throws {
        let status = try TailscaleDiscovery.decode(Self.fixture)
        #expect(status.devices(matching: "http://pihole").first?.peer.nodeID == "peer-id")
        #expect(status.devices(matching: "http://100.100.1.2").first?.peer.nodeID == "peer-id")
    }

    @Test(arguments: ["http://100.100.1.2:8080", "https://PIHOLE.EXAMPLE.TS.NET.:443", "http://[fd7a:115c:a1e0:0:0:0:0:1234]"])
    func exactMatchesOnlyTailnetIdentity(host: String) throws {
        #expect(TailscaleDiscovery.match(host: host, peer: try peer()) == .exact)
    }

    @Test(arguments: ["http://192.168.1.2", "http://127.0.0.1", "http://100.100.1.20", "http://pihole.local", "http://pihole.example.ts.net.evil.test"])
    func noLANOrSuffixGuessing(host: String) throws {
        #expect(TailscaleDiscovery.match(host: host, peer: try peer()) == .none)
    }

    @Test func shortNameIsOnlyCandidate() throws {
        #expect(TailscaleDiscovery.match(host: "http://pihole", peer: try peer()) == .nameCandidate)
    }

    @Test func preservesSchemeAndPortWithoutCopyingSecrets() throws {
        let url = try TailscaleDiscovery.suggestedURL(host: "https://192.168.1.2:8443/admin?token=secret#fragment", peer: peer(), address: "100.100.1.2")
        #expect(url == "https://100.100.1.2:8443")
        #expect(try TailscaleDiscovery.suggestedURL(host: "192.168.1.2:8080", peer: peer(), address: "pihole.example.ts.net") == "http://pihole.example.ts.net:8080")
        #expect(try TailscaleDiscovery.suggestedURL(host: "http://localhost:80", peer: peer(), address: "fd7a:115c:a1e0::1234") == "http://[fd7a:115c:a1e0::1234]:80")
    }

    @Test(arguments: ["", "ftp://192.168.1.2", "https://user:password@pihole:443", "http://pihole:99999", "http://pihole:0", "http:///admin", "http://pi hole"])
    func rejectsUnsafeConfiguredURLs(host: String) throws {
        #expect(throws: TailscaleDiscovery.Failure.invalidHost) {
            try TailscaleDiscovery.suggestedURL(host: host, peer: peer(), address: "100.100.1.2")
        }
    }

    @Test(arguments: ["127.0.0.1", "192.168.1.2", "evil.test", "pihole.example.ts.net@evil.test", "100.100.1.2/admin"])
    func rejectsUnreportedAddresses(address: String) throws {
        #expect(throws: TailscaleDiscovery.Failure.invalidAddress) {
            try TailscaleDiscovery.suggestedURL(host: "http://localhost", peer: peer(), address: address)
        }
    }

    @Test func filtersNonTailnetIPsAndInvalidDNS() throws {
        let peer = try JSONDecoder().decode(TailscalePeer.self, from: Data(#"{"DNSName":"evil.test/path","TailscaleIPs":["192.168.1.2","127.0.0.1","100.63.0.1","100.128.0.1","::1","fd00::1","100.64.0.1"]}"#.utf8))
        #expect(TailscaleDiscovery.addresses(for: peer) == ["100.64.0.1"])
        #expect(TailscaleDiscovery.match(host: "http://192.168.1.2", peer: peer) == .none)
    }

    @Test func injectableReaderDoesNotTouchProductionState() async throws {
        let discovery = TailscaleDiscovery(readStatus: { Self.fixture })
        #expect(try await discovery.discover().devices.count == 3)
        let failing = TailscaleDiscovery(readStatus: { throw TailscaleDiscovery.Failure.unavailable })
        await #expect(throws: TailscaleDiscovery.Failure.unavailable) { try await failing.discover() }
    }

    private func process(_ executable: String, _ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = [:]
        return process
    }

    @Test func capturesOutputAndExitFailure() async throws {
        let data = try await TailscaleStatusProcess.capture(process("/bin/echo", ["fixture"]), timeout: 2)
        #expect(String(decoding: data, as: UTF8.self) == "fixture\n")
        await #expect(throws: TailscaleDiscovery.Failure.exited(1)) {
            try await TailscaleStatusProcess.capture(process("/usr/bin/false", []), timeout: 2)
        }
    }

    @Test func timeoutKillsChildWithoutWaitingForItsExit() async {
        let child = process("/bin/sleep", ["60"])
        await #expect(throws: TailscaleDiscovery.Failure.timedOut) {
            try await TailscaleStatusProcess.capture(child, timeout: 0.1)
        }
    }

    @Test func cancellationIsBounded() async {
        let child = process("/bin/sleep", ["60"])
        let task = Task { try await TailscaleStatusProcess.capture(child, timeout: 8) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func excessiveOutputIsBounded() async {
        await #expect(throws: TailscaleDiscovery.Failure.outputTooLarge) {
            try await TailscaleStatusProcess.capture(process("/usr/bin/yes", ["fixture"]), timeout: 5)
        }
    }
}
#endif

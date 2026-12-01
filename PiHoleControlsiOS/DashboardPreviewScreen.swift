#if DEBUG && targetEnvironment(simulator)
import SwiftUI
import PiHoleKit

/// Exercises the real dashboard without network access or a Keychain credential.
struct DashboardPreviewScreen: View {
    private let server = ServerConfiguration(name: "Home Pi-hole", host: "https://fixture.example.ts.net")
    @State private var controller = PiHoleServerController(clientFactory: { _, _, _ in DashboardFixtureClient.shared })

    var body: some View {
        NavigationStack {
            DashboardView(server: server, token: "fixture-only", onSettings: {}, controller: controller)
                .navigationTitle(server.name).navigationBarTitleDisplayMode(.inline)
        }
    }
}

private actor DashboardFixtureClient: PiHoleClientProtocol {
    static let shared = DashboardFixtureClient()
    private var enabled = true
    func fetchStatus(allowLegacyFallback: Bool) async throws -> Bool { enabled }
    func enableBlocking() async throws { enabled = true }
    func disableBlocking(durationSeconds: Int?) async throws { enabled = false }
    func fetchSummary() async throws -> PiHoleSummary {
        PiHoleSummary(queriesToday: 54_321, blockedToday: 12_345, blockPercentage: 22.7)
    }
}
#endif

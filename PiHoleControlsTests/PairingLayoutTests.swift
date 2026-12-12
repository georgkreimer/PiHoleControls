import AppKit
import SwiftUI
import Testing
@testable import PiHoleControls

@MainActor
struct PairingLayoutTests {
    @Test(arguments: [300.0, 360.0])
    func connectionFeedbackKeepsControlsInPlace(width: CGFloat) throws {
        let suite = "PiHoleControls.ConnectionLayout.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PiHoleStore(defaults: defaults,
            tokenStorage: TokenStorage(load: { "fixture" }, save: { _ in }), monitorNetwork: false)
        store.host = "https://fixture.invalid"

        func height(_ result: PiHoleStore.ConnectionTestResult?, busy: Bool = false) -> CGFloat {
            let settings = SettingsContentView(store: store, onBack: width == 300 ? {} : nil,
                                               testResult: result, isTesting: busy)
                .defaultAppStorage(defaults)
                .frame(width: width)
                .fixedSize(horizontal: false, vertical: true)
            return NSHostingView(rootView: settings).fittingSize.height
        }

        let initial = height(nil)
        #expect(initial > 300)
        #expect(height(nil, busy: true) == initial)
        #expect(height(.success) == initial)
        let failure = PiHoleStore.ConnectionTestResult.failure("Connection timed out. Check the server and try again.")
        #expect(height(failure, busy: true) == height(failure))
    }

    @Test func settingsAndTailnetLayoutsStayWithinTheirSurfaces() async throws {
        let suite = "PiHoleControls.SettingsLayout.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PiHoleStore(defaults: defaults,
            tokenStorage: TokenStorage(load: { nil }, save: { _ in }), monitorNetwork: false)
        store.host = "https://pihole.example.ts.net"
        store.token = "fixture-only"
        try await capture(SettingsView().environmentObject(store).defaultAppStorage(defaults),
                          name: "settings", width: 360)
        try await capture(TailscaleDiscoveryView(host: store.host, onSelect: { _ in }, onCancel: {})
            .padding(16).frame(width: 300).background(Color(nsColor: .windowBackgroundColor)),
            name: "tailnet", width: 300)
    }

    @Test func statusPanelKeepsItsNaturalHeight() async throws {
        let suite = "PiHoleControls.StatusLayout.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = MockPiHoleClient()
        let store = PiHoleStore(clientFactory: { _, _, _ in client }, defaults: defaults,
            tokenStorage: TokenStorage(load: { nil }, save: { _ in }), monitorNetwork: false)
        store.host = "https://pihole.example.ts.net"
        store.token = "fixture-only"
        await store.refreshStatus()?.value
        try await capture(ContentView().environmentObject(store).defaultAppStorage(defaults),
                          name: "status", width: 300)
    }

    private func capture<V: View>(_ root: V, name: String, width: CGFloat) async throws {
        let controller = NSHostingController(rootView: root)
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.orderFront(nil)
        try await Task.sleep(for: .milliseconds(800))
        let size = controller.view.fittingSize
        #expect(abs(size.width - width) < 1)
        #expect(size.height > 100)
        #expect(size.height <= (NSScreen.main?.visibleFrame.height ?? 800) - 100)
        window.setContentSize(size)
        controller.view.layoutSubtreeIfNeeded()
        let bitmap = try #require(controller.view.bitmapImageRepForCachingDisplay(in: controller.view.bounds))
        controller.view.cacheDisplay(in: controller.view.bounds, to: bitmap)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: "/tmp/pihole-updated-\(name).png"))
    }

    @Test func labeledPairingActionsFitServerCard() {
        let view = NSHostingView(rootView: PairingActions(isConfigured: true, onPair: {}))
        #expect(view.fittingSize.width <= 240)
    }

    @Test func pairingFitsPopoverWidth() throws {
        let suite = "PiHoleControls.PairingLayout.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PiHoleStore(defaults: defaults,
            tokenStorage: TokenStorage(load: { nil }, save: { _ in }), monitorNetwork: false)
        store.host = "https://pihole.example.ts.net"
        store.token = "fixture-only"
        let view = NSHostingView(rootView: PairingView(store: store, host: store.host, onBack: {}))
        let size = view.fittingSize
        #expect(size.width == 300)
        #expect(size.height < 700)
        view.frame = NSRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: "/tmp/pihole-inline-pairing-preview.png"))
    }
}

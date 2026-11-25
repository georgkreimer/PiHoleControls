import AppKit
import SwiftUI
import Testing
@testable import PiHoleControls

@MainActor
struct PairingLayoutTests {
    @Test func labeledPairingActionsFitServerCard() {
        let view = NSHostingView(rootView: PairingActions(isConfigured: true, onPair: {}, onTailnet: {}))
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

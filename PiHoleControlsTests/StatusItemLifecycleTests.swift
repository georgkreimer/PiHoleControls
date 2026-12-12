import AppKit
import Testing
@testable import PiHoleControls

@MainActor
struct StatusItemLifecycleTests {
    @Test func popoverContentIsLazyReleasedAndCanReopen() async throws {
        let suite = "PiHoleControls.StatusLifecycle.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = MockPiHoleClient()
        let store = PiHoleStore(clientFactory: { _, _, _ in client }, defaults: defaults,
            tokenStorage: TokenStorage(load: { nil }, save: { _ in }), monitorNetwork: false)
        store.host = "https://fixture.invalid"
        store.token = "fixture-only"
        let controller = StatusItemController(store: store)
        defer { controller.invalidate() }
        // A real window avoids depending on asynchronous system menu-bar placement.
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 100, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.makeKeyAndOrderFront(nil)
        let anchor = try #require(window.contentView)
        // Other window-rendering tests must not dismiss this popover by taking focus.
        controller.popover.behavior = .applicationDefined
        #expect(controller.popover.contentViewController == nil)
        for _ in 0..<2 {
            controller.showPopover(relativeTo: anchor.bounds, of: anchor)
            #expect(controller.popover.animates == !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            // Wait for native presentation and natural sizing, not a fixed animation delay.
            for _ in 0..<100 {
                if controller.popover.isShown,
                   let view = controller.popover.contentViewController?.view,
                   view.frame.width == 300, view.frame.height > 200 { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(controller.popover.isShown)
            let view = try #require(controller.popover.contentViewController?.view)
            #expect(view.frame.width == 300)
            #expect(view.frame.height > 200)
            controller.popover.performClose(nil)
            for _ in 0..<100 where controller.popover.contentViewController != nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(!controller.popover.isShown)
            #expect(controller.popover.contentViewController == nil)
        }
        #expect(client.enableBlockingCallCount == 0)
        #expect(client.disableBlockingCallCount == 0)
    }
}

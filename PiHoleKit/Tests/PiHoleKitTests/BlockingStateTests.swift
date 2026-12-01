import Foundation
import Testing
import PiHoleKit

struct BlockingStateTests {
    @Test func terminologyIsShared() {
        #expect(BlockingState(enabled: true).title == "Blocking active")
        #expect(BlockingState(enabled: false).title == "Blocking paused")
        #expect(BlockingState(enabled: nil).title == "Status unavailable")
    }

    @Test func cachedOrFailedWidgetStatusNeverClaimsToBeLive() {
        let server = ServerConfiguration(name: "Fixture", host: "https://fixture.example")
        let now = Date(timeIntervalSince1970: 2_000)
        let fresh = PiHoleWidgetStatus(server: server, isBlockingEnabled: true, updatedAt: now)
        #expect(fresh.state(at: now).title == "Blocking active")
        #expect(fresh.state(at: now.addingTimeInterval(1200)).title == "Status unavailable")
        for issue in [PiHoleWidgetStatus.Issue.unreachable, .credentialUnavailable] {
            let failed = PiHoleWidgetStatus(server: server, isBlockingEnabled: true, updatedAt: now, issue: issue)
            #expect(failed.state(at: now).title == "Status unavailable")
            #expect(failed.isBlockingEnabled == true)
        }
    }
}

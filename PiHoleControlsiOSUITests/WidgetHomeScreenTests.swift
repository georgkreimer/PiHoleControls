#if PIHOLE_WIDGET_HOST_REVIEW
import XCTest
import Darwin

/// Run only on a disposable simulator with OTHER_SWIFT_FLAGS=-DPIHOLE_WIDGET_HOST_REVIEW.
@MainActor
final class WidgetHomeScreenTests: XCTestCase {
    func testWidgetOnHomeScreen() throws {
        continueAfterFailure = false
        // SpringBoard menus never report animation-idle on some simulator runtimes.
        // This is an opt-in test-runner setting, not part of either shipping target.
        let lookup = UnsafeMutableRawPointer(bitPattern: -2)
        guard let getter = dlsym(lookup, "_XCTApplicationStateTimeout"),
              let setter = dlsym(lookup, "_XCTSetApplicationStateTimeout") else {
            throw XCTSkip("This Xcode does not expose the review runner's idle timeout.")
        }
        let getTimeout = unsafeBitCast(getter, to: (@convention(c) () -> Double).self)
        let setTimeout = unsafeBitCast(setter, to: (@convention(c) (Double) -> Void).self)
        let previous = getTimeout()
        setTimeout(2)
        defer { setTimeout(previous) }
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        app.launch()
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let icon = springboard.icons["Pi-hole Controls"].firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 10))
        icon.press(forDuration: 1.5)
        springboard.buttons["Edit Home Screen"].tap()
        let edit = springboard.buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        let addWidget = springboard.buttons["Add Widget"]
        XCTAssertTrue(addWidget.waitForExistence(timeout: 5))
        addWidget.tap()
        let search = springboard.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Pi-hole")
        let result = springboard.staticTexts["Pi-hole Controls"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        result.tap()
        let smallPreview = springboard.buttons.matching(NSPredicate(format: "value == 'Widget, Small'")).firstMatch
        XCTAssertTrue(smallPreview.waitForExistence(timeout: 10))
        smallPreview.swipeLeft()
        let mediumPreview = springboard.buttons.matching(NSPredicate(format: "value == 'Widget, Medium'")).firstMatch
        XCTAssertTrue(mediumPreview.waitForExistence(timeout: 5))
        springboard.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).firstMatch.tap()
        let done = springboard.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        let screenshot = XCTAttachment(screenshot: springboard.screenshot())
        screenshot.name = "Medium widget on the Home Screen"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let tree = XCTAttachment(string: springboard.debugDescription)
        tree.name = "Widget Home Screen controls"
        tree.lifetime = .keepAlways
        add(tree)
    }
}
#endif

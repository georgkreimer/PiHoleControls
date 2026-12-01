import XCTest

@MainActor
final class DashboardPresentationTests: XCTestCase {
    func testPrimaryActionStaysInPlaceAcrossPauseAndResume() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--dashboard-preview"]
        app.launch()
        let status = app.staticTexts["blocking-status"]
        let action = app.buttons["blocking-primary-action"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        wait(for: [expectation(for: NSPredicate(format: "label == %@", "Blocking active"), evaluatedWith: status)], timeout: 5)
        waitForEnabled(action)
        let activeY = action.frame.minY
        capture(app, "Active dashboard")
        action.tap()
        wait(for: [expectation(for: NSPredicate(format: "label == %@", "Blocking paused"), evaluatedWith: status)], timeout: 5)
        waitForEnabled(action)
        XCTAssertEqual(action.label, "Resume blocking")
        XCTAssertEqual(action.frame.minY, activeY, accuracy: 1)
        capture(app, "Paused dashboard")
        action.tap()
        wait(for: [expectation(for: NSPredicate(format: "label == %@", "Blocking active"), evaluatedWith: status)], timeout: 5)
        waitForEnabled(action)
        XCTAssertEqual(action.label, "Pause for 5 minutes")
        XCTAssertEqual(action.frame.minY, activeY, accuracy: 1)
    }

    private func waitForEnabled(_ element: XCUIElement) {
        wait(for: [expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: element)], timeout: 5)
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

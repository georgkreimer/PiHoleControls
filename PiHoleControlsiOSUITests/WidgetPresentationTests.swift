import XCTest

@MainActor
final class WidgetPresentationTests: XCTestCase {
    private func launch(_ arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--widget-preview"] + arguments
        app.launch()
        return app
    }

    func testActiveWidgetsEmphasizePause() {
        let app = launch()
        XCTAssertTrue(app.navigationBars["Widget Preview"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["widget-pause"].firstMatch.exists)
        XCTAssertEqual(app.buttons.matching(identifier: "widget-resume").count, 0)
        XCTAssertTrue(app.staticTexts["Blocking active"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["ago"].exists)
        XCTAssertTrue(app.staticTexts["widget-updated"].firstMatch.label.hasPrefix("Updated "))
        XCTAssertFalse(app.staticTexts["https://pihole.fixture.test"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Small and medium Pi-hole widget layouts"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testAppDefaultDurationUpdatesWidgetActionLabels() {
        let app = launch()
        app.buttons["Settings"].tap()
        let picker = app.buttons["default-pause-duration"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.tap()
        app.buttons["15 Minutes"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "widget-pause").firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "widget-pause").firstMatch.label, "Pause blocking for 15 minutes")
    }

    func testStaleStatusIsClearlyLabeled() {
        let app = launch(["--widget-stale"])
        XCTAssertTrue(app.staticTexts["Status unavailable"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts.matching(identifier: "Last known: active").count, 2)
        XCTAssertTrue(app.buttons["Resume"].firstMatch.isEnabled)
        capture(app, name: "Unavailable widgets keep cached state secondary")
    }

    func testUnconfiguredWidgetHasNoMutationButtons() {
        let app = launch(["--widget-empty"])
        XCTAssertTrue(app.navigationBars["Widget Preview"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["widget-pause"].exists)
        XCTAssertFalse(app.buttons["widget-resume"].exists)
        XCTAssertTrue(app.staticTexts["Open the app to choose a server."].firstMatch.exists)
    }

    func testPausedWidgetsEmphasizeResume() {
        let app = launch(["--widget-paused"])
        XCTAssertTrue(app.buttons["widget-resume"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["widget-resume"].firstMatch.exists)
        XCTAssertFalse(app.buttons["widget-pause"].exists)
        XCTAssertTrue(app.staticTexts["Blocking paused"].firstMatch.exists)
        capture(app, name: "Paused widgets emphasize Resume")
    }

    func testWidgetsWithLargeTextAndDarkAppearance() {
        let app = launch(["--widget-paused", "-UIPreferredContentSizeCategoryName",
                          "UICTContentSizeCategoryAccessibilityM", "--preview-dark"])
        XCTAssertTrue(app.buttons["widget-resume"].firstMatch.waitForExistence(timeout: 5))
        capture(app, name: "Widgets with large text and dark appearance")
    }

    private func capture(_ app: XCUIApplication, name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}

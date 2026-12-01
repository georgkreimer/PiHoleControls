import XCTest

@MainActor
final class PairingFlowTests: XCTestCase {
    private func launch(_ arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"] + arguments
        app.launch()
        return app
    }

    private func scan(_ app: XCUIApplication) {
        let pair = app.buttons["Pair with Mac"]
        XCTAssertTrue(pair.waitForExistence(timeout: 5))
        pair.tap()
        let scan = app.buttons["Scan Fixture Code"]
        XCTAssertTrue(scan.waitForExistence(timeout: 5))
        scan.tap()
    }

    func testAddServerOpensEditorDirectly() {
        let app = launch()
        XCTAssertTrue(app.buttons["Add a Server"].waitForExistence(timeout: 5))
        app.buttons["Add a Server"].tap()
        XCTAssertTrue(app.textFields["Server address"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["Name"].exists)
        XCTAssertTrue(app.secureTextFields["API token or app password"].exists)
        XCTAssertFalse(app.navigationBars["Settings"].exists)
    }

    func testFirstScanShowsServerDetailsAndSaveAction() {
        let app = launch()
        scan(app)
        XCTAssertTrue(app.staticTexts["Name, Test Pi-hole"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Address, http://pihole.example.ts.net"].exists)
        XCTAssertTrue(app.buttons["Save Server"].isEnabled)
        XCTAssertFalse(app.staticTexts["fixture-only-never-production"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Pairing confirmation with server details"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testCancelAndRescanKeepsConfirmationContent() {
        let app = launch()
        scan(app)
        XCTAssertTrue(app.staticTexts["Name, Test Pi-hole"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        scan(app)
        XCTAssertTrue(app.staticTexts["Name, Test Pi-hole"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Save Server"].isEnabled)
    }

    func testUnverifiedCertificatesRequireExplicitConsent() {
        let app = launch(["--unverified-pairing"])
        scan(app)
        let consent = app.switches["Allow unverified certificates"]
        XCTAssertTrue(consent.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Save Server"].isEnabled)
        // SwiftUI exposes the entire labeled row as a switch; tap its control.
        consent.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let consentScreenshot = XCTAttachment(screenshot: app.screenshot())
        consentScreenshot.name = "Certificate consent after tap"
        consentScreenshot.lifetime = .keepAlways
        add(consentScreenshot)
        XCTAssertEqual(consent.value as? String, "1")
        let enabled = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: app.buttons["Save Server"])
        wait(for: [enabled], timeout: 3)
        app.buttons["Cancel"].tap()
        scan(app)
        XCTAssertTrue(consent.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Save Server"].isEnabled)
    }

    func testInvalidScanDoesNotOpenEmptyConfirmation() {
        let app = launch(["--invalid-pairing"])
        scan(app)
        XCTAssertTrue(app.alerts["Pairing Failed"].waitForExistence(timeout: 5))
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(app.buttons["Pair with Mac"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Confirm Pairing"].exists)
    }
}

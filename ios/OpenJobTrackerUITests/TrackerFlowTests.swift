import XCTest

final class TrackerFlowTests: XCTestCase {
    func testFilteredQueueAndManualReceipt() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        if app.tabBars.buttons["Settings"].exists {
            app.tabBars.buttons["Settings"].tap()
            app.buttons["Disconnect"].tap()
        }

        let address = app.textFields["bridgeAddress"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        if (address.value as? String) != "http://127.0.0.1:8878" {
            address.tap()
            address.typeText("http://127.0.0.1:8878")
        }
        let key = app.secureTextFields["bridgeKey"]
        key.tap()
        key.typeText(String(repeating: "a", count:64))
        app.buttons["Connect"].tap()

        XCTAssertTrue(app.staticTexts["Platform Engineer"].waitForExistence(timeout: 15))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Platform Engineer"].waitForExistence(timeout: 15))
        let search = app.textFields["jobSearch"]
        XCTAssertTrue(search.waitForExistence(timeout:5))
        let center = search.frame
        app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:center.midX,dy:center.midY)).tap()
        search.typeText("Platform\n")
        XCTAssertFalse(app.staticTexts["Data Engineer"].exists)
        app.buttons["Apply All (1)"].tap()
        app.buttons["Prepare 1 Draft"].tap()

        app.tabBars.buttons["Review"].tap()
        XCTAssertTrue(app.staticTexts["Platform Engineer"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Pending Submit"].exists)
        XCTAssertTrue(app.staticTexts["Pending Submit"].waitForExistence(timeout: 24))
        app.staticTexts["Platform Engineer"].tap()
        XCTAssertTrue(app.staticTexts["Open Filled Application"].exists || app.links["Open Filled Application"].exists)
        app.buttons["Record Employer Confirmation"].tap()
        let save = app.buttons["Save Confirmed Submission"]
        XCTAssertFalse(save.isEnabled)
        let receipt = app.descendants(matching:.any)["receiptEvidence"]
        XCTAssertTrue(receipt.waitForExistence(timeout: 6))
        receipt.tap()
        receipt.typeText("Synthetic employer confirmation A1")
        app.buttons["receiptAttestation"].tap()
        if !save.isHittable { app.swipeUp() }
        XCTAssertTrue(save.isEnabled)
        save.tap()

        app.tabBars.buttons["Submitted"].tap()
        XCTAssertTrue(app.staticTexts["Platform Engineer"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Data Engineer"].exists)
        app.tabBars.buttons["Prepare"].tap()
        app.staticTexts["Platform Engineer"].tap()
        app.buttons["Generate Interview Plan"].tap()
        XCTAssertTrue(app.staticTexts["How would you operate a reliable service?"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Settings"].tap()
        app.buttons["Disconnect"].tap()
    }
}

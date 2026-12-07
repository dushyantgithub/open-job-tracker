import XCTest
import UIKit

final class TrackerFlowTests: XCTestCase {
    func testCountryAndCityFiltersCanBeToggledAndCleared() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Found Jobs"].tap()
        let filters = app.buttons["Filters"]
        XCTAssertTrue(filters.waitForExistence(timeout: 8))
        filters.tap()

        for (title, link, location) in [("Countries", "Countries", "India"),
                                        ("Indian Cities", "Indian cities", "Ahmedabad")] {
            app.staticTexts[link].tap()
            let toggle = app.switches[location].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            let control = toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5))
            control.tap()
            XCTAssertEqual(toggle.value as? String, "1")
            control.tap()
            XCTAssertEqual(toggle.value as? String, "0")
            control.tap()
            app.navigationBars[title].buttons["Filters"].tap()
            app.staticTexts[link].tap()
            XCTAssertEqual(toggle.value as? String, "1")
            app.buttons["Clear"].tap()
            XCTAssertEqual(toggle.value as? String, "0")
            app.navigationBars[title].buttons["Filters"].tap()
        }

        app.buttons["Done"].tap()
        XCTAssertTrue(filters.waitForExistence(timeout: 5))
    }

    func testIPhoneResumePickerOpensWithoutConnectingToMac() {
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        let upload = app.buttons["uploadPhoneResume"]
        XCTAssertTrue(upload.waitForExistence(timeout:8))
        upload.tap()
        let cancel = app.buttons["Cancel"].firstMatch
        let open = app.navigationBars.buttons["Open"].firstMatch
        let names = app.navigationBars.matching(NSPredicate(format:"identifier IN %@", ["Browse","Recents","Files"]))
        XCTAssertTrue(cancel.waitForExistence(timeout:8) || open.exists || names.firstMatch.exists,
            "The native Files picker should open from iPhone Settings.")
    }

    func testFilteredQueueAndManualReceipt() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        app.tabBars.buttons["Settings"].tap()
        let workspace = app.buttons["Mac Workspace"]
        if !workspace.isHittable { app.swipeUp() }
        workspace.tap()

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
        app.buttons["emailHiringManager"].tap()
        XCTAssertTrue(app.navigationBars["Email Hiring Manager"].waitForExistence(timeout:6))
        XCTAssertTrue(app.descendants(matching:.any)["hiringEmailRecipient"].firstMatch.exists)
        app.navigationBars["Email Hiring Manager"].buttons["Close"].tap()
        let jobDescription = app.descendants(matching:.any)["replyableJobDescription"].firstMatch
        if !jobDescription.isHittable { app.swipeUp() }
        XCTAssertTrue(jobDescription.waitForExistence(timeout:6))
        jobDescription.coordinate(withNormalizedOffset:CGVector(dx:0.12,dy:0.12)).press(forDuration:1.1)
        let action = app.menuItems["AI Reply"].firstMatch
        if !action.waitForExistence(timeout:2), app.buttons["Forward"].firstMatch.isHittable {
            app.buttons["Forward"].firstMatch.tap()
        }
        XCTAssertTrue(action.waitForExistence(timeout:5))
        action.tap()
        let pastedReply = "Synthetic answer for the selected passage."
        UIPasteboard.general.string = pastedReply
        let paste = app.buttons["pasteAIReply"]
        XCTAssertTrue(paste.waitForExistence(timeout:5))
        paste.tap()
        XCTAssertTrue(app.staticTexts["aiReplyAnswer"].waitForExistence(timeout:5))
        XCTAssertEqual(app.staticTexts["aiReplyAnswer"].label,pastedReply)
        app.buttons["copyAIReply"].tap()
        XCTAssertEqual(app.buttons["copyAIReply"].label,"Reply copied")
        app.buttons["Close AI Reply"].tap()
        if !app.buttons["Record Employer Confirmation"].isHittable { app.swipeDown() }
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
        if app.navigationBars["Mac Workspace"].exists {
            app.navigationBars.buttons.firstMatch.tap()
        }
        app.buttons["Use iPhone Workspace"].tap()
    }
}

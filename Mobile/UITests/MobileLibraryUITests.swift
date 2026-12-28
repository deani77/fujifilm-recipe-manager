import XCTest

final class MobileLibraryUITests: XCTestCase {
    func testCreateAndViewRecipeInNativeUI() throws {
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launch()
        let newRecipe = app.buttons["new-recipe"]
        XCTAssertTrue(newRecipe.waitForExistence(timeout: 20), "New recipe action should be accessible")
        newRecipe.tap()
        let name = app.textFields["recipe-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        let label = "Sample \(UUID().uuidString.prefix(8))"
        name.typeText(label)
        let save = app.buttons["save-recipe"]
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(app.navigationBars[label].waitForExistence(timeout: 15), "Saved recipe detail should appear")
        XCTAssertTrue(app.staticTexts["Unspecified film simulation"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Synthetic recipe detail"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}

extension MobileLibraryUITests {
    func testReviewWrittenRecipeAndOpenEditableDraft() {
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launch()
        let menu = app.buttons["Library actions"]
        XCTAssertTrue(menu.waitForExistence(timeout: 15))
        menu.tap()
        let importer = app.buttons["open-recipe-ocr"]
        if importer.waitForExistence(timeout: 5) { importer.tap() }
        else { app.buttons["Import from screenshot"].tap() }
        let field = app.textViews["recipe-ocr-text"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Film Simulation: Classic Chrome\nColor: +2\nClarity: 0")
        let review = app.buttons["recipe-ocr-review"]
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        review.tap()
        XCTAssertTrue(app.staticTexts["Recognized settings (3)"].waitForExistence(timeout: 5))
        // Reviewing should dismiss the keyboard so the recognized settings are visible.
        let keyboard = app.keyboards.firstMatch
        let keyboardHidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: keyboard)
        XCTAssertEqual(XCTWaiter.wait(for: [keyboardHidden], timeout: 5), .completed)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Screenshot recipe preview"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let open = app.buttons["recipe-ocr-edit"]
        if !open.isHittable { app.swipeUp() }
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
        let name = app.textFields["recipe-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["save-recipe"].isEnabled, "Name must be supplied before saving")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["new-recipe"].waitForExistence(timeout: 10))
    }
}

extension MobileLibraryUITests {
    func testUSBDiscoveryRequiresExplicitScan() {
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launch()
        let menu = app.buttons["Library actions"]
        XCTAssertTrue(menu.waitForExistence(timeout: 15))
        menu.tap()
        let action = app.buttons["open-usb-discovery"]
        if action.waitForExistence(timeout: 5) { action.tap() }
        else { app.buttons["Camera connection"].tap() }
        let scan = app.buttons["start-usb-discovery"]
        XCTAssertTrue(scan.waitForExistence(timeout: 10))
        XCTAssertTrue(scan.isEnabled)
        XCTAssertTrue(app.buttons["read-usb-identity"].exists)
        XCTAssertTrue(app.staticTexts["usb-discovery-status"].label.contains("tap Scan USB"))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Petrol mobile camera screen"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCTAssertTrue(app.staticTexts["Upload preview only. Recipe writes to the camera remain disabled until physical validation."].exists)
        XCTAssertFalse(app.buttons["preview-usb-upload"].exists)
        XCTAssertFalse(app.buttons["upload-disabled"].exists)
        let backup = app.buttons["backup-usb-banks"]
        XCTAssertTrue(backup.exists)
        backup.tap()
        XCTAssertTrue(app.buttons["Read and restore original slot"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(scan.isEnabled)
        XCTAssertTrue(app.staticTexts["usb-discovery-status"].label.contains("tap Scan USB"))
        app.buttons["Done"].tap()
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
    }
}

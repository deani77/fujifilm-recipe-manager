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

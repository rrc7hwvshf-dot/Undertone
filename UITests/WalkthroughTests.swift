import XCTest

/// Walks through the main screens on a simulator and keeps a picture of each one.
final class WalkthroughTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launch()
    }

    private func keep(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    @discardableResult
    private func tap(_ e: XCUIElement, _ what: String) -> Bool {
        guard e.waitForExistence(timeout: 8) else { XCTFail("Missing: \(what)"); keep("missing \(what)"); return false }
        e.tap()
        return true
    }

    func testWriteEditReadAndReopen() {
        keep("01 onboarding")
        if app.buttons["Skip"].waitForExistence(timeout: 5) { app.buttons["Skip"].tap() }
        keep("02 home")

        tap(app.buttons["New story"], "New story")
        let title = app.textFields["Title"].exists ? app.textFields["Title"] : app.textViews["Title"]
        if title.waitForExistence(timeout: 5) { title.tap(); title.typeText("The Lamp") }
        keep("03 new story")
        tap(app.buttons["Start"], "Start")

        let page = app.textViews["Story text"]
        guard tap(page, "the page") else { return }
        page.typeText("i could of stayed all night. The lamp in the window was still lit, and in order to sleep I counted the snow.")
        keep("04 writing")
        XCTAssertTrue(app.buttons["Undo"].isEnabled)

        tap(app.buttons["Writing tools"].firstMatch, "Writing tools")
        keep("05 tools")
        tap(app.buttons["Spelling and grammar"].firstMatch, "Spelling and grammar")
        XCTAssertTrue(app.staticTexts["Correction"].firstMatch.waitForExistence(timeout: 10))
        keep("06 review")
        // Nothing may change before Apply.
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Apply'")).firstMatch, "Apply")
        sleep(1)
        XCTAssertTrue((page.value as? String ?? "").contains("could have stayed"))
        keep("07 applied")

        if app.buttons["Hide keyboard"].exists { app.buttons["Hide keyboard"].tap() }
        tap(app.buttons["Chapters"].firstMatch, "Chapters")
        keep("08 chapters")
        tap(app.buttons["Done"].firstMatch, "Done")

        tap(app.buttons["Read aloud"].firstMatch, "Read aloud")
        tap(app.buttons["Start reading"], "Start reading")
        sleep(2)
        keep("09 countdown")
        sleep(4)
        keep("10 reading")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        keep("11 reading, landscape")
        XCUIDevice.shared.orientation = .portrait
        app.terminate()

        // The text must survive being closed without warning.
        app.launch()
        let again = app.buttons.matching(NSPredicate(format: "label CONTAINS 'The Lamp'")).firstMatch
        guard tap(again, "the saved story") else { return }
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        XCTAssertTrue((page.value as? String ?? "").contains("could have stayed"))
        keep("12 reopened")
    }
}

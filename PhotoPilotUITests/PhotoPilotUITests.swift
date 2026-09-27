import XCTest

/// Simulator smoke test of the whole loop on the synthetic capturer:
/// configure → start → countdown → capture → session grid → review → export sheet.
final class PhotoPilotUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        app.launch()
    }

    @MainActor
    func testLaunchShowsCameraTab() {
        XCTAssertTrue(app.tabBars.buttons["Camera"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["shoot.start"].exists)
    }

    @MainActor
    func testShootReviewAndExportLoop() {
        // Configure: no delay, fastest interval, 10 shots.
        app.buttons["shoot.delay"].tap()
        app.buttons["Off"].firstMatch.tap()
        app.buttons["shoot.interval"].tap()
        app.buttons["Fast"].firstMatch.tap()
        app.buttons["shoot.shots"].tap()
        app.buttons["10"].firstMatch.tap()
        XCTAssertTrue(app.buttons["shoot.start"].waitForExistence(timeout: 3))

        app.buttons["shoot.start"].tap()
        // A 10-shot fastest shoot finishes in a couple of seconds on the simulator, so the
        // Stop state may already be gone; the session auto-opening is the observable result.
        let reviewButton = app.buttons["grid.review"]
        XCTAssertTrue(reviewButton.waitForExistence(timeout: 30))
        XCTAssertEqual(app.otherElements.matching(identifier: "photo.cell").count + app.images.matching(identifier: "photo.cell").count >= 1, true)

        // Review: keep, delete, favorite via buttons, then undo, then finish with swipes.
        reviewButton.tap()
        let progress = app.staticTexts["review.progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertEqual(progress.label, "1 / 10")
        app.buttons["review.keep"].tap()
        app.buttons["review.reject"].tap()
        app.buttons["review.favorite"].tap()
        XCTAssertEqual(progress.label, "4 / 10")
        let undo = app.buttons["toast.action"]
        XCTAssertTrue(undo.waitForExistence(timeout: 2))
        undo.tap()
        XCTAssertEqual(progress.label, "3 / 10")
        app.buttons["review.favorite"].tap()

        let card = app.descendants(matching: .any).matching(identifier: "review.card").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        card.swipeRight()
        card.swipeLeft()
        card.swipeUp()
        let summary = app.descendants(matching: .any).matching(identifier: "review.summary").firstMatch
        while app.buttons["review.keep"].exists, !summary.exists {
            app.buttons["review.keep"].tap()
        }
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.contains("to delete") || app.buttons["review.deleteMarked"].exists)

        // Export favorites opens the export sheet (Photos access is undetermined on a fresh
        // simulator, so the sheet either prompts or reports; we only assert it appeared).
        app.buttons["review.exportFavorites"].tap()
        XCTAssertTrue(app.navigationBars["Export to Photos"].waitForExistence(timeout: 5))
        let allowButton = app.alerts.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'allow'")).firstMatch
        if allowButton.waitForExistence(timeout: 3) { allowButton.tap() }
        XCTAssertTrue(app.buttons["export.done"].waitForExistence(timeout: 20) || app.buttons["export.close"].exists)
        let firstResult = app.staticTexts["export.result"].exists ? app.staticTexts["export.result"].label : ""
        if app.buttons["export.done"].exists { app.buttons["export.done"].tap() } else { app.buttons["export.close"].tap() }

        // Exporting the same favorites again must not duplicate: either the sheet reports
        // "Already in Photos" or (if access was denied) the denied state again.
        if firstResult.contains("added to Photos") {
            app.buttons["review.exportFavorites"].tap()
            XCTAssertTrue(app.staticTexts["Already in Photos"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["Export again"].exists)
            app.buttons["export.close"].tap()
        }

        // Delete the marked photos and land back on the grid.
        app.buttons["review.deleteMarked"].tap()
        let confirm = app.buttons["Delete"].firstMatch
        if confirm.waitForExistence(timeout: 3) { confirm.tap() }
        XCTAssertTrue(app.buttons["grid.review"].waitForExistence(timeout: 5))
    }

    /// Shoot → review a few → Continue Shoot → the same shoot grows and review offers only the new photos.
    @MainActor
    func testContinueShootAppendsToTheSameShoot() {
        app.buttons["shoot.delay"].tap()
        app.buttons["Off"].firstMatch.tap()
        app.buttons["shoot.interval"].tap()
        app.buttons["Fast"].firstMatch.tap()
        app.buttons["shoot.shots"].tap()
        app.buttons["10"].firstMatch.tap()
        app.buttons["shoot.start"].tap()

        let header = app.staticTexts["grid.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 30))
        XCTAssertTrue(header.label.hasPrefix("10 photos"))

        // Review three, then leave the review.
        app.buttons["grid.review"].tap()
        XCTAssertTrue(app.buttons["review.keep"].waitForExistence(timeout: 5))
        app.buttons["review.keep"].tap()
        app.buttons["review.favorite"].tap()
        app.buttons["review.keep"].tap()
        app.buttons["review.close"].tap()

        // Continue Shoot: back on the camera, adding to this shoot.
        let continueButton = app.buttons["grid.continue"]
        XCTAssertTrue(continueButton.waitForExistence(timeout: 5))
        continueButton.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "continue.pill").firstMatch.waitForExistence(timeout: 5))
        app.buttons["shoot.start"].tap()

        // The same shoot reopens with 20 photos; earlier decisions are kept.
        let grown = NSPredicate(format: "label BEGINSWITH '20 photos'")
        expectation(for: grown, evaluatedWith: app.staticTexts["grid.header"])
        waitForExpectations(timeout: 30)
        XCTAssertTrue(app.staticTexts["grid.header"].label.contains("3 reviewed"))
        XCTAssertTrue(app.buttons["grid.review"].label.contains("17 new"))

        // Review resumes on the first undecided photo.
        app.buttons["grid.review"].tap()
        let progress = app.staticTexts["review.progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertEqual(progress.label, "4 / 20")
    }
}

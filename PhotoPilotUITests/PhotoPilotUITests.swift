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
        // Configure: no delay, fastest interval. Shoots run until Stop.
        app.buttons["shoot.configure"].tap()
        app.buttons["Off"].firstMatch.tap()
        app.buttons["Fastest"].firstMatch.tap()
        XCTAssertFalse(app.staticTexts["Number of shots"].exists)
        app.buttons["shoot.configure.done"].tap()

        app.buttons["shoot.start"].tap()
        let stop = app.buttons["shoot.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        let counter = app.descendants(matching: .any).matching(identifier: "shoot.counter").firstMatch
        let enough = NSPredicate { _, _ in
            let n = Int(counter.label.components(separatedBy: " ").first ?? "") ?? 0
            return n >= 8
        }
        expectation(for: enough, evaluatedWith: nil)
        waitForExpectations(timeout: 30)
        stop.tap()

        // The session auto-opens in the Sessions tab when the shoot finishes.
        let reviewButton = app.buttons["grid.review"]
        XCTAssertTrue(reviewButton.waitForExistence(timeout: 30))
        XCTAssertEqual(app.otherElements.matching(identifier: "photo.cell").count + app.images.matching(identifier: "photo.cell").count >= 1, true)

        // Review: keep, delete, favorite via buttons, then undo, then finish with swipes.
        reviewButton.tap()
        let progress = app.staticTexts["review.progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertTrue(progress.label.hasPrefix("1 / "))
        let total = progress.label.replacingOccurrences(of: "1 / ", with: "")
        app.buttons["review.keep"].tap()
        app.buttons["review.delete"].tap()
        app.buttons["review.favorite"].tap()
        XCTAssertEqual(progress.label, "4 / \(total)")
        app.buttons["review.undo"].tap()
        XCTAssertEqual(progress.label, "3 / \(total)")
        app.buttons["review.favorite"].tap()

        let card = app.descendants(matching: .any).matching(identifier: "review.card").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        card.swipeRight()
        card.swipeLeft()
        card.swipeUp()
        while app.buttons["review.keep"].exists, !app.staticTexts["review.summary"].exists {
            app.buttons["review.keep"].tap()
        }
        let summary = app.staticTexts["review.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.contains("to delete"))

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
}

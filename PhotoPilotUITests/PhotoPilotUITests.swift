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

/// Same loop with the Photo Intelligence development flag on: a shoot is analysed in the
/// background and Picks open from the grid.
final class PhotoPilotIntelligenceUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--intelligence-ui"]
        app.launch()
    }

    @MainActor
    func testPicksAppearAfterAShootAndAMomentCanBeChosen() {
        app.buttons["shoot.delay"].tap()
        app.buttons["Off"].firstMatch.tap()
        app.buttons["shoot.interval"].tap()
        app.buttons["Fast"].firstMatch.tap()
        app.buttons["shoot.shots"].tap()
        app.buttons["10"].firstMatch.tap()
        app.buttons["shoot.start"].tap()

        XCTAssertTrue(app.staticTexts["grid.header"].waitForExistence(timeout: 30))
        // Analysis runs after the shoot ends; on the simulator Vision runs on the CPU.
        let open = app.buttons["picks.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 90), "Picks never became ready")
        // The row re-renders as analysis finishes; a tap that lands mid-update can be dropped.
        let header = app.staticTexts["picks.header"]
        for _ in 0..<3 where !header.exists {
            open.tap()
            _ = header.waitForExistence(timeout: 4)
        }
        XCTAssertTrue(header.exists)
        XCTAssertTrue(header.label.contains("from 10 photos"), "header was: \(header.label)")
        let cell = app.buttons["picks.cell"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        cell.tap()

        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "moment.photo").firstMatch.waitForExistence(timeout: 5))
        // Favorite the shown frame, then choose an alternative if the Moment has one.
        app.buttons["moment.favorite"].tap()
        let alternatives = app.buttons.matching(identifier: "moment.alternative")
        if alternatives.count > 1 {
            alternatives.element(boundBy: 1).tap()
            app.buttons["moment.choose"].tap()
            XCTAssertTrue(app.staticTexts["Your pick"].waitForExistence(timeout: 5))
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(header.waitForExistence(timeout: 5))
    }
}

/// First-run experience on a brand-new install (`--fresh-install`: intro and hints unseen).
final class OnboardingUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--fresh-install"]
        app.launch()
    }

    @MainActor
    func testIntroWalksThroughToTheCamera() {
        let next = app.buttons["onboarding.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5), "fresh install shows the introduction")
        XCTAssertTrue(app.staticTexts["Set your shoot"].exists)
        next.tap()
        XCTAssertTrue(app.staticTexts["Fotori takes the photos"].waitForExistence(timeout: 3))
        next.tap()
        XCTAssertTrue(app.staticTexts["Keep the best"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["onboarding.skip"].exists, "the last page's button already leaves")
        app.buttons["onboarding.finish"].tap()
        XCTAssertTrue(app.buttons["shoot.start"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Camera"].isSelected)
    }

    @MainActor
    func testSkipGoesStraightToTheCameraAndReplayWorksFromSettings() {
        XCTAssertTrue(app.buttons["onboarding.skip"].waitForExistence(timeout: 5))
        app.buttons["onboarding.skip"].tap()
        XCTAssertTrue(app.buttons["shoot.start"].waitForExistence(timeout: 5))

        app.tabBars.buttons["Settings"].tap()
        let replay = app.buttons["settings.howItWorks"]
        for _ in 0..<8 where !replay.isHittable { app.swipeUp() }
        replay.tap()
        XCTAssertTrue(app.staticTexts["Set your shoot"].waitForExistence(timeout: 5))
        app.buttons["onboarding.next"].tap()
        app.buttons["onboarding.next"].tap()
        XCTAssertEqual(app.buttons["onboarding.finish"].label, "Done")
        app.buttons["onboarding.finish"].tap()
        XCTAssertTrue(replay.waitForExistence(timeout: 5), "replay returns to Settings")
    }

    @MainActor
    func testReviewHintAppearsOnceOnTheFirstReview() {
        app.buttons["onboarding.skip"].tap()
        app.buttons["shoot.delay"].tap(); app.buttons["Off"].firstMatch.tap()
        app.buttons["shoot.interval"].tap(); app.buttons["Fast"].firstMatch.tap()
        app.buttons["shoot.shots"].tap(); app.buttons["10"].firstMatch.tap()
        app.buttons["shoot.start"].tap()
        let review = app.buttons["grid.review"]
        XCTAssertTrue(review.waitForExistence(timeout: 30))
        review.tap()

        let gotIt = app.buttons["reviewHint.dismiss"]
        XCTAssertTrue(gotIt.waitForExistence(timeout: 5), "first review shows the swipe hint")
        gotIt.tap()
        XCTAssertFalse(gotIt.waitForExistence(timeout: 1))
        app.buttons["review.keep"].tap()
        app.buttons["review.close"].tap()

        XCTAssertTrue(review.waitForExistence(timeout: 5))
        review.tap()
        XCTAssertTrue(app.buttons["review.keep"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["reviewHint.dismiss"].exists, "the hint is shown only once")
    }
}

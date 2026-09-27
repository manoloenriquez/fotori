import XCTest

final class PhotoPilotUITests: XCTestCase {
    @MainActor
    func testLaunchShowsCameraTab() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Camera"].waitForExistence(timeout: 5))
    }
}

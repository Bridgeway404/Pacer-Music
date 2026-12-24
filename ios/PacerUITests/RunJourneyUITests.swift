import XCTest

final class RunJourneyUITests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    @MainActor
    func testStartRunPlaysMusicWithoutExtraTaps() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasOnboarded", "YES"]
        app.launch()
        shot(app, "01-idle")
        let start = app.buttons["Start Run"]
        for _ in 0..<4 where !start.isHittable { app.swipeUp() }
        start.tap()
        let playing = app.staticTexts["BPM NOW"]
        XCTAssertTrue(playing.waitForExistence(timeout: 25), "Music never started after Start Run")
        shot(app, "02-running")
    }
}

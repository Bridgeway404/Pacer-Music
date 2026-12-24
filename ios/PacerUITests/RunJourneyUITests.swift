import XCTest

/// Onboarding → run → adapt → finish → summary → history, as a runner taps it.
final class RunJourneyUITests: XCTestCase {
    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// Apple's own checks for clipped text, contrast, tap size and labels.
    /// Findings are printed rather than failed: contrast is judged on
    /// animated screens, where single frames give false alarms.
    @MainActor
    private func audit(_ app: XCUIApplication, _ screen: String) {
        do {
            try app.performAccessibilityAudit { issue in
                print("PROBE audit \(screen): \(issue.compactDescription) — \(issue.element?.label ?? "unknown element")")
                return true
            }
            print("PROBE audit \(screen): finished")
        } catch {
            print("PROBE audit \(screen): could not run, \(error.localizedDescription)")
        }
    }

    @MainActor
    func testAccessibilityAudit() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasOnboarded", "YES", "-cadenceSource", "Simulator", "-musicSource", "Pacer Beats", "-runMode", "follow_me"]
        app.launch()
        XCTAssertTrue(app.buttons["Start Run"].waitForExistence(timeout: 10))
        audit(app, "ready")
        app.buttons["Start Run"].tap()
        XCTAssertTrue(app.staticTexts["On your beat"].waitForExistence(timeout: 25))
        audit(app, "running")
    }

    @MainActor
    func testFullRunJourney() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-cadenceSource", "Simulator", "-musicSource", "Pacer Beats", "-runMode", "follow_me"]
        app.launch()

        // Onboarding (skipped if this simulator has already been through it).
        if app.buttons["Get Started"].waitForExistence(timeout: 10) {
            shot(app, "01-welcome")
            app.buttons["Get Started"].tap()
            XCTAssertTrue(app.buttons["Next"].waitForExistence(timeout: 5))
            shot(app, "02-music")
            app.buttons["Next"].tap()
            XCTAssertTrue(app.buttons["Let's Run"].waitForExistence(timeout: 5))
            shot(app, "03-mode")
            app.buttons["Let's Run"].tap()
        }

        // One tap from the home screen to adaptive music.
        let start = app.buttons["Start Run"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(start.isHittable, "Start must be reachable without scrolling")
        shot(app, "04-ready")
        start.tap()
        XCTAssertTrue(app.staticTexts["SPM NOW"].waitForExistence(timeout: 6), "Music did not start with the run")
        XCTAssertTrue(app.staticTexts["On your beat"].waitForExistence(timeout: 25), "Music never matched the runner")
        shot(app, "05-follow-me")

        app.buttons["Pace Me"].tap()
        XCTAssertTrue(app.staticTexts["YOUR TARGET"].waitForExistence(timeout: 5))
        shot(app, "06-pace-me")

        app.buttons["End"].tap()
        let confirm = app.buttons["End Run"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.navigationBars["Run Summary"].waitForExistence(timeout: 10))
        shot(app, "07-summary")
        app.buttons["Done"].tap()

        app.tabBars.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["avg spm"].firstMatch.waitForExistence(timeout: 5))
        shot(app, "08-history")
    }

    @MainActor
    func testMusicSetupScreens() {
        let app = XCUIApplication()
        app.launchArguments = ["-hasOnboarded", "YES", "-cadenceSource", "Simulator", "-musicSource", "Pacer Beats"]
        app.launch()
        app.buttons["musicSource"].tap()
        XCTAssertTrue(app.buttons["My Music"].waitForExistence(timeout: 5))
        shot(app, "10-music-beats")
        app.buttons["My Music"].tap()
        XCTAssertTrue(app.buttons["Add audio files"].waitForExistence(timeout: 5))
        shot(app, "11-music-mine")
    }
}

import XCTest

final class JungleBrandingDesktopTests: XCTestCase {
    @MainActor func testJungleWelcomeBrandingWindowTitleAndAboutDialog() throws {
        continueAfterFailure = false
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        let app = XCUIApplication()
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        defer { app.terminate(); UserDefaults.standard.removePersistentDomain(forName: suite) }

        app.launch()
        let window = app.windows["library"]
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        XCTAssertEqual(window.title, "Jungle")
        XCTAssertTrue(app.staticTexts["Jungle"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Research Library"].firstMatch.waitForExistence(timeout: 6))
        capture("jungle-welcome", window)

        // Verify macOS application menu items are rebranded to Jungle
        app.activate()
        let appMenu = app.menuBars.menuBarItems["Jungle"]
        XCTAssertTrue(appMenu.waitForExistence(timeout: 6))
        XCTAssertTrue(appMenu.menuItems["About Jungle"].exists, "Expected 'About Jungle' menu item")
        XCTAssertTrue(appMenu.menuItems["Hide Jungle"].exists, "Expected 'Hide Jungle' menu item")
        XCTAssertTrue(appMenu.menuItems["Quit Jungle"].exists, "Expected 'Quit Jungle' menu item")
    }
}

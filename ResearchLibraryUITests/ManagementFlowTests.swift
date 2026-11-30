import XCTest

final class ManagementFlowTests: XCTestCase {
    @MainActor func testBulkSelectionAndWindowRestoration() throws {
        continueAfterFailure = false
        let fm = FileManager.default
        let root = fm.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("RLManagement-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        let app = XCUIApplication()
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_DIRECTORY"] = root.path
        app.launch()
        defer { app.terminate(); UserDefaults.standard.removePersistentDomain(forName: suite); try? fm.removeItem(at: root) }
        app.buttons["Choose Library Folder…"].click()
        app.buttons["Choose Library"].click()
        let new = app.buttons["newReference"]
        XCTAssertTrue(new.waitForExistence(timeout: 8))
        let window = app.windows["library"]
        let drag = window.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0)).withOffset(CGVector(dx: 0, dy: 15))
        drag.click(forDuration: 0.2, thenDragTo: drag.withOffset(CGVector(dx: 25 - window.frame.minX, dy: 0)))
        for name in ["14001", "14002"] {
            new.click()
            let title = app.textFields["field-title"]
            XCTAssertTrue(title.waitForExistence(timeout: 8))
            title.click()
            title.typeText(name)
            if name == "14001" { capture("new-reference", app.windows["library"]) }
            app.buttons["saveMetadata"].click()
            XCTAssertTrue(app.staticTexts[name].firstMatch.waitForExistence(timeout: 8))
        }
        let rows = app.staticTexts.matching(identifier: "rowReadingState")
        XCTAssertEqual(rows.count, 2)
        capture("catalog-rows", window)
        rows.element(boundBy: 0).click()
        XCUIElement.perform(withKeyModifiers: .command) { rows.element(boundBy: 1).click() }
        app.typeKey(.delete, modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["0 materials"].waitForExistence(timeout: 8))
        app.staticTexts["Recently Deleted"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["2 materials"].waitForExistence(timeout: 8))
        rows.element(boundBy: 0).click()
        XCUIElement.perform(withKeyModifiers: .command) { rows.element(boundBy: 1).click() }
        app.typeKey("r", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.staticTexts["Recently Deleted is empty"].waitForExistence(timeout: 8))
        app.staticTexts["All Materials"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["2 materials"].waitForExistence(timeout: 8))

        let before = window.frame
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -3, dy: -3))
        corner.click(forDuration: 0.3, thenDragTo: corner.withOffset(CGVector(dx: -135, dy: -65)))
        let resized = window.frame
        XCTAssertLessThan(resized.width, before.width - 50)
        app.typeKey("s", modifierFlags: [.control, .command])
        let sidebar = app.staticTexts["Recently Deleted"].firstMatch
        let hidden = NSPredicate { _, _ in !sidebar.exists || !sidebar.isHittable }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hidden, object: nil)], timeout: 6), .completed)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["2 materials"].waitForExistence(timeout: 8))
        XCTAssertEqual(window.frame.width, resized.width, accuracy: 4)
        XCTAssertEqual(window.frame.height, resized.height, accuracy: 4)
        XCTAssertFalse(sidebar.exists && sidebar.isHittable)
    }
}

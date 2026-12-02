import XCTest

final class ImportFlowTests: XCTestCase {
    @MainActor
    func testImportReviewPreviewSearchDuplicateAndRelaunch() throws {
        continueAfterFailure = false
        let fm = FileManager.default
        let testFolder = fm.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("RLInterface-\(UUID())")
        let library = testFolder.appendingPathComponent("Library")
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "TrackingStudy", withExtension: "pdf"))
        let source = testFolder.appendingPathComponent("TrackingStudy.pdf")
        try fm.copyItem(at: fixture, to: source)
        let original = try Data(contentsOf: source)
        let originalDate = try source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let app = XCUIApplication()
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_DIRECTORY"] = library.path
        app.launch()
        defer {
            app.terminate()
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? fm.removeItem(at: testFolder)
        }
        let chooseLibrary = app.buttons["Choose Library Folder…"]
        XCTAssertTrue(chooseLibrary.waitForExistence(timeout: 8))
        capture("welcome", app.windows["library"])
        chooseLibrary.click()
        let selectFolder = app.buttons["Choose Library"]
        XCTAssertTrue(selectFolder.waitForExistence(timeout: 8))
        selectFolder.click()

        func choosePDF() {
            let importer = app.buttons["importPDF"]
            XCTAssertTrue(importer.waitForExistence(timeout: 10))
            importer.click()
            let filename = app.descendants(matching: .any).matching(NSPredicate(
                format: "value IN %@ OR label IN %@", ["TrackingStudy.pdf", "TrackingStudy"], ["TrackingStudy.pdf", "TrackingStudy"]
            )).firstMatch
            XCTAssertTrue(filename.waitForExistence(timeout: 8))
            filename.click()
            let review = app.buttons["Review PDF"]
            let enabled = NSPredicate(format: "exists == true AND enabled == true")
            let ready = XCTNSPredicateExpectation(predicate: enabled, object: review)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
            review.click()
        }
        choosePDF()
        let title = app.textFields["field-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertEqual(title.value as? String, "A synthetic tracking study")
        XCTAssertEqual(app.textFields["field-doi"].value as? String, "10.5555/rl.synthetic.001")
        XCTAssertEqual(app.textFields["field-arxiv"].value as? String, "2601.00001v2")
        capture("review", app.windows["library"])
        title.click()
        // A numeric revision remains literal with phonetic input methods enabled.
        title.typeKey(.rightArrow, modifierFlags: .command)
        title.typeText(" 2")
        XCTAssertEqual(title.value as? String, "A synthetic tracking study 2")
        app.buttons["saveMetadata"].click()
        let page = app.staticTexts["pageCounter"]
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        XCTAssertEqual(page.label.isEmpty ? page.value as? String : page.label, "Page 1 of 2")
        capture("reader", app.windows["library"])
        app.buttons["Next page"].click()
        XCTAssertTrue(app.staticTexts["Page 2 of 2"].waitForExistence(timeout: 5))
        app.buttons["Previous page"].click()
        app.buttons["Next page"].click()
        app.menuButtons["readingMenu"].click()
        app.menuItems["Reading"].click()
        let search = app.textFields["catalogSearch"]
        search.click()
        search.typeText("99999999")
        XCTAssertTrue(app.staticTexts["No matching materials"].waitForExistence(timeout: 5))
        app.buttons["Clear search"].click()
        search.click()
        search.typeText("5555")
        XCTAssertTrue(app.staticTexts["1 of 1 material"].waitForExistence(timeout: 5))
        choosePDF()
        XCTAssertTrue(app.staticTexts["This exact PDF is already in your library."].waitForExistence(timeout: 8))
        app.buttons["OK"].click()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["A synthetic tracking study 2"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Page 2 of 2"].waitForExistence(timeout: 5))
        let reading = app.staticTexts["rowReadingState"]
        XCTAssertTrue(reading.waitForExistence(timeout: 5))
        XCTAssertEqual(reading.label.isEmpty ? reading.value as? String : reading.label, "Reading")
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertEqual(try source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, originalDate)
        let managed = try fm.contentsOfDirectory(at: library.appendingPathComponent("PDFs"), includingPropertiesForKeys: nil)
        XCTAssertTrue(managed.isEmpty)
        XCTAssertTrue(app.descendants(matching: .any)["individualFilesHeading"].firstMatch.waitForExistence(timeout: 6))
        let row = app.staticTexts["A synthetic tracking study 2"].firstMatch
        app.staticTexts["rowReadingState"].rightClick()
        let context = app.windows["library"].menuItems
        XCTAssertTrue(context["Reveal PDF in Finder"].exists)
        XCTAssertTrue(context["Open PDF in Default App"].exists)
        context["Move to Recently Deleted"].click()
        app.staticTexts["Recently Deleted"].firstMatch.click()
        let restore = app.buttons["Restore to Library"]
        if !restore.waitForExistence(timeout: 2) { app.staticTexts["A synthetic tracking study 2"].firstMatch.click() }
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        capture("recently-deleted", app.windows["library"])
        restore.click()
        app.staticTexts["All Materials"].firstMatch.click()
        row.click()
        app.typeKey(.delete, modifierFlags: .command)
        app.staticTexts["Recently Deleted"].firstMatch.click()
        row.click()
        app.buttons["Delete Permanently…"].click()
        app.buttons["Delete Permanently"].click()
        XCTAssertTrue(app.staticTexts["Recently Deleted is empty"].waitForExistence(timeout: 5))
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: library.appendingPathComponent("PDFs").path).isEmpty)
    }
}

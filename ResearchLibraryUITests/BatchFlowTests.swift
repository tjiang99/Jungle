import XCTest

final class BatchFlowTests: XCTestCase {
    @MainActor func testMultipleSelectedFilesPreviewReviewQueueAndDiagnostics() throws {
        continueAfterFailure = false
        let fm = FileManager.default
        let parent = fm.temporaryDirectory.appendingPathComponent("RLBatchUI-\(UUID())")
        let library = parent.appendingPathComponent("Library", isDirectory: true)
        let nested = parent
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "TrackingStudy", withExtension: "pdf"))
        try fm.copyItem(at: fixture, to: nested.appendingPathComponent("a.pdf"))
        try Data("invalid".utf8).write(to: nested.appendingPathComponent("bad.pdf"))
        let app = XCUIApplication()
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_DIRECTORY"] = library.path
        app.launch()
        defer { app.terminate(); UserDefaults.standard.removePersistentDomain(forName: suite); try? fm.removeItem(at: parent) }
        let setup = app.buttons["Choose Library Folder…"]
        XCTAssertTrue(setup.waitForExistence(timeout: 8))
        setup.click()
        app.buttons["Choose Library"].click()
        let importer = app.buttons["importPDF"]
        XCTAssertTrue(importer.waitForExistence(timeout: 8))
        importer.click()
        let panel = app.dialogs["open-panel"]
        func row(_ names: [String]) -> XCUIElement {
            panel.descendants(matching: .any).matching(NSPredicate(format: "value IN %@ OR label IN %@", names, names)).firstMatch
        }
        let first = row(["a.pdf","a"]), other = row(["bad.pdf","bad"])
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        first.click()
        XCUIElement.perform(withKeyModifiers: .command) { other.click() }
        panel.buttons["Review PDF"].click()
        let start = app.buttons["startBatch"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH '2 PDFs found'")).firstMatch.exists)
        capture("directory-preview", app.windows["library"])
        start.click()
        let review = app.buttons["Review imported materials"]
        XCTAssertTrue(review.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH '1 imported · 1 failed · 0 exact'")).firstMatch.exists)
        capture("directory-results", app.windows["library"])
        app.buttons["Save Report…"].click()
        let saveReport = app.buttons["Save"]
        XCTAssertTrue(saveReport.waitForExistence(timeout: 8))
        saveReport.click()
        let report = library.appendingPathComponent("Exports/Import diagnostics.json")
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in FileManager.default.fileExists(atPath: report.path) }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        let counts = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: report)) as? [String: Any])
        XCTAssertEqual(counts["successful"] as? Int, 1)
        XCTAssertEqual(counts["exactDuplicates"] as? Int, 0)
        review.click()
        XCTAssertTrue(app.staticTexts["pageCounter"].waitForExistence(timeout: 8))
        app.buttons["editMetadata"].click()
        let confirm = app.buttons["Confirm All and Save"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        confirm.click()
        XCTAssertTrue(app.staticTexts["pageCounter"].waitForExistence(timeout:8))
        app.staticTexts["Needs review"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["0 materials"].waitForExistence(timeout: 8))
        app.descendants(matching: .any)["exportMenu"].firstMatch.click()
        app.windows["library"].toolbars.menuItems["Export Library Publications…"].click()
        let export = app.buttons["Save"]
        XCTAssertTrue(export.waitForExistence(timeout: 8))
        export.click()
        let file = library.appendingPathComponent("Exports/References.bib")
        let written = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in fm.fileExists(atPath: file.path) }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [written], timeout: 8), .completed,
                       "Files in synthetic export directory: \((try? fm.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)) ?? [])")
        let bib = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(bib.contains("A synthetic tracking study"))
        XCTAssertTrue(bib.contains("10.5555/rl.synthetic.001"))
    }
}

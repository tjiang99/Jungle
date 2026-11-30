import AppKit
import CoreText
import XCTest

final class AnalysisFlowTests: XCTestCase {
    @MainActor func testAnalysisNoteReviewAndExplicitVaultCreation() throws {
        try exerciseCover(draft:false)
    }
    @MainActor func testPlaceholderDraftTitleAndReviewQueue() throws {
        try exerciseCover(draft:true)
    }
    @MainActor private func exerciseCover(draft: Bool) throws {
        continueAfterFailure = false
        let expectedTitle = draft ? "Measurement of the calibration K⁰ → π⁰ in a synthetic sample" : "Synthetic detector note"
        let fm = FileManager.default
        let parent = fm.temporaryDirectory.appendingPathComponent("RLNoteUI-\(UUID())")
        let library = parent.appendingPathComponent("Library", isDirectory: true)
        let vault = parent.appendingPathComponent("Vault", isDirectory: true)
        for url in [library, vault] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        let existing = vault.appendingPathComponent("Original.md")
        try Data("Keep this note.".utf8).write(to: existing)
        var bounds = CGRect(x: 0, y: 0, width: 480, height: 640)
        let source = parent.appendingPathComponent("Note.pdf")
        let pdf = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &bounds, nil))
        pdf.beginPDFPage(nil)
        let lines = draft ? ["LHCb-ANA-20XX-YYY","Measurement of the calibration","K⁰ → π⁰","in a synthetic sample","Abstract","A fictional overview."] : ["LHCb-ANA-2026-012 v3", "Title: Synthetic detector note", "Summary", "A fictional overview."]
        for (i, line) in lines.enumerated() {
            let text = NSAttributedString(string: line, attributes: [.font: draft && (1...3).contains(i) ? NSFont.boldSystemFont(ofSize:22) : NSFont.systemFont(ofSize:15)])
            pdf.textPosition = CGPoint(x: 24, y: 560 - i * 28)
            CTLineDraw(CTLineCreateWithAttributedString(text), pdf)
        }
        pdf.endPDFPage()
        if draft {
            pdf.beginPDFPage(nil)
            pdf.textPosition = CGPoint(x:30,y:490)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string:"Solenoid calibration at cryogenic temperature",attributes:[.font:NSFont.systemFont(ofSize:18)])),pdf)
            pdf.endPDFPage()
        }
        pdf.closePDF()
        let app = XCUIApplication()
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_DIRECTORY"] = library.path
        app.launch()
        defer { app.terminate(); UserDefaults.standard.removePersistentDomain(forName: suite); try? fm.removeItem(at: parent) }
        app.buttons["Choose Library Folder…"].click()
        app.buttons["Choose Library"].click()
        let importer = app.buttons["importPDF"]
        XCTAssertTrue(importer.waitForExistence(timeout: 8))
        importer.click()
        func choose(_ names: [String], _ prompt: String) {
            let element = app.descendants(matching: .any).matching(NSPredicate(format: "value IN %@ OR label IN %@", names, names)).firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 8))
            element.click()
            app.buttons[prompt].click()
        }
        choose(["Note.pdf", "Note"], "Review PDF")
        let identifier = app.textFields["field-noteID"]
        XCTAssertTrue(identifier.waitForExistence(timeout: 8))
        XCTAssertEqual(identifier.value as? String, draft ? "LHCb-ANA-20XX-YYY" : "LHCb-ANA-2026-012")
        if !draft { XCTAssertEqual(app.textFields["field-revisionLabel"].value as? String, "v3") }
        XCTAssertFalse(app.textFields["field-doi"].exists)
        capture(draft ? "045-placeholder-title" : "analysis-review", app.windows["library"])
        app.buttons["saveMetadata"].click()
        XCTAssertTrue(app.staticTexts["pageCounter"].waitForExistence(timeout: 8))
        app.menuButtons["noteActions"].click()
        app.menuItems["Create Note from Template…"].click()
        choose(["Vault"], "Select Vault")
        let create = app.buttons["Create Note"]
        XCTAssertTrue(create.waitForExistence(timeout: 8))
        create.click()
        XCTAssertTrue(app.links[expectedTitle + ".md"].waitForExistence(timeout: 8))
        let note = try String(contentsOf: vault.appendingPathComponent(expectedTitle + ".md"), encoding: .utf8)
        XCTAssertTrue(note.contains(expectedTitle))
        XCTAssertTrue(note.contains("Managed PDF"))
        XCTAssertEqual(try Data(contentsOf: existing), Data("Keep this note.".utf8))
        if draft {
            app.buttons["fullTextSearch"].click()
            let query = app.textFields["fullTextQuery"]
            XCTAssertTrue(query.waitForExistence(timeout:6))
            query.typeText("solenoid calibration")
            let result = app.buttons["textHit-2"]
            XCTAssertTrue(result.waitForExistence(timeout:10))
            capture("050-page-search",app.windows["library"])
            result.click()
            let counter = app.staticTexts["pageCounter"]
            XCTAssertTrue(counter.waitForExistence(timeout:6))
            let onSecondPage = NSPredicate(format:"value == %@ OR label == %@","Page 2 of 2","Page 2 of 2")
            XCTAssertTrue(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:onSecondPage,object:counter)],timeout:8) == .completed)
            capture("050-page-reader",app.windows["library"])
            let queue = app.staticTexts["Needs review"].firstMatch
            XCTAssertTrue(queue.exists); queue.click()
            XCTAssertFalse(app.staticTexts[expectedTitle].firstMatch.exists)
        }
    }
}

import AppKit
import CoreText
import SQLite3
import XCTest

final class CitationWorkflowDesktopTests: XCTestCase {
    @MainActor private func saveScreenshot(_ name: String, element: XCUIElement) {
        capture(name, element)
    }

    @MainActor private func writeSyntheticPDF(to url: URL, lines: [String]) throws {
        var bounds = CGRect(x: 0, y: 0, width: 540, height: 680)
        let pdf = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &bounds, nil))
        pdf.beginPDFPage(nil)
        for (idx, line) in lines.enumerated() {
            let fontSize: CGFloat = idx == 0 ? 18 : 13
            let text = NSAttributedString(string: line, attributes: [.font: NSFont.systemFont(ofSize: fontSize)])
            pdf.textPosition = CGPoint(x: 32, y: 610 - idx * 24)
            CTLineDraw(CTLineCreateWithAttributedString(text), pdf)
        }
        pdf.endPDFPage()
        pdf.closePDF()
    }

    /// End-to-end desktop workflow (Section 11):
    /// 1. Import a public PDF with incomplete initial metadata (NO DOI, NO arXiv — title + author only)
    /// 2. Open Find Reference Online
    /// 3. Search, inspect candidates, select the correct match (or review verified match)
    /// 4. Obtain and save verified metadata + BibTeX
    /// 5. Copy BibTeX to clipboard and verify clipboard contents
    /// 6. Export bibliography (.bib) and verify file contents on disk
    /// 7. Quit and relaunch the application
    /// 8. Verify the exact same saved citation and metadata persist cleanly across relaunch!
    @MainActor func testEndToEndImportFindCopyExportAndRelaunchWorkflow() throws {
        guard ProcessInfo.processInfo.environment["RESEARCHLIBRARY_VERIFY_PUBLIC_CATALOG"] == "1" else {
            throw XCTSkip("Live public desktop citation workflow is opt-in.")
        }
        continueAfterFailure = false
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("RLGeminiDesktop-" + UUID().uuidString)
        let library = folder.appendingPathComponent("Library")
        try fm.createDirectory(at: library, withIntermediateDirectories: true)

        // 1. Create a PDF with ONLY title + author (NO DOI, NO arXiv!)
        let sourcePDF = folder.appendingPathComponent("GronauSumRule.pdf")
        try writeSyntheticPDF(to: sourcePDF, lines: [
            "A precise sum rule among four B -> K pi CP asymmetries",
            "By Michael Gronau",
            "Abstract",
            "Synthetic public test fixture with title and author only (no embedded DOI or arXiv identifier)."
        ])

        let app = XCUIApplication()
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_DIRECTORY"] = library.path
        app.launch()
        defer {
            app.terminate()
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? fm.removeItem(at: folder)
        }

        // Open disposable library
        app.buttons["Choose Library Folder…"].click()
        app.buttons["Choose Library"].click()
        let importer = app.buttons["importPDF"]
        XCTAssertTrue(importer.waitForExistence(timeout: 10))

        // Import PDF via native file panel
        importer.click()
        let names = ["GronauSumRule", "GronauSumRule.pdf"]
        let fileRow = app.descendants(matching: .any).matching(NSPredicate(format: "value IN %@ OR label IN %@", names, names)).firstMatch
        XCTAssertTrue(fileRow.waitForExistence(timeout: 10))
        fileRow.click()
        app.buttons["Review PDF"].click()
        let saveBtn = app.buttons["saveMetadata"]
        XCTAssertTrue(saveBtn.waitForExistence(timeout: 10))
        saveBtn.click()

        let window = app.windows["library"]
        XCTAssertTrue(app.buttons["findReferenceOnline"].waitForExistence(timeout: 10))

        // 2. Open Find Reference Online using incomplete initial metadata (title + author only)
        app.buttons["findReferenceOnline"].click()
        let queryField = app.textFields["referenceQuery"]
        XCTAssertTrue(queryField.waitForExistence(timeout: 8))
        let searchBtn = app.buttons["searchPublic"]
        XCTAssertTrue(searchBtn.waitForExistence(timeout: 5))
        searchBtn.click()

        // 3 & 4. Wait for verified review (or select top candidate if multiple), capture screenshot, and save
        let applyBtn = app.buttons["Apply Selected"]
        if !applyBtn.waitForExistence(timeout: 35) {
            let candidate = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'candidate-'")).firstMatch
            XCTAssertTrue(candidate.waitForExistence(timeout: 10))
            candidate.click()
            XCTAssertTrue(applyBtn.waitForExistence(timeout: 35))
        }
        saveScreenshot("gemini-02-review-apply", element: window)
        applyBtn.click()
        XCTAssertTrue(app.buttons["findReferenceOnline"].waitForExistence(timeout: 10))

        // Switch to Citation tab and verify Ready status + saved key
        let picker = app.descendants(matching: .any)["detailTab"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 8))
        picker.click()
        window.menuItems["Citation"].click()
        XCTAssertTrue(app.staticTexts["Gronau:2005kz"].firstMatch.waitForExistence(timeout: 8))
        saveScreenshot("gemini-03-citation-ready", element: window)

        // 5. Copy BibTeX to clipboard and verify contents!
        NSPasteboard.general.clearContents()
        let copyBtn = app.buttons["copyBibTeX"]
        XCTAssertTrue(copyBtn.waitForExistence(timeout: 5))
        copyBtn.click()
        let copiedExpectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let clip = NSPasteboard.general.string(forType: .string) ?? ""
            return clip.contains("Gronau:2005kz") && clip.contains("10.1016/j.physletb.2005.09.014")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [copiedExpectation], timeout: 8), .completed)

        // 6. Export bibliography (.bib) and verify file on disk
        app.buttons["Export BibTeX…"].click()
        let savePanelBtn = app.buttons["Save"]
        XCTAssertTrue(savePanelBtn.waitForExistence(timeout: 8))
        savePanelBtn.click()
        let exportedURL = library.appendingPathComponent("Exports/References.bib")
        let exportExpectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fm.fileExists(atPath: exportedURL.path)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [exportExpectation], timeout: 10), .completed)
        let exportedBib = try String(contentsOf: exportedURL, encoding: .utf8)
        XCTAssertTrue(exportedBib.contains("Gronau:2005kz"))
        XCTAssertTrue(exportedBib.contains("10.1016/j.physletb.2005.09.014"))

        // 7 & 8. Quit and relaunch application and verify saved citation & metadata persist!
        app.terminate()
        app.launchArguments = ["-libraryLocation", library.path]
        app.launch()
        XCTAssertTrue(app.buttons["findReferenceOnline"].waitForExistence(timeout: 12))
        let pickerAfter = app.descendants(matching: .any)["detailTab"].firstMatch
        XCTAssertTrue(pickerAfter.waitForExistence(timeout: 8))
        pickerAfter.click()
        app.windows["library"].menuItems["Citation"].click()
        XCTAssertTrue(app.staticTexts["Gronau:2005kz"].firstMatch.waitForExistence(timeout: 8))

        // Also verify SQLite database directly
        var db: OpaquePointer?, stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(library.appendingPathComponent("library.sqlite").path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt); sqlite3_close(db) }
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT metadata_json FROM materials", -1, &stmt, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(stmt), SQLITE_ROW)
        let jsonData = Data(String(cString: sqlite3_column_text(stmt, 0)).utf8)
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        let fields = try XCTUnwrap(obj["fields"] as? [String: String])
        XCTAssertEqual(fields["citationKey"], "Gronau:2005kz")
        XCTAssertEqual(fields["doi"], "10.1016/j.physletb.2005.09.014")
        XCTAssertEqual(fields["year"], "2005")
        XCTAssertTrue(fields["bibtex"]?.contains("Gronau:2005kz") == true)
    }

    /// Capture screenshots of Candidate Disambiguation (Book editions) and Batch Citation Sheet
    @MainActor func testBookEditionComparisonAndBatchCitationUI() throws {
        guard ProcessInfo.processInfo.environment["RESEARCHLIBRARY_VERIFY_PUBLIC_CATALOG"] == "1" else {
            throw XCTSkip("Live book edition and batch UI test is opt-in.")
        }
        continueAfterFailure = false
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RLGeminiBookBatch-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        let app = XCUIApplication()
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_DIRECTORY"] = root.path
        app.launch()
        defer {
            app.terminate()
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        app.buttons["Choose Library Folder…"].click()
        app.buttons["Choose Library"].click()
        XCTAssertTrue(app.buttons["importPDF"].waitForExistence(timeout: 10))
        app.terminate()

        // Seed 3 records: Particle Detectors (book, title+authors only), LHCb paper (title+collab), and an Analysis note
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("library.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        func seed(_ fields: [String: String], authors: [String] = []) throws {
            let meta: [String: Any] = ["fields": fields, "authors": authors, "tags": [], "collections": [], "origins": [:]]
            let json = String(decoding: try JSONSerialization.data(withJSONObject: meta), as: UTF8.self).replacingOccurrences(of: "'", with: "''")
            let sql = "INSERT INTO materials(id,metadata_json,reading,imported,modified,revision,verified) VALUES ('" + UUID().uuidString + "','" + json + "','Reading',1,1,1,1)"
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        }
        try seed(["title": "Particle Detectors", "type": "Book"], authors: ["Claus Grupen", "Boris Shwartz"])
        try seed(["title": "Test of lepton universality in beauty-quark decays", "collaboration": "LHCb Collaboration", "type": "Journal article"])
        try seed(["title": "Internal Run 3 Calibration Note", "noteID": "LHCb-ANA-2024-001", "type": "Analysis note"])

        app.launchArguments = ["-libraryLocation", root.path]
        app.launch()
        let window = app.windows["library"]
        XCTAssertTrue(app.buttons["findReferenceOnline"].waitForExistence(timeout: 12))

        // Select Particle Detectors row and search by title+authors (shows both 2008 and 2023 editions!)
        let bookRow = app.staticTexts["Particle Detectors"].firstMatch
        XCTAssertTrue(bookRow.waitForExistence(timeout: 8))
        bookRow.click()
        app.buttons["findReferenceOnline"].click()
        app.buttons["searchPublic"].click()
        let reissue = app.buttons["candidate-10.1017/9781009401531"]
        let original = app.buttons["candidate-10.1017/cbo9780511534966"]
        XCTAssertTrue(reissue.waitForExistence(timeout: 35))
        XCTAssertTrue(original.exists)
        saveScreenshot("gemini-01-find-reference-candidates", element: window)
        app.buttons["Close"].click()
        XCTAssertTrue(app.buttons["findReferenceOnline"].waitForExistence(timeout: 8))

        // Select all 3 records and open Batch Find References Online sheet
        let rows = app.staticTexts.matching(identifier: "rowReadingState")
        XCTAssertEqual(rows.count, 3)
        rows.element(boundBy: 0).click()
        XCUIElement.perform(withKeyModifiers: .command) {
            rows.element(boundBy: 1).click()
            rows.element(boundBy: 2).click()
        }
        let batchBtn = app.buttons["batchFindReferences"]
        XCTAssertTrue(batchBtn.waitForExistence(timeout: 8))
        batchBtn.click()
        XCTAssertTrue(app.staticTexts["Find references online (batch)"].waitForExistence(timeout: 8))
        saveScreenshot("gemini-04-batch-citation", element: window)
        app.buttons["Close"].click()
    }
}

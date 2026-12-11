import AppKit
import CoreText
import SQLite3
import XCTest

final class CitationWorkflowDesktopTests: XCTestCase {
    @MainActor func testApproveUnpublishedThesisAsIsAndReopenAfterRelaunch() throws {
        continueAfterFailure = false
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Jungle-LocalReview-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        let app = XCUIApplication()
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_SCRATCH_PARENT"] = root.path
        app.launchEnvironment["RESEARCHLIBRARY_TEST_BACKUP_HOME"] = root.path
        app.launchArguments = ["--temporary-library"]
        defer {
            app.terminate()
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? fm.removeItem(at: root)
        }
        app.launch()
        XCTAssertTrue(app.buttons["newReference"].waitForExistence(timeout: 12))
        app.terminate()
        let library = try XCTUnwrap(fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first {
            $0.lastPathComponent.hasPrefix("ResearchLibrary-Validation-")
        })
        let title = "Synthetic unpublished thesis"
        let id = UUID().uuidString
        let seed = """
            INSERT INTO materials (id, metadata_json, reading, imported, modified, revision, verified, deleted)
            VALUES ('\(id)', '{"fields":{"title":"\(title)","type":"Thesis"},"authors":["Ada Reader"],
              "tags":[],"collections":[],"origins":{},"pendingFields":["title"],"publicLookupAllowed":true,
              "providerEvidence":{"Last lookup status":"Needs review","Last lookup reason":"No reliable match"}}',
              'Unread',1000,1000,1,0,0)
            """
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(library.appendingPathComponent("library.sqlite").path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, seed, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        app.launchArguments = ["-libraryLocation", library.path]
        app.launch()
        let queue = app.descendants(matching: .any)["sidebarScope-Needs review"].firstMatch
        let row = app.descendants(matching: .any)["catalogList"].staticTexts[title].firstMatch
        XCTAssertTrue(queue.waitForExistence(timeout: 10))
        queue.click()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.click()
        app.buttons["citationStatusBadge"].firstMatch.click()
        let approve = app.buttons["approveAsIs"].firstMatch
        XCTAssertTrue(approve.waitForExistence(timeout: 6))
        approve.click()
        XCTAssertTrue(row.waitForNonExistence(timeout: 6))
        app.terminate()
        app.launch()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.click()
        app.buttons["citationStatusBadge"].firstMatch.click()
        let reopen = app.buttons["reopenReview"].firstMatch
        XCTAssertTrue(reopen.waitForExistence(timeout: 6))
        reopen.click()
        XCTAssertTrue(approve.waitForExistence(timeout: 6))
        queue.click()
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        row.rightClick()
        let menuAction = app.menuItems["Approve As Is"].firstMatch
        XCTAssertTrue(menuAction.waitForExistence(timeout: 5))
        menuAction.click()
        XCTAssertTrue(row.waitForNonExistence(timeout: 6))
    }

    @MainActor func testResolveCDSPublicNoteWithManualReportCitation() throws {
        continueAfterFailure = false
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Jungle-CDS-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        let app = XCUIApplication()
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_SCRATCH_PARENT"] = root.path
        app.launchEnvironment["RESEARCHLIBRARY_TEST_BACKUP_HOME"] = root.path
        app.launchArguments = ["--temporary-library"]
        defer {
            app.terminate()
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? fm.removeItem(at: root)
        }
        app.launch()
        let window = app.windows["library"]
        XCTAssertTrue(app.buttons["newReference"].waitForExistence(timeout: 12))
        app.buttons["newReference"].click()
        app.textFields["field-title"].click()
        app.textFields["field-title"].typeText("Synthetic photon separation")
        app.descendants(matching: .any)["editorMaterialTypePicker"].firstMatch.click()
        window.menuItems["LHCb public note"].firstMatch.click()
        app.descendants(matching: .any)["editorFields"].firstMatch.click()
        window.menuItems["Citation"].firstMatch.click()
        let editor = app.textViews["BibTeX"].firstMatch
        editor.click()
        editor.typeText("@article{Synthetic,title={Synthetic photon separation}}")
        app.buttons["saveMetadata"].click()
        let queue = app.descendants(matching: .any)["sidebarScope-Needs review"].firstMatch
        XCTAssertTrue(queue.waitForExistence(timeout: 8))
        queue.click()
        let row = app.descendants(matching: .any)["catalogList"].staticTexts["Synthetic photon separation"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.click()
        app.descendants(matching: .any)["detailTab"].firstMatch.click()
        window.menuItems["Citation"].firstMatch.click()
        app.buttons["Edit BibTeX…"].click()
        editor.click()
        editor.typeKey("a", modifierFlags: .command)
        editor.typeText("@techreport{Synthetic,title={Synthetic photon separation},author={Reader, A.},year={2025},institution={CERN},number={LHCb-PUB-2025-999},url={https://cds.cern.ch/record/12345}}")
        app.buttons["saveMetadata"].click()
        XCTAssertTrue(row.waitForNonExistence(timeout: 8))
        app.descendants(matching: .any)["sidebarScope-All Materials"].firstMatch.click()
        app.descendants(matching: .any)["filterRepository"].firstMatch.click()
        window.menuItems["CERN Document Server"].firstMatch.click()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
    }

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

    /// End-to-end v0.4.4 batch Authorize & Auto-Match + Side-by-Side Needs Review panel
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
        let internalRow = app.staticTexts["Internal Run 3 Calibration Note"].firstMatch
        XCTAssertTrue(internalRow.waitForExistence(timeout:12))
        internalRow.click()
        XCTAssertFalse(app.buttons["findReferenceOnline"].exists)
        let referenceRow = app.staticTexts["Particle Detectors"].firstMatch
        XCTAssertTrue(referenceRow.waitForExistence(timeout:8))
        referenceRow.click()
        XCTAssertTrue(app.buttons["findReferenceOnline"].waitForExistence(timeout: 12))

        // Open Batch Authorize & Auto-Match for current library view
        let autoBtn = app.buttons["scopeAutoMatch"]
        XCTAssertTrue(autoBtn.waitForExistence(timeout: 8))
        autoBtn.click()
        XCTAssertTrue(app.staticTexts["Authorize & auto-match public references"].waitForExistence(timeout: 8))
        // Initially unchecked for privacy — Start button disabled!
        let startBtn = app.buttons["startAutoMatchBatch"]
        XCTAssertTrue(startBtn.exists)
        XCTAssertFalse(startBtn.isEnabled)
        saveScreenshot("v044-01-batch-authorize-preflight", element: window)

        // Select All References (only the 2 Reference materials — Analysis note stays Not required!)
        app.buttons["selectAllReferences"].click()
        XCTAssertTrue(startBtn.isEnabled)
        startBtn.click()

        // Wait for live auto-matching to finish: Done button becomes enabled
        let doneBtn = app.buttons["doneAutoMatchBatch"]
        XCTAssertTrue(doneBtn.waitForExistence(timeout: 10))
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in doneBtn.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 75), .completed)
        saveScreenshot("v044-02-batch-automatch-results", element: window)
        doneBtn.click()

        // Verify Particle Detectors landed in Needs review with Side-by-Side Local PDF Evidence vs Proposed Online Candidates!
        let bookRow = app.staticTexts["Particle Detectors"].firstMatch
        XCTAssertTrue(bookRow.waitForExistence(timeout: 8))
        bookRow.click()
        let badge = app.buttons["citationStatusBadge"]
        XCTAssertTrue(badge.waitForExistence(timeout: 8))
        badge.click()
        XCTAssertTrue(app.staticTexts["sideBySideReviewHeader"].waitForExistence(timeout: 8))
        saveScreenshot("v044-03-side-by-side-needs-review", element: window)

        // Accept the 2023 reissue directly from the Side-by-Side Review Panel!
        let acceptReissue = app.buttons["acceptCandidate-10.1017/9781009401531"]
        XCTAssertTrue(acceptReissue.waitForExistence(timeout: 8))
        acceptReissue.click()
        XCTAssertTrue(app.staticTexts["Grupen_2023"].firstMatch.waitForExistence(timeout: 45))
        saveScreenshot("v044-04-accepted-verified-ready", element: window)
    }

    /// End-to-end v0.4.4 automatic matching upon single-PDF import + all-trashed recovery banner
    @MainActor func testImportAutoMatchAndAllTrashedRecoveryBanner() throws {
        guard ProcessInfo.processInfo.environment["RESEARCHLIBRARY_VERIFY_PUBLIC_CATALOG"] == "1" else {
            throw XCTSkip("Live import auto-match UI test is opt-in.")
        }
        continueAfterFailure = false
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("RLAutoImport-" + UUID().uuidString)
        let library = folder.appendingPathComponent("Library")
        try fm.createDirectory(at: library, withIntermediateDirectories: true)

        let sourcePDF = folder.appendingPathComponent("GronauAutoImport.pdf")
        try writeSyntheticPDF(to: sourcePDF, lines: [
            "A precise sum rule among four B -> K pi CP asymmetries",
            "By Michael Gronau",
            "Abstract",
            "Synthetic public fixture verifying automatic matching immediately after PDF import."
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

        app.buttons["Choose Library Folder…"].click()
        app.buttons["Choose Library"].click()
        let importer = app.buttons["importPDF"]
        XCTAssertTrue(importer.waitForExistence(timeout: 10))
        importer.click()
        let names = ["GronauAutoImport", "GronauAutoImport.pdf"]
        let fileRow = app.descendants(matching: .any).matching(NSPredicate(format: "value IN %@ OR label IN %@", names, names)).firstMatch
        XCTAssertTrue(fileRow.waitForExistence(timeout: 10))
        fileRow.click()
        app.buttons["Review PDF"].click()

        // Authorize public lookup & auto-match right in the import sheet!
        let autoToggle = app.checkBoxes["autoMatchAfterSave"]
        XCTAssertTrue(autoToggle.waitForExistence(timeout: 10))
        autoToggle.click()
        app.buttons["saveMetadata"].click()

        // Without opening Find Reference Online, background auto-matching resolves and persists Gronau:2005kz!
        let window = app.windows["library"]
        let badge = app.buttons["citationStatusBadge"]
        XCTAssertTrue(badge.waitForExistence(timeout: 10))
        badge.click()
        XCTAssertTrue(app.staticTexts["Gronau:2005kz"].firstMatch.waitForExistence(timeout: 45))
        saveScreenshot("v044-05-import-automatch-ready", element: window)

        // Move the single item to Recently Deleted -> verify recovery banner ("Open Recently Deleted") appears!
        app.typeKey(.delete, modifierFlags: .command)
        let openDeletedBtn = app.buttons["openRecentlyDeleted"]
        XCTAssertTrue(openDeletedBtn.waitForExistence(timeout: 10))
        saveScreenshot("v044-06-all-trashed-recovery-banner", element: window)
        openDeletedBtn.click()
        XCTAssertTrue(app.buttons["Restore to Library"].waitForExistence(timeout: 8))
    }
}

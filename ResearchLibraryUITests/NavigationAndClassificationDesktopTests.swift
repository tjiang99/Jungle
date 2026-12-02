import AppKit
import CoreText
import CryptoKit
import SQLite3
import XCTest

final class NavigationAndClassificationDesktopTests: XCTestCase {
    private func writeSyntheticPDF(to url: URL, lines: [String]) throws -> String {
        var box = CGRect(x: 0, y: 0, width: 540, height: 700)
        let pdf = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        pdf.beginPDFPage(nil)
        for (idx, line) in lines.enumerated() {
            let fontSize: CGFloat = idx == 0 ? 17 : 12
            let font = CTFontCreateWithName((idx == 0 ? "Helvetica-Bold" : "Helvetica") as CFString, fontSize, nil)
            let attr = NSAttributedString(string: line, attributes: [.font: font])
            pdf.textPosition = CGPoint(x: 36, y: 630 - CGFloat(idx * 24))
            CTLineDraw(CTLineCreateWithAttributedString(attr), pdf)
        }
        pdf.endPDFPage()
        pdf.closePDF()
        let bytes = try Data(contentsOf: url)
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    private func seedLibrary(at library: URL, in root: URL) throws {
        // Launch once transiently? No, initialize SQLite directly with v4 schema compatible with LibraryStore,
        // or better yet: let the app initialize the empty library first and then insert rows cleanly!
        let dbURL = library.appendingPathComponent("library.sqlite")
        let pdfsDir = library.appendingPathComponent("PDFs", isDirectory: true)
        try FileManager.default.createDirectory(at: pdfsDir, withIntermediateDirectories: true)

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        func exec(_ sql: String, _ params: [String?] = []) throws {
            var stmt: OpaquePointer?
            XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for (idx, val) in params.enumerated() {
                if let val {
                    sqlite3_bind_text(stmt, Int32(idx + 1), val, -1, transient)
                } else {
                    sqlite3_bind_null(stmt, Int32(idx + 1))
                }
            }
            XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
        }

        let now = Date().timeIntervalSince1970
        let specs: [(title: String, type: String, category: String, reading: String, collections: [String], tags: [String], authors: [String], year: String, noteID: String?, bibtex: String?, citationKey: String?, lookupAllowed: Bool?, pendingReview: Bool, pdfLines: [String], offset: Double)] = [
            (
                title: #"First observation of the decay $\Lambda_b^0 \to \eta_c(1S)pK^-$"#,
                type: "Journal article", category: "Publications", reading: "Finished",
                collections: ["CharmlessBdecay/Run3"], tags: ["amplitude", "charmonium"],
                authors: ["Aaij, R."], year: "2020", noteID: nil,
                bibtex: "@article{LHCb:2020kkc,\n  author = {Aaij, R. and others},\n  collaboration = {LHCb},\n  title = {First observation of the decay $\\Lambda_b^0 \\to \\eta_c(1S)pK^-$},\n  journal = {Phys. Rev. D},\n  volume = {102},\n  pages = {112012},\n  year = {2020}\n}",
                citationKey: "LHCb:2020kkc", lookupAllowed: true, pendingReview: false,
                pdfLines: ["PHYSICAL REVIEW D 102, 112012 (2020)", "First observation of the decay Lb -> etac(1S) p K-", "LHCb Collaboration", "Synthetic scientific reference fixture for Jungle v1.0.2."],
                offset: 5
            ),
            (
                title: #"Amplitude analysis of $B^+ \to K^+ \pi^+ \pi^-$ in Run 3"#,
                type: "Analysis note", category: "Analysis notes", reading: "Reading",
                collections: ["CharmlessBdecay/Run3"], tags: ["amplitude", "calibration"],
                authors: ["Researcher, A."], year: "2026", noteID: "LHCb-ANA-2026-014",
                bibtex: nil, citationKey: nil, lookupAllowed: false, pendingReview: false,
                pdfLines: ["LHCb-ANA-2026-014", "Amplitude analysis of B+ -> K+ pi+ pi- in Run 3", "Internal synthetic analysis note fixture."],
                offset: 4
            ),
            (
                title: "Legacy charmless branching fraction combination",
                type: "Preprint", category: "Publications", reading: "Unread",
                collections: ["CharmlessBdecay/Legacy"], tags: ["legacy"],
                authors: ["Gronau, M."], year: "2018", noteID: nil,
                bibtex: nil, citationKey: nil, lookupAllowed: true, pendingReview: true,
                pdfLines: ["Legacy charmless branching fraction combination", "M. Gronau", "Synthetic preprint fixture awaiting citation review."],
                offset: 3
            ),
            (
                title: "Electromagnetic calorimeter shower shape studies",
                type: "Unclassified", category: "Other research materials", reading: "Unread",
                collections: ["ECAL"], tags: ["calibration"],
                authors: ["Detector Group"], year: "2025", noteID: nil,
                bibtex: nil, citationKey: nil, lookupAllowed: false, pendingReview: false,
                pdfLines: ["Electromagnetic calorimeter shower shape studies", "Synthetic unclassified fixture for manual material type editing."],
                offset: 2
            ),
            (
                title: "Statistical methods for profile likelihood ratios",
                type: "Book", category: "Publications", reading: "Finished",
                collections: ["Statistics"], tags: ["statistics"],
                authors: ["Cowan, G."], year: "2022", noteID: nil,
                bibtex: "@book{Cowan:2022stat,\n  author = {Cowan, G.},\n  title = {Statistical methods for profile likelihood ratios},\n  year = {2022}\n}",
                citationKey: "Cowan:2022stat", lookupAllowed: true, pendingReview: false,
                pdfLines: ["Statistical methods for profile likelihood ratios", "G. Cowan", "Synthetic statistics monograph fixture."],
                offset: 1
            )
        ]

        for (index, spec) in specs.enumerated() {
            let tmpPDF = root.appendingPathComponent("seed-\(index).pdf")
            let hash = try writeSyntheticPDF(to: tmpPDF, lines: spec.pdfLines)
            let destPDF = pdfsDir.appendingPathComponent("\(hash).pdf")
            if !FileManager.default.fileExists(atPath: destPDF.path) {
                try FileManager.default.copyItem(at: tmpPDF, to: destPDF)
            }

            var fields: [String: String] = [
                "title": spec.title,
                "type": spec.type,
                "category": spec.category,
                "year": spec.year
            ]
            if let noteID = spec.noteID { fields["noteID"] = noteID }
            if let bibtex = spec.bibtex { fields["bibtex"] = bibtex }
            if let key = spec.citationKey { fields["citationKey"] = key }

            var payload: [String: Any] = [
                "fields": fields,
                "authors": spec.authors,
                "collections": spec.collections,
                "tags": spec.tags,
                "origins": ["title": "User entered"],
                "pendingFields": spec.type == "Unclassified" ? ["type"] : []
            ]
            if let allowed = spec.lookupAllowed {
                payload["publicLookupAllowed"] = allowed
            }
            if spec.pendingReview {
                payload["providerEvidence"] = [
                    "Last lookup status": "Needs review",
                    "Last lookup reason": "Multiple plausible candidates",
                    "Last lookup detail": "Compare candidates locally."
                ]
            }

            let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            let json = String(decoding: jsonData, as: UTF8.self)
            let stamp = String(now - spec.offset * 60)
            try exec(
                "INSERT INTO materials (id, metadata_json, reading, imported, modified, revision, verified, pdf_path, sha256, original_name, doi_key, arxiv_key, deleted) VALUES (?,?,?,?,?,1,1,?,?,?,NULL,NULL,0)",
                [UUID().uuidString, json, spec.reading, stamp, stamp, "PDFs/\(hash).pdf", hash, "seed-\(index).pdf"]
            )
        }
    }

    @MainActor func testSidebarHierarchyPersistenceContextualFilteringAndMaterialTypeEditing() throws {
        continueAfterFailure = false
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Jungle-v102-NavUI-" + UUID().uuidString)
        let library = root.appendingPathComponent("Library", isDirectory: true)
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        let suite = "org.researchlibrary.tests." + UUID().uuidString

        let app = XCUIApplication()
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_DIRECTORY"] = library.path
        app.launchEnvironment["RESEARCHLIBRARY_TEST_APPEARANCE"] = "Light"
        defer {
            app.terminate()
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? fm.removeItem(at: root)
        }

        // Keep the native temporary catalog within the UI runner's disposable container.
        app.launchEnvironment["RESEARCHLIBRARY_TEST_BACKUP_HOME"] = root.path
        app.launchEnvironment["RESEARCHLIBRARY_TEST_SCRATCH_PARENT"] = root.path
        app.launchArguments = ["--temporary-library"]
        app.launch()
        XCTAssertTrue(app.buttons["importPDF"].waitForExistence(timeout: 12))
        app.terminate()
        let scratch = try XCTUnwrap(fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first {
            $0.lastPathComponent.hasPrefix("ResearchLibrary-Validation-")
        })
        try fm.copyItem(at: scratch.appendingPathComponent("library.sqlite"), to: library.appendingPathComponent("library.sqlite"))

        try seedLibrary(at: library, in: root)

        // Step 2: Relaunch directly into the seeded library
        app.launchArguments = ["-libraryLocation", library.path]
        app.launch()
        let window = app.windows["library"]
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["sidebarScope-All Materials"].firstMatch.waitForExistence(timeout: 10))

        // Verify simplified sidebar structure & absence of redundant sidebar sections
        XCTAssertTrue(app.buttons["sidebarSection-section.library"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["sidebarSection-section.collections"].exists)
        XCTAssertFalse(app.buttons["sidebarSection-section.finder"].exists)
        XCTAssertTrue(app.buttons["sidebarSection-section.maintenance"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["sidebarScope-CharmlessBdecay"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Run3"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Legacy"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["ECAL"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["sidebarScope-Statistics"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Needs review"].firstMatch.exists)
        XCTAssertTrue(app.buttons["sidebarLibraryHealth"].exists)
        XCTAssertTrue(app.staticTexts["Recently Deleted"].firstMatch.exists)

        // Redundant standalone Workflow / Material types / Reading status / Tags sidebar sections must be gone
        XCTAssertFalse(app.staticTexts["Workflow"].exists)
        XCTAssertFalse(app.staticTexts["Analysis notes"].exists)
        XCTAssertFalse(app.staticTexts["Reference materials"].exists)
        XCTAssertFalse(app.staticTexts["Material types"].exists)
        XCTAssertFalse(app.staticTexts["Reading status"].exists)
        XCTAssertFalse(app.staticTexts["Tags"].exists)

        // Capture clean light-mode main window screenshot with the reorganized sidebar & contextual filter bar
        XCTAssertTrue(app.staticTexts["pageCounter"].waitForExistence(timeout: 8))
        capture("v102-main-light", window)

        // Verify Maintenance -> Library health opens the Library Health sheet
        app.buttons["sidebarLibraryHealth"].click()
        XCTAssertTrue(app.staticTexts["Library Health"].firstMatch.waitForExistence(timeout: 6))
        app.buttons["Done"].firstMatch.click()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        let desktopTitle = "Electromagnetic calorimeter shower shape studies"
        let dragRow = app.descendants(matching: .any)["catalogList"].staticTexts[desktopTitle].firstMatch
        dragRow.click(forDuration: 0.4, thenDragTo: app.descendants(matching: .any)["sidebarScope-Statistics"].firstMatch)
        app.descendants(matching: .any)["sidebarScope-Statistics"].firstMatch.click()
        XCTAssertTrue(dragRow.waitForExistence(timeout: 8))
        app.descendants(matching: .any)["sidebarScope-All Materials"].firstMatch.click()
        let classify = app.outlines.firstMatch.descendants(matching: .outlineRow).containing(.any, identifier: "Drop to classify").firstMatch
        classify.disclosureTriangles.firstMatch.click()
        dragRow.click(forDuration: 0.4, thenDragTo: app.staticTexts["dropType-Book chapter"], withVelocity: .slow, thenHoldForDuration: 0.5)
        dragRow.click()
        let typeResult = app.descendants(matching: .any)["catalogList"].staticTexts["Book chapter"].firstMatch
        XCTAssertTrue(typeResult.waitForExistence(timeout: 8), app.descendants(matching: .any)["catalogList"].debugDescription)
        classify.disclosureTriangles.firstMatch.click()

        // Step 3: Collapse sidebar sections, relaunch, and verify persistence!
        app.buttons["sidebarSection-section.maintenance"].click()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertFalse(app.staticTexts["Needs review"].firstMatch.exists, "Collapsing Maintenance should hide Needs review")

        app.buttons["sidebarSection-section.collections"].click()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertFalse(app.staticTexts["ECAL"].firstMatch.exists, "Collapsing Collections should hide collection rows")

        // Terminate & relaunch to confirm sidebar expansion state persists across launches
        app.terminate()
        app.launch()
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["sidebarSection-section.maintenance"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Needs review"].firstMatch.exists, "Collapsed Maintenance must persist across relaunch")
        XCTAssertFalse(app.staticTexts["ECAL"].firstMatch.exists, "Collapsed Collections must persist across relaunch")

        // Expand both sections back
        app.buttons["sidebarSection-section.collections"].click()
        app.buttons["sidebarSection-section.maintenance"].click()
        XCTAssertTrue(app.descendants(matching: .any)["sidebarScope-CharmlessBdecay"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Needs review"].firstMatch.waitForExistence(timeout: 6))

        // Step 4: Contextual filtering inside a selected collection
        app.descendants(matching: .any)["sidebarScope-CharmlessBdecay"].firstMatch.click()
        let countLabel = app.staticTexts["catalogCount"]
        XCTAssertTrue(countLabel.waitForExistence(timeout: 6))
        let threeInScope = NSPredicate(format: "value == %@ OR label == %@", "3 materials", "3 materials")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: threeInScope, object: countLabel)], timeout: 6), .completed)

        // Filter by Material type = Analysis note
        app.menuButtons["filterType"].click()
        app.menuItems["Analysis note (1)"].firstMatch.click()
        let oneOfThree = NSPredicate(format: "value == %@ OR label == %@", "1 of 3 materials", "1 of 3 materials")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: oneOfThree, object: countLabel)], timeout: 6), .completed)

        // Combine with Reading status = Reading
        app.menuButtons["filterReading"].click()
        app.menuItems["Reading (1)"].firstMatch.click()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: oneOfThree, object: countLabel)], timeout: 6), .completed)
        capture("v102-collection-filtered", window)

        // Reset filters and verify full collection restores cleanly
        let resetBtn = app.buttons["resetFilters"]
        XCTAssertTrue(resetBtn.waitForExistence(timeout: 5))
        resetBtn.click()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: threeInScope, object: countLabel)], timeout: 6), .completed)

        // Step 5: Direct Material Type editing (header menu + custom type + Analysis note -> leaves Needs review)
        app.descendants(matching: .any)["sidebarScope-All Materials"].firstMatch.click()
        let fiveTotal = NSPredicate(format: "value == %@ OR label == %@", "5 materials", "5 materials")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: fiveTotal, object: countLabel)], timeout: 6), .completed)

        // Select the Unclassified record in ECAL and change its Material Type to Journal article via header menu
        app.staticTexts["Electromagnetic calorimeter shower shape studies"].firstMatch.click()
        let typeMenu = app.menuButtons["materialTypeMenu"]
        XCTAssertTrue(typeMenu.waitForExistence(timeout: 6))
        typeMenu.click()
        window.menuItems["Journal article"].firstMatch.click()
        let nowJournal = NSPredicate(format: "label CONTAINS %@ OR title CONTAINS %@", "Journal article", "Journal article")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: nowJournal, object: typeMenu)], timeout: 6), .completed)

        // Open MetadataEditor and confirm redundant Workflow picker is removed while Material type picker exists
        app.buttons["editMetadata"].click()
        XCTAssertTrue(app.popUpButtons["editorMaterialTypePicker"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.popUpButtons["Workflow"].exists, "Redundant Workflow picker must be removed from MetadataEditor")
        app.buttons["Cancel"].firstMatch.click()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))

        // Assign a custom material type via header menu -> Custom Material Type…
        typeMenu.click()
        window.menuItems["Custom Material Type…"].firstMatch.click()
        let customField = app.textFields["customMaterialTypeField"]
        XCTAssertTrue(customField.waitForExistence(timeout: 6))
        customField.click()
        customField.typeText("Detector memo")
        app.buttons["applyCustomMaterialType"].click()
        let nowCustom = NSPredicate(format: "label CONTAINS %@ OR title CONTAINS %@", "Detector memo", "Detector memo")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: nowCustom, object: typeMenu)], timeout: 6), .completed)

        // A reclassified note must leave review even if other seeded citations need attention.
        app.descendants(matching: .any)["sidebarScope-Needs review"].firstMatch.click()
        let reviewTitle = "Legacy charmless branching fraction combination"
        let reviewRow = app.descendants(matching: .any)["catalogList"].staticTexts[reviewTitle].firstMatch
        XCTAssertTrue(reviewRow.waitForExistence(timeout: 6))
        let countString = (countLabel.value as? String) ?? countLabel.label
        let previousCount = try XCTUnwrap(Int(countString.split(separator: " ").first.map(String.init) ?? ""))
        XCTAssertGreaterThan(previousCount, 0)
        reviewRow.click()
        typeMenu.click()
        window.menuItems["Analysis note"].firstMatch.click()
        let expected = previousCount == 2 ? "1 material" : String(previousCount - 1) + " materials"
        let reduced = NSPredicate(format: "value == %@ OR label == %@", expected, expected)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: reduced, object: countLabel)], timeout: 8), .completed, countLabel.debugDescription)
        XCTAssertFalse(reviewRow.exists)

        // Capture About Jungle dialog showing the new Book Foliage icon
        app.descendants(matching: .any)["sidebarScope-All Materials"].firstMatch.click()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        if ProcessInfo.processInfo.environment["RESEARCHLIBRARY_VISUAL_DIRECTORY"] != nil {
            app.activate()
            app.menuBars.menuBarItems["Jungle"].click()
            app.menuItems["About Jungle"].firstMatch.click()
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))
            capture("v102-about-and-main", window)
            app.typeKey("w", modifierFlags: .command)
        }

        // Capture Dark Mode main view for usability & contrast audit
        app.terminate()
        app.launchEnvironment["RESEARCHLIBRARY_TEST_APPEARANCE"] = "Dark"
        app.launchArguments = ["-libraryLocation", library.path]
        app.launch()
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["sidebarScope-CharmlessBdecay"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["pageCounter"].waitForExistence(timeout: 8))
        capture("v102-main-dark", window)
        let branch = app.descendants(matching: .any)["sidebarScope-CharmlessBdecay"].firstMatch
        branch.rightClick()
        XCTAssertTrue(app.menuItems["Sync Now"].firstMatch.exists)
        app.menuItems["Remove Folder from Jungle"].firstMatch.click()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: branch)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 8), .completed)
        XCTAssertTrue(app.descendants(matching: .any)["sidebarScope-Statistics"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts[reviewTitle].firstMatch.exists)
    }
}

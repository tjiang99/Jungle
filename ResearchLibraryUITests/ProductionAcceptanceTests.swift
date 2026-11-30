import AppKit
import CryptoKit
import SQLite3
import XCTest

final class ProductionAcceptanceTests: XCTestCase {
    @MainActor func testRememberedTemporaryLibraryRequiresExplicitReopening() throws {
        continueAfterFailure = false
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("RL-Explicit-" + UUID().uuidString)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        let app = XCUIApplication()
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_DIRECTORY"] = folder.path
        defer { app.terminate(); UserDefaults.standard.removePersistentDomain(forName:suite); try? fm.removeItem(at:folder) }
        app.launch()
        app.buttons["Choose Library Folder…"].click()
        app.buttons["Choose Library"].click()
        XCTAssertTrue(app.buttons["Save as Permanent Library"].firstMatch.waitForExistence(timeout:10))
        app.terminate()
        app.launch()
        let message = app.staticTexts.matching(NSPredicate(format:"value CONTAINS %@ OR label CONTAINS %@","reopen the temporary copy explicitly","reopen the temporary copy explicitly")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["importPDF"].exists)
        XCTAssertTrue(fm.fileExists(atPath:folder.appendingPathComponent("library.sqlite").path))
    }

    @MainActor func testPublicPrintedPaperToVerifiedMathematicalCitation() throws {
        let env = ProcessInfo.processInfo.environment
        guard let source = env["RL_PUBLIC_PRD_PDF"], env["RESEARCHLIBRARY_VERIFY_PUBLIC_CATALOG"] == "1" else {
            throw XCTSkip("Set a path to public arXiv:2007.11292v2 and enable public lookup.")
        }
        let bytes = try Data(contentsOf:URL(fileURLWithPath:source))
        let hash = SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined()
        XCTAssertEqual(hash,"9aeee33695fd5b844b9ee20e3143a428b91fa6043a0c71631521c539efba7b72")
        guard hash == "9aeee33695fd5b844b9ee20e3143a428b91fa6043a0c71631521c539efba7b72" else { return }
        continueAfterFailure = false
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("RL-PRD-" + UUID().uuidString)
        let library = folder.appendingPathComponent("Library")
        try fm.createDirectory(at:library,withIntermediateDirectories:true)
        try bytes.write(to:folder.appendingPathComponent("Public PRD.pdf"))
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        let app = XCUIApplication()
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_DIRECTORY"] = library.path
        defer { app.terminate(); UserDefaults.standard.removePersistentDomain(forName:suite); try? fm.removeItem(at:folder) }
        app.launch()
        app.buttons["Choose Library Folder…"].click()
        app.buttons["Choose Library"].click()
        let importer = app.buttons["importPDF"]
        XCTAssertTrue(importer.waitForExistence(timeout:10))
        importer.click()
        let names = ["Public PRD.pdf","Public PRD"]
        let row = app.descendants(matching:.any).matching(NSPredicate(format:"value IN %@ OR label IN %@",names,names)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:8))
        row.click()
        app.buttons["Review PDF"].click()
        let title = app.textFields["field-title"]
        XCTAssertTrue(title.waitForExistence(timeout:15))
        XCTAssertEqual(title.value as? String,"First observation of the decay Λ_{b}⁰ → η_{c}(1S)pK⁻")
        let toggle = app.checkBoxes["autoMatchAfterSave"]
        XCTAssertTrue(toggle.exists)
        toggle.click()
        app.buttons["saveMetadata"].click()
        let badge = app.buttons["citationStatusBadge"]
        XCTAssertTrue(badge.waitForExistence(timeout:12))
        badge.click()
        XCTAssertTrue(app.staticTexts["LHCb:2020kkc"].firstMatch.waitForExistence(timeout:50))
        app.buttons["Export BibTeX…"].click()
        let save = app.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout:8))
        save.click()
        let bib = library.appendingPathComponent("Exports/References.bib")
        let exported = XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in fm.fileExists(atPath:bib.path) },object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[exported],timeout:10),.completed)
        let entry = try String(contentsOf:bib,encoding:.utf8)
        XCTAssertTrue(entry.contains("LHCb:2020kkc"))
        XCTAssertTrue(entry.lowercased().contains("10.1103/physrevd.102.112012"))
        XCTAssertTrue(entry.contains(#"\Lambda"#) && entry.contains(#"\eta"#))
        let picker = app.descendants(matching:.any)["detailTab"].firstMatch
        picker.click()
        app.windows["library"].menuItems["Abstract"].click()
        let preview = app.webViews.firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout:10))
        let prose = preview.descendants(matching:.any).matching(NSPredicate(
            format:"value CONTAINS[c] %@ OR label CONTAINS[c] %@", "integrated luminosity", "integrated luminosity"
        )).firstMatch
        XCTAssertTrue(prose.waitForExistence(timeout:12), "The public abstract should finish rendering before capture.")
        var db: OpaquePointer?, statement: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(library.appendingPathComponent("library.sqlite").path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_finalize(statement); sqlite3_close(db) }
        let query = "SELECT json_extract(metadata_json, '$.fields.abstract') FROM materials WHERE deleted=0"
        XCTAssertEqual(sqlite3_prepare_v2(db, query, -1, &statement, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        let stored = String(cString:try XCTUnwrap(sqlite3_column_text(statement, 0)))
        XCTAssertTrue(stored.contains(#"\Lambda"#) && stored.contains(#"\eta"#), "The displayed abstract must retain provider math markup.")
        XCTAssertFalse(stored.contains("Full author list") || stored.contains("Published in Phys."))
        capture("v1-public-paper-abstract",app.windows["library"])
    }
}

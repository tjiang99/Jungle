import AppKit
import CryptoKit
import SQLite3
import XCTest
import NaturalLanguage

final class RepairFlowTests: XCTestCase {
    @MainActor func testExistingManagedRecordRepairAndConnectionReport() throws {
        continueAfterFailure = false
        let fm = FileManager.default
        let library = fm.temporaryDirectory.appendingPathComponent("RL041-Desktop-" + UUID().uuidString)
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        let app = XCUIApplication()
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_DIRECTORY"] = library.path
        app.launch()
        defer { app.terminate(); UserDefaults.standard.removePersistentDomain(forName: suite); try? fm.removeItem(at: library) }
        app.buttons["Choose Library Folder…"].click()
        app.buttons["Choose Library"].click()
        XCTAssertTrue(app.buttons["importPDF"].waitForExistence(timeout: 8))
        app.terminate()
        let publicPDF = ProcessInfo.processInfo.environment["RESEARCHLIBRARY_PUBLIC_FIXTURES"].map { URL(fileURLWithPath: $0).appendingPathComponent("rl041-gronau.pdf") }
        let synthetic = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "TrackingStudy", withExtension: "pdf"))
        let source = publicPDF.flatMap { fm.isReadableFile(atPath: $0.path) ? $0 : nil } ?? synthetic
        let expected = source == synthetic ? "A synthetic tracking study" : "A precise sum rule among four B → Kπ CP asymmetries"
        let bytes = try Data(contentsOf: source)
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        try bytes.write(to: library.appendingPathComponent("PDFs/" + hash + ".pdf"))
        let id = UUID().uuidString
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(library.appendingPathComponent("library.sqlite").path, &db), SQLITE_OK)
        let insert = """
        INSERT INTO materials(id,metadata_json,reading,imported,modified,revision,verified,pdf_path,sha256,original_name)
        VALUES ('\(id)','{"fields":{"title":"SLAC-PUB-11380"},"authors":[],"tags":[],"collections":[],"origins":{"title":"First-page suggestion"},"pendingFields":["title"]}','Reading',1,1,3,0,'PDFs/\(hash).pdf','\(hash)','Pilot publication.pdf');
        """
        XCTAssertEqual(sqlite3_exec(db, insert, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        app.launchArguments = ["-libraryLocation", library.path]
        app.launch()
        XCTAssertTrue(app.staticTexts["pageCounter"].waitForExistence(timeout: 12))
        app.descendants(matching: .any)["detailTab"].firstMatch.click()
        app.windows["library"].menuItems["Metadata"].click()
        let repairMenu = app.menuButtons["repairActions"]
        XCTAssertTrue(repairMenu.waitForExistence(timeout: 5))
        repairMenu.click()
        app.windows["library"].menuItems["Re-extract Metadata…"].firstMatch.click()
        let apply = app.buttons["Apply Selected Changes"]
        let titleChange = app.descendants(matching: .any)["repairField-title"].firstMatch
        XCTAssertTrue(titleChange.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(apply.isEnabled)
        capture("041-repair-preview", app.windows["library"])
        apply.click()
        XCTAssertTrue(app.staticTexts[expected].firstMatch.waitForExistence(timeout: 10))
        capture("041-repaired-title", app.windows["library"])
        if NLTagger.availableTagSchemes(for:.word,language:.english).contains(.nameType) {
            repairMenu.click()
            app.windows["library"].menuItems["Identify and Repair Locally…"].firstMatch.click()
            let check = app.buttons["Check Author Lines"]
            let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == true AND enabled == true"),object:check)
            XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:12),.completed)
            check.click()
            let evidence = app.staticTexts.matching(NSPredicate(format:"value BEGINSWITH %@ OR label BEGINSWITH %@","Checked author lines on 1 readable cover.","Checked author lines on 1 readable cover.")).firstMatch
            XCTAssertTrue(evidence.waitForExistence(timeout:10))
            XCTAssertTrue(app.staticTexts[expected].firstMatch.exists)
            capture("100-local-name-review",app.windows["library"])
            app.buttons["Done"].click()
        }
        let finder = app.menuButtons["finderDirectories"]
        finder.click()
        app.windows["library"].menuItems["Library Health…"].firstMatch.click()
        app.buttons["Test Obsidian Connection"].click()
        XCTAssertTrue(app.buttons["Copy Diagnostic Report"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "value CONTAINS '1 managed PDFs'")).firstMatch.exists)
        capture("041-connection", app.windows["library"])
        app.buttons["Done"].click()
        if source != synthetic && ProcessInfo.processInfo.environment["RESEARCHLIBRARY_VERIFY_PUBLIC_CATALOG"] == "1" {
            app.descendants(matching: .any)["detailTab"].firstMatch.click()
            app.windows["library"].menuItems["Citation"].click()
            app.buttons["findReferenceOnline"].click()
            app.buttons["Look Up Identifier"].click()
            let applyBib = app.buttons["Apply Selected"]
            XCTAssertTrue(applyBib.waitForExistence(timeout: 30))
            applyBib.click()
            XCTAssertTrue(app.staticTexts["Gronau:2005kz"].firstMatch.waitForExistence(timeout: 10))
            capture("041-provider-citation", app.windows["library"])
            app.descendants(matching: .any)["detailTab"].firstMatch.click()
            app.windows["library"].menuItems["Metadata"].click()
            app.buttons["fetchMetadata"].click()
            app.buttons["Look Up Identifier"].click()
            XCTAssertTrue(applyBib.waitForExistence(timeout: 30))
            applyBib.click()
            XCTAssertTrue(app.staticTexts["Journal article"].firstMatch.waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts[expected].firstMatch.exists)
            capture("041-published-record", app.windows["library"])
        }
    }
}

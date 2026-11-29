import SQLite3
import XCTest

final class UpgradeFlowTests: XCTestCase {
    @MainActor func testRememberedV2LibraryRequiresConsentAndRetainsRecord() throws {
        continueAfterFailure = false
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("RL-v2-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("library.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        let schema = """
            CREATE TABLE materials (id TEXT PRIMARY KEY, metadata_json TEXT NOT NULL, reading TEXT,
              imported REAL, modified REAL, revision INTEGER, verified INTEGER, pdf_path TEXT,
              sha256 TEXT UNIQUE, original_name TEXT, doi_key TEXT, arxiv_key TEXT);
            CREATE INDEX materials_doi ON materials(doi_key);
            CREATE INDEX materials_arxiv ON materials(arxiv_key);
            INSERT INTO materials VALUES ('\(UUID().uuidString)',
              '{"fields":{"title":"Preserved legacy reference"},"authors":[],"tags":[],"collections":["Archive"],"origins":{}}',
              'Reading',123,456,7,1,NULL,NULL,NULL,NULL,NULL);
            PRAGMA application_id=1380731202;
            PRAGMA user_version=2;
            """
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let app = XCUIApplication()
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_DIRECTORY"] = root.path
        app.launchArguments = ["-libraryLocation", root.path]
        app.launch()
        defer { app.terminate(); UserDefaults.standard.removePersistentDomain(forName: suite); try? fm.removeItem(at: root) }
        let approve = app.buttons["Back Up and Upgrade"]
        XCTAssertTrue(approve.waitForExistence(timeout: 8))
        capture("upgrade", app.windows["library"])
        app.buttons["Cancel"].click()
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("Backups").path))
        app.buttons["Choose Library Folder…"].click()
        app.buttons["Choose Library"].click()
        XCTAssertTrue(approve.waitForExistence(timeout: 8))
        approve.click()
        XCTAssertTrue(app.staticTexts["Preserved legacy reference"].firstMatch.waitForExistence(timeout: 8))
        let backups = try fm.contentsOfDirectory(atPath: root.appendingPathComponent("Backups").path)
        XCTAssertEqual(backups.filter { $0.hasPrefix("before-v4-from-v2") }.count, 1)
    }
}

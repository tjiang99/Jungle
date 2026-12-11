import AppKit
import SQLite3
import XCTest

final class FinderWorkflowTests: XCTestCase {
    @MainActor func testSlideFolderOpensWithoutMetadataOrCitationReview() throws {
        continueAfterFailure = false
        let fm = FileManager.default
        let parent = fm.temporaryDirectory.appendingPathComponent("JungleSlideUI-" + UUID().uuidString)
        let slides = parent.appendingPathComponent("Slides")
        try fm.createDirectory(at: slides, withIntermediateDirectories: true)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "TrackingStudy", withExtension: "pdf"))
        try fm.copyItem(at: fixture, to: slides.appendingPathComponent("demo.pdf"))
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        let app = XCUIApplication()
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_SCRATCH_PARENT"] = parent.path
        app.launchEnvironment["RESEARCHLIBRARY_TEST_BACKUP_HOME"] = parent.path
        app.launchArguments = ["--temporary-library"]
        defer {
            app.terminate()
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? fm.removeItem(at: parent)
        }
        app.launch()
        let window = app.windows["library"]
        let menu = app.menuButtons["finderDirectories"]
        XCTAssertTrue(menu.waitForExistence(timeout: 12))
        menu.click()
        window.menuItems["Add Folder…"].click()
        let panel = app.dialogs["open-panel"]
        let target = panel.descendants(matching: .any).matching(NSPredicate(format: "value == 'Slides' OR label == 'Slides'")).firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        target.click()
        panel.buttons["Add Folder"].click()
        let row = app.descendants(matching: .any)["catalogList"].staticTexts["Slides"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 12))
        row.click()
        XCTAssertTrue(app.buttons["editMetadata"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["citationStatusBadge"].exists)
        XCTAssertFalse(app.buttons["findReferenceOnline"].exists)
        app.descendants(matching: .any)["detailTab"].firstMatch.click()
        XCTAssertFalse(window.menuItems["Citation"].exists)
        XCTAssertFalse(window.menuItems["Abstract"].exists)
        window.menuItems["Metadata"].click()
        app.buttons["editMetadata"].click()
        XCTAssertTrue(app.textFields["field-title"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.textViews["Authors / speakers"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Confirm All and Save"].exists)
        XCTAssertFalse(app.checkBoxes["autoMatchAfterSave"].exists)
        app.buttons["Cancel"].click()
    }

    @MainActor func testFinderIndexHealthMirroredNoteAndRelaunch() throws {
        continueAfterFailure = false
        let fm = FileManager.default
        let parent = fm.urls(for:.applicationSupportDirectory, in:.userDomainMask)[0]
            .appendingPathComponent("RL04-Desktop-" + UUID().uuidString)
        let library = parent.appendingPathComponent("Catalog")
        let finder = parent.appendingPathComponent("Finder Materials")
        let nested = finder.appendingPathComponent("α & β")
        let vault = parent.appendingPathComponent("Synthetic Vault")
        let notes = vault.appendingPathComponent("Research")
        for dir in [library, nested, notes] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let pdf = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "TrackingStudy", withExtension: "pdf"))
        try fm.copyItem(at: pdf, to: nested.appendingPathComponent("α # study.pdf"))
        let title = "A synthetic tracking study"
        let app = XCUIApplication()
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_DIRECTORY"] = library.path
        app.launch()
        defer {
            app.terminate()
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? fm.removeItem(at: parent)
        }
        app.buttons["Choose Library Folder…"].click()
        app.buttons["Choose Library"].click()
        let menu = app.menuButtons["finderDirectories"]
        func command(_ name: String) {
            XCTAssertTrue(menu.waitForExistence(timeout: 8))
            menu.click()
            app.windows["library"].menuItems[name].click()
        }
        func choose(_ name: String, _ prompt: String) {
            let element = app.descendants(matching: .any).matching(
                NSPredicate(format: "value == %@ OR label == %@", name, name)
            ).firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 8))
            element.click()
            app.dialogs["open-panel"].buttons[prompt].click()
        }
        command("Add Folder…")
        choose("Finder Materials", "Add Folder")
        let row = app.staticTexts[title].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 12))
        capture("finder-index", app.windows["library"])
        command("Library Health…")
        let setup = app.buttons["Configure Notes Folder…"]
        XCTAssertTrue(setup.waitForExistence(timeout: 8))
        app.checkBoxes["Create missing notes when configuring a Finder root"].click()
        setup.click()
        choose("Synthetic Vault", "Select Vault")
        choose("Research", "Use Notes Folder")
        let count = app.staticTexts.matching(NSPredicate(format: "value CONTAINS '1 linked note'"))
            .firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 12))
        capture("library-health", app.windows["library"])
        app.buttons["Done"].click()
        let note = notes.appendingPathComponent("α & β/" + title + ".md")
        let text = try String(contentsOf: note, encoding: .utf8)
        let range = try XCTUnwrap(
            text.range(
                of: #"researchlibrary-qa://open\?id=[A-Fa-f0-9-]+&catalog=[A-Fa-f0-9-]+"#,
                options: .regularExpression))
        let link = try XCTUnwrap(URL(string: String(text[range])))
        app.staticTexts["Recently Deleted"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["Recently Deleted is empty"].waitForExistence(timeout: 8))
        // Launch Services directs this URL to the test instance, even when another
        // release of the same bundle ID is installed on the development Mac.
        app.open(link)
        XCTAssertTrue(app.staticTexts["pageCounter"].waitForExistence(timeout: 12))
        app.terminate()
        let moved = vault.appendingPathComponent("Moved Ω.md")
        try fm.moveItem(at: note, to: moved)
        app.open(link)
        XCTAssertTrue(app.staticTexts["pageCounter"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.links["Moved Ω.md"].waitForExistence(timeout: 10))
        let filed = finder.appendingPathComponent("Filed")
        try fm.createDirectory(at: filed, withIntermediateDirectories: false)
        let secondPDF = nested.appendingPathComponent("Control.pdf")
        var bounds = CGRect(x: 0, y: 0, width: 420, height: 600)
        let context = try XCTUnwrap(CGContext(secondPDF as CFURL, mediaBox: &bounds, [kCGPDFContextTitle: "Synthetic control measurement"] as CFDictionary))
        context.beginPDFPage(nil); context.endPDFPage(); context.closePDF()
        let catalog = app.descendants(matching: .any)["catalogList"]
        let control = catalog.staticTexts["Synthetic control measurement"].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 20))
        let first = catalog.staticTexts[title].firstMatch
        first.click()
        XCUIElement.perform(withKeyModifiers: .command) { control.click() }
        app.typeKey("m", modifierFlags: [.command, .option])
        let target = app.descendants(matching: .any)["Finder Materials/Filed"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        target.click()
        app.buttons["Move to Folder"].click()
        let relocated = filed.appendingPathComponent("α # study.pdf")
        let finished = NSPredicate { _, _ in
            fm.fileExists(atPath: relocated.path) && fm.fileExists(atPath: filed.appendingPathComponent("Control.pdf").path)
                && (try? String(contentsOf: moved, encoding: .utf8).contains("[PDF](<" + relocated.absoluteString + ">)")) == true
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: finished, object: nil)], timeout: 12), .completed)
        XCTAssertFalse(fm.fileExists(atPath: secondPDF.path))
        XCTAssertTrue(try String(contentsOf: moved, encoding: .utf8).contains("[PDF](<" + relocated.absoluteString + ">)"))
        XCTAssertEqual(
            try fm.contentsOfDirectory(atPath: library.appendingPathComponent("PDFs").path), [])

        let savedNote = try Data(contentsOf: moved)
        let folderRow = app.descendants(matching: .any)["sidebarScope-Finder Materials"].firstMatch
        XCTAssertTrue(folderRow.waitForExistence(timeout: 8))
        folderRow.rightClick()
        app.menuItems["Remove Folder from Jungle"].firstMatch.click()
        let disappeared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: folderRow)
        XCTAssertEqual(XCTWaiter.wait(for: [disappeared], timeout: 8), .completed)
        app.terminate()
        app.launch()
        XCTAssertTrue(catalog.staticTexts[title].firstMatch.waitForExistence(timeout: 12))
        XCTAssertFalse(folderRow.exists)
        XCTAssertEqual(try Data(contentsOf: relocated), try Data(contentsOf: pdf))
        XCTAssertEqual(try Data(contentsOf: moved), savedNote)
    }
}

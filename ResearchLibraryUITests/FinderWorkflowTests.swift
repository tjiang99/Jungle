import AppKit
import SQLite3
import XCTest

final class FinderWorkflowTests: XCTestCase {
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
            app.buttons[prompt].click()
        }
        command("Register Research Directory…")
        choose("Finder Materials", "Register Directory")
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
        XCTAssertEqual(
            try fm.contentsOfDirectory(atPath: library.appendingPathComponent("PDFs").path), [])
    }
}

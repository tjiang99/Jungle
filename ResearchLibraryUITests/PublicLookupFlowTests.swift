import AppKit
import CoreText
import XCTest

final class PublicLookupFlowTests: XCTestCase {
    @MainActor func testPublicLookupPreviewApplyAndInspectors() throws {
        guard ProcessInfo.processInfo.environment["RESEARCHLIBRARY_VERIFY_PUBLIC_CATALOG"] == "1" else { throw XCTSkip("Live public lookup is opt-in.") }
        continueAfterFailure = false
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("RLPublic-" + UUID().uuidString)
        let library = folder.appendingPathComponent("Library")
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        let source = folder.appendingPathComponent("PublicBenchmark.pdf")
        var bounds = CGRect(x: 0, y: 0, width: 530, height: 620)
        let pdf = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &bounds, nil))
        pdf.beginPDFPage(nil)
        for (i, line) in ["arXiv:1605.00433v1 [hep-ph] 2 May 2016", "Title: Flavour Physics and CP Violation",
                          "By Y. Nir", "Document type: Lecture note", "Abstract", "Synthetic review fixture for a public identifier."].enumerated() {
            let text = NSAttributedString(string: line, attributes: [.font: NSFont.systemFont(ofSize: 14)])
            pdf.textPosition = CGPoint(x: 25, y: 550 - i * 22)
            CTLineDraw(CTLineCreateWithAttributedString(text), pdf)
        }
        pdf.endPDFPage()
        pdf.closePDF()
        let app = XCUIApplication()
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_DIRECTORY"] = library.path
        app.launch()
        defer { app.terminate(); UserDefaults.standard.removePersistentDomain(forName: suite); try? fm.removeItem(at: folder) }
        app.buttons["Choose Library Folder…"].click()
        app.buttons["Choose Library"].click()
        let importer = app.buttons["importPDF"]
        XCTAssertTrue(importer.waitForExistence(timeout: 8))
        importer.click()
        let names = ["PublicBenchmark", "PublicBenchmark.pdf"]
        let file = app.descendants(matching: .any).matching(NSPredicate(format: "value IN %@ OR label IN %@", names, names)).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 8))
        file.click()
        app.buttons["Review PDF"].click()
        let save = app.buttons["saveMetadata"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        save.click()
        let reader = app.staticTexts["pageCounter"]
        XCTAssertTrue(reader.waitForExistence(timeout: 8))
        func chooseTab(_ label: String) {
            app.descendants(matching: .any)["detailTab"].firstMatch.click()
            app.windows["library"].menuItems[label].click()
        }
        chooseTab("Metadata")
        let fetch = app.buttons["fetchMetadata"]
        XCTAssertTrue(fetch.waitForExistence(timeout: 5))
        capture("metadata", app.windows["library"])
        fetch.click()
        app.buttons["Look Up Identifier"].click()
        let apply = app.buttons["Apply Selected"]
        XCTAssertTrue(apply.waitForExistence(timeout: 30))
        capture("fetch-preview", app.windows["library"])
        apply.click()
        XCTAssertTrue(fetch.waitForExistence(timeout: 8))
        chooseTab("Citation")
        XCTAssertTrue(app.staticTexts["Nir:2015cpi"].firstMatch.waitForExistence(timeout: 5))
        capture("citation", app.windows["library"])
    }
}

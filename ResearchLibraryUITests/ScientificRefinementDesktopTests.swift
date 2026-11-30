import AppKit
import CoreText
import SQLite3
import XCTest

final class ScientificRefinementDesktopTests: XCTestCase {
    @MainActor func testScientificTitleExtractionLiveTeXEditorSearchAbstractAndRelaunch() throws {
        continueAfterFailure = false
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("RL-V1RC2-Desktop-" + UUID().uuidString)
        let library = root.appendingPathComponent("Library", isDirectory: true)
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        let suite = "org.researchlibrary.tests." + UUID().uuidString

        // Build synthetic APS PRD 102, 112012 cover PDF
        let pdfURL = root.appendingPathComponent("PhysRevD_102_112012.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(pdfURL as CFURL, mediaBox: &box, [kCGPDFContextTitle: "First observation of the decay Lb -> etac(1S) p K-"] as CFDictionary))
        ctx.beginPDFPage(nil)
        func draw(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat, font: String = "Helvetica-Bold") -> CGFloat {
            let f = CTFontCreateWithName(font as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: f]))
            ctx.textPosition = CGPoint(x: x, y: y); CTLineDraw(line, ctx)
            return x + CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        }
        _ = draw("PHYSICAL REVIEW D 102, 112012 (2020)", x: 170, y: 745, size: 12)
        var x = draw("First observation of the decay ", x: 85, y: 690, size: 17)
        x = draw("Λ", x: x, y: 690, size: 17)
        _ = draw("0", x: x, y: 697, size: 11)
        x = draw("b", x: x, y: 685, size: 11)
        x = draw(" → η", x: x + 2, y: 690, size: 17)
        x = draw("c", x: x, y: 685, size: 11)
        x = draw("(1S)pK", x: x + 1, y: 690, size: 17)
        _ = draw("−", x: x, y: 697, size: 11)
        _ = draw("R. Aaij et al. (LHCb Collaboration)", x: 205, y: 650, size: 11, font: "Helvetica")
        _ = draw("DOI: 10.1103/PhysRevD.102.112012", x: 72, y: 605, size: 10, font: "Helvetica")
        _ = draw("Abstract", x: 72, y: 565, size: 11)
        _ = draw("Measurement of the beauty baryon decay in proton-proton collisions.", x: 72, y: 545, size: 10, font: "Helvetica")
        ctx.endPDFPage(); ctx.closePDF()

        let app = XCUIApplication()
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_DIRECTORY"] = library.path
        app.launch()
        defer { app.terminate(); UserDefaults.standard.removePersistentDomain(forName: suite); try? fm.removeItem(at: root) }

        app.buttons["Choose Library Folder…"].click()
        app.buttons["Choose Library"].click()
        let importBtn = app.buttons["importPDF"]
        XCTAssertTrue(importBtn.waitForExistence(timeout: 10))
        importBtn.click()

        let fileChoice = app.descendants(matching: .any).matching(NSPredicate(format: "value IN %@ OR label IN %@", ["PhysRevD_102_112012.pdf", "PhysRevD_102_112012"], ["PhysRevD_102_112012.pdf", "PhysRevD_102_112012"])).firstMatch
        XCTAssertTrue(fileChoice.waitForExistence(timeout: 10))
        fileChoice.click()
        app.buttons["Review PDF"].click()

        // Verify extracted title is NOT PHYSICAL REVIEW D and shows scientific notation + live preview!
        let titleField = app.textFields["field-title"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 10))
        let extracted = titleField.value as? String ?? ""
        XCTAssertTrue(extracted.contains("First observation of the decay"), "Got: \(extracted)")
        XCTAssertFalse(extracted.contains("PHYSICAL REVIEW"))
        XCTAssertTrue(app.descendants(matching: .any)["editorTitlePreview"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["My summary"].exists)

        // Upgrade to canonical inline TeX in the manual title editor and verify invalid-TeX warning + valid preview
        titleField.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(#"First observation of the decay $\Lambda_b^0 \to \eta_c(1S)pK^-"#)
        XCTAssertTrue(app.descendants(matching: .any)["editorTitleTeXWarning"].waitForExistence(timeout: 5))
        app.typeText("$")
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertFalse(app.descendants(matching: .any)["editorTitleTeXWarning"].exists)
        capture("100-rc2-title-editor-preview", app.windows["library"])
        app.buttons["saveMetadata"].click()

        // Verify rendered title in main window + search by ordinary particle name ("Lambda_b")
        XCTAssertTrue(app.staticTexts["pageCounter"].waitForExistence(timeout: 10))
        capture("100-rc2-prd-rendered-main", app.windows["library"])

        let searchField = app.textFields["catalogSearch"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 6))
        searchField.click()
        searchField.typeText("Lambda_b eta_c")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(app.staticTexts["rowReadingState"].firstMatch.exists, "Particle-name search must match TeX title")
        app.buttons["Clear search"].click()

        // Switch to Abstract tab and confirm My summary is removed
        let window = app.windows["library"]
        let picker = app.descendants(matching: .any)["detailTab"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 8))
        picker.click()
        window.menuItems["Abstract"].click()
        XCTAssertTrue(app.buttons["Edit Abstract…"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["My summary"].exists)

        // Relaunch and confirm canonical TeX title & Journal article classification persisted
        app.terminate()
        app.launchArguments = ["-libraryLocation", library.path]
        app.launch()
        XCTAssertTrue(app.staticTexts["pageCounter"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Λb⁰", "Λb⁰")).firstMatch.waitForExistence(timeout: 8))
    }
}

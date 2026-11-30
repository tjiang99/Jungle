import AppKit
import SQLite3
import XCTest

final class CorrectiveDesktopTests: XCTestCase {
    @MainActor private func fixture(_ fields: [String:String], authors: [String] = [], dark: Bool = false) throws -> (XCUIApplication, URL, String) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RL042-Desktop-" + UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        let app = XCUIApplication()
        app.launchEnvironment["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
        app.launchEnvironment["RESEARCHLIBRARY_TEST_DIRECTORY"] = root.path
        app.launch()
        app.buttons["Choose Library Folder…"].click(); app.buttons["Choose Library"].click()
        XCTAssertTrue(app.buttons["importPDF"].waitForExistence(timeout:10)); app.terminate()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("library.sqlite").path,&db),SQLITE_OK)
        defer { sqlite3_close(db) }
        let metadata: [String:Any] = ["fields":fields,"authors":authors,"tags":[],"collections":[],"origins":[:]]
        let json = String(decoding:try JSONSerialization.data(withJSONObject:metadata),as:UTF8.self).replacingOccurrences(of:"'",with:"''")
        let sql = "INSERT INTO materials(id,metadata_json,reading,imported,modified,revision,verified) VALUES ('" + UUID().uuidString + "','" + json + "','Reading',1,1,1,1)"
        XCTAssertEqual(sqlite3_exec(db,sql,nil,nil,nil),SQLITE_OK)
        app.launchEnvironment["RESEARCHLIBRARY_TEST_APPEARANCE"] = dark ? "Dark" : "Light"
        app.launchArguments = ["-libraryLocation",root.path]
        app.launch()
        return (app,root,suite)
    }
    @MainActor func testLocalCitationVerificationAndVersionsMenus() throws {
        continueAfterFailure = false
        let (app,root,suite) = try fixture(["title":"Synthetic edition inspection","type":"Book","year":"2003"])
        defer { app.terminate(); UserDefaults.standard.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:root) }
        XCTAssertTrue(app.buttons["importPDF"].waitForExistence(timeout:8))
        app.staticTexts["rowReadingState"].firstMatch.rightClick()
        app.windows["library"].menuItems["Verify Selected Citations…"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["Verify citations"].waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["Check authorized references online"].isEnabled)
        capture("060-citation-verification",app.windows["library"])
        app.buttons["Done"].click()
        app.staticTexts["rowReadingState"].firstMatch.rightClick()
        app.windows["library"].menuItems["Related Versions…"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["No related versions found"].waitForExistence(timeout:8))
        app.buttons["Done"].click()
    }

    @MainActor func testRestoreFromVisibleBackupAndRelaunch() throws {
        continueAfterFailure = false
        let (app,root,suite) = try fixture(["title":"Backup rehearsal"])
        let recovery = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("RL042-Recovery-" + UUID().uuidString)
        defer {
            app.terminate(); UserDefaults.standard.removePersistentDomain(forName:suite)
            for url in [root,recovery] { try? FileManager.default.removeItem(at:url) }
        }
        app.terminate()
        app.launchEnvironment["RESEARCHLIBRARY_TEST_BACKUP_HOME"] = recovery.path
        app.launch()
        XCTAssertTrue(app.staticTexts["Backup rehearsal"].firstMatch.waitForExistence(timeout:10))
        let finder = app.menuButtons["finderDirectories"]
        finder.click()
        let recoveryCommand = app.windows["library"].menuItems["Back Up or Restore Library…"].firstMatch
        XCTAssertTrue(recoveryCommand.waitForExistence(timeout:5))
        // AppKit supports selecting the uniquely prefixed menu command with the keyboard.
        app.typeKey("b", modifierFlags:[])
        let backup = app.buttons["Back Up Now"]
        if !backup.exists { app.typeKey(.return, modifierFlags:[]) }
        XCTAssertTrue(backup.waitForExistence(timeout:8))
        backup.click()
        XCTAssertTrue(app.staticTexts["Backup verified."].waitForExistence(timeout:10))
        let snapshots = recovery.appendingPathComponent("RecoverySnapshots")
        let saved = try XCTUnwrap(FileManager.default.contentsOfDirectory(at:snapshots,includingPropertiesForKeys:nil,options:.skipsHiddenFiles).first)
        let imported = recovery.appendingPathComponent("External recovery copy")
        try FileManager.default.copyItem(at:saved,to:imported)
        app.buttons["Choose Backup Folder…"].click()
        let inspect = app.buttons["Inspect Backup"]
        XCTAssertTrue(inspect.waitForExistence(timeout:8))
        app.typeKey("g",modifierFlags:[.command,.shift])
        app.typeText(imported.path + "\n")
        inspect.click()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"(value BEGINSWITH %@ OR label BEGINSWITH %@) AND (value CONTAINS %@ OR label CONTAINS %@)","Selected ","Selected ",imported.lastPathComponent,imported.lastPathComponent)).firstMatch.waitForExistence(timeout:8))
        let restore = app.buttons["Restore as New Working Library"]
        XCTAssertTrue(restore.isEnabled); restore.click()
        XCTAssertTrue(app.staticTexts["Backup rehearsal"].firstMatch.waitForExistence(timeout:10))
        let libraries = recovery.appendingPathComponent("Libraries")
        let published = XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in
            ((try? FileManager.default.contentsOfDirectory(at:libraries,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)) ?? []).count == 1
        }, object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[published],timeout:12),.completed)
        let copies = try FileManager.default.contentsOfDirectory(at:libraries,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)
        XCTAssertEqual(copies.count,1)
        let restoredPath = recovery.lastPathComponent + "/Libraries/" + copies[0].lastPathComponent
        let visiblePath = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@ AND label CONTAINS %@", "Active library", restoredPath)).firstMatch
        XCTAssertTrue(visiblePath.waitForExistence(timeout:12), "The sidebar should show the restored working folder before quitting.")
        app.terminate(); app.launchArguments = []; app.launch()
        XCTAssertTrue(app.staticTexts["Backup rehearsal"].firstMatch.waitForExistence(timeout:12))
        XCTAssertTrue(visiblePath.waitForExistence(timeout:12), "A fresh launch should reopen that same working folder.")
        XCTAssertTrue(FileManager.default.fileExists(atPath:root.appendingPathComponent("library.sqlite").path))
    }
    @MainActor func testBookTitleAndAuthorsToTwoEditionsAndExportableEntry() throws {
        guard ProcessInfo.processInfo.environment["RESEARCHLIBRARY_VERIFY_PUBLIC_CATALOG"] == "1" else {
            throw XCTSkip("Live book edition discovery is opt-in.")
        }
        continueAfterFailure = false
        let (app,root,suite) = try fixture(["title":"Particle Detectors"],authors:["Claus Grupen","Boris Shwartz"])
        defer { app.terminate(); UserDefaults.standard.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:root) }
        let find = app.buttons["findReferenceOnline"]
        XCTAssertTrue(find.waitForExistence(timeout:10)); find.click()
        XCTAssertEqual(app.textFields["referenceQuery"].value as? String,"Particle Detectors")
        app.buttons["searchPublic"].click()
        let original = app.buttons["candidate-10.1017/cbo9780511534966"]
        let reissue = app.buttons["candidate-10.1017/9781009401531"]
        XCTAssertTrue(original.waitForExistence(timeout:35)); XCTAssertTrue(reissue.exists)
        capture("042-book-editions",app.windows["library"]); reissue.click()
        let apply = app.buttons["Apply Selected"]
        XCTAssertTrue(apply.waitForExistence(timeout:55)); apply.click()
        XCTAssertTrue(find.waitForExistence(timeout:12))
        app.terminate(); app.launch()
        XCTAssertTrue(find.waitForExistence(timeout:12))
        var db: OpaquePointer?, statement: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(root.appendingPathComponent("library.sqlite").path,&db,SQLITE_OPEN_READONLY,nil),SQLITE_OK)
        defer { sqlite3_finalize(statement); sqlite3_close(db) }
        XCTAssertEqual(sqlite3_prepare_v2(db,"SELECT metadata_json FROM materials",-1,&statement,nil),SQLITE_OK)
        XCTAssertEqual(sqlite3_step(statement),SQLITE_ROW)
        let data = Data(String(cString:sqlite3_column_text(statement,0)).utf8)
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with:data) as? [String:Any]); let fields = try XCTUnwrap(object["fields"] as? [String:String])
        XCTAssertEqual(fields["citationKey"],"Grupen_2023"); XCTAssertTrue(fields["bibtex"]?.contains("Shwartz, Boris") == true)
        XCTAssertEqual(fields["doi"],"10.1017/9781009401531"); XCTAssertNotNil(object["providerEvidence"])
    }
    @MainActor private func math(_ dark: Bool) throws {
        continueAfterFailure = false
        let abstract = #"""
        For the decay $B_s^0 \to K^\pm \pi^\mp \pi^0$, the *time-integrated* rate depends on $\Gamma_f$ and $\Delta\Gamma_s$.

        $$
        \begin{aligned}
        \mathcal{B}_f &= \frac{\Gamma(B_s^0 \to f)}{\Gamma_{\mathrm{tot}}} \\
        A_{\mathrm{CP}} &= \frac{\Gamma(\bar B_s^0 \to \bar f)-\Gamma(B_s^0 \to f)}{\Gamma(\bar B_s^0 \to \bar f)+\Gamma(B_s^0 \to f)} .
        \end{aligned}
        $$

        Upper limit at 90% CL: \begin{equation*}\frac{\mathcal{B}(\Lambda_b^0 \to P_c(4312)^+ K^-)}{\mathcal{B}(\Lambda_b^0 \to \eta_c(1S) p K^-)} < 0.24\end{equation*}
        """#
        let (app,root,suite) = try fixture(["title":#"First observation of the decay $\Lambda_b^0 \to \eta_c(1S) p K^-$"#,"summary":"Legacy preserved note","abstract":abstract],dark:dark)
        defer { app.terminate(); UserDefaults.standard.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:root) }
        let window = app.windows["library"]
        let picker = app.descendants(matching:.any)["detailTab"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout:12)); picker.click(); window.menuItems["Abstract"].click()
        if dark { XCTAssertLessThan(window.frame.width, 1020) }
        XCTAssertTrue(app.buttons["Edit Abstract…"].waitForExistence(timeout:8))
        XCTAssertFalse(app.staticTexts["My summary"].exists)
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout:8))
        RunLoop.current.run(until:Date().addingTimeInterval(1.5))
        capture(dark ? "042-math-narrow-dark" : "042-math-light",window)
    }
    @MainActor func testLightMathPreview() throws { try math(false) }
    @MainActor func testNarrowDarkMathPreview() throws { try math(true) }
}

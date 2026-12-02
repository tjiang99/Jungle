import AppKit
import ApplicationServices
import Carbon
import CoreText
import Foundation

/// Exercise the packaged binary with one disposable input and a new, persistent acceptance folder.
@main struct ReleaseSmoke {
    enum Failure: LocalizedError {
        case check(String)
        var errorDescription: String? { if case .check(let text) = self { return text }; return nil }
    }
    static func expect(_ test: Bool,_ message: String) throws {
        if !test { throw Failure.check(message) }
    }
    static func field(_ element: AXUIElement,_ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element,key as CFString,&result) == .success ? result : nil
    }
    static func element(_ pid: pid_t, text: String, role: String? = nil) -> AXUIElement? {
        func visit(_ e: AXUIElement) -> AXUIElement? {
            if role == nil || field(e,kAXRoleAttribute) as? String == role {
                for key in [kAXTitleAttribute,kAXDescriptionAttribute,kAXValueAttribute] {
                    if field(e,key) as? String == text { return e }
                }
            }
            // The record count and inspector are outside the row tree. Enumerating 2,000 accessibility
            // rows over IPC measures the runner rather than the time the catalog becomes usable.
            if ["AXTable","AXOutline"].contains(field(e,kAXRoleAttribute) as? String ?? "") { return nil }
            for child in field(e,kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                if let result = visit(child) { return result }
            }
            return nil
        }
        let root = AXUIElementCreateApplication(pid)
        for window in field(root,kAXWindowsAttribute) as? [AXUIElement] ?? [] {
            if let match = visit(window) { return match }
        }
        return nil
    }
    @MainActor static func wait(_ description:String,_ check:() -> Bool) async throws {
        let end = Date().addingTimeInterval(30)
        while !check() {
            if Date() >= end { throw Failure.check("Timed out waiting for " + description) }
            try await Task.sleep(for:.milliseconds(100))
        }
    }
    static func sendLink(to pid: pid_t, record: UUID, catalog: String? = nil, scheme: String = "researchlibrary") throws {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "id", value: record.uuidString)]
        if let catalog { components.queryItems?.append(URLQueryItem(name: "catalog", value: catalog)) }
        guard let url = components.url else { throw Failure.check("Cannot construct the synthetic record URL.") }
        // Target only this PID. Asking the default handler to open the URL could open a user's catalog.
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kInternetEventClass),
            eventID: AEEventID(kAEGetURL), targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: url.absoluteString), forKeyword: AEKeyword(keyDirectObject))
        _ = try event.sendEvent(options: [.noReply, .neverInteract], timeout: 5)
    }
    static func command(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        try expect(process.terminationStatus == 0, "Failed: " + executable)
    }
    @MainActor static func run() async throws {
        try expect(CommandLine.arguments.count == 3, "Pass the packaged ZIP or .app and a new acceptance directory.")
        let input = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
        let output = URL(fileURLWithPath: CommandLine.arguments[2]).resolvingSymlinksInPath()
        let fm = FileManager.default
        try expect(["zip", "app"].contains(input.pathExtension) && fm.fileExists(atPath: input.path), "Expected an existing release ZIP or app.")
        try expect(!fm.fileExists(atPath: output.path) && !LibraryLocation.isTemporary(output), "Use a fresh non-temporary acceptance directory.")
        try expect(AXIsProcessTrusted(), "Accessibility access is required for desktop verification.")
        let domain = "org.researchlibrary.ResearchLibrary"
        let productionURL = URL(string: "researchlibrary://open")!
        func defaultHandler() -> URL? {
            NSWorkspace.shared.urlForApplication(toOpen: productionURL)?.resolvingSymlinksInPath().standardizedFileURL
        }
        func catalogPreferences() -> NSDictionary {
            CFPreferencesAppSynchronize(domain as CFString)
            let prefs = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
            return prefs.filter { $0.key == "libraryLocation" || $0.key.hasPrefix("catalog.") } as NSDictionary
        }
        let originalHandler = defaultHandler()
        let originalPreferences = catalogPreferences()
        try fm.createDirectory(at: output, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let extraction = output.appendingPathComponent("Unpacked release", isDirectory: true)
        let app = extraction.appendingPathComponent("Jungle.app", isDirectory: true)
        try fm.createDirectory(at: extraction, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: extraction) }
        if input.pathExtension == "zip" {
            try command("/usr/bin/ditto", ["-x", "-k", input.path, extraction.path])
        } else {
            try command("/usr/bin/ditto", [input.path, app.path])
        }
        try command("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        guard let bundle = Bundle(url: app), bundle.bundleIdentifier == domain,
              bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "Jungle",
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == "1.0.5"
        else { throw Failure.check("Expected the signed Jungle 1.0.5 production release.") }
        let schemes = bundle.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String:Any]]
        try expect(schemes?.count == 1 && schemes?.first?["CFBundleURLSchemes"] as? [String] == ["researchlibrary", "jungle"], "Incorrect production link schemes.")
        let suite = "org.researchlibrary.tests.packaged." + UUID().uuidString
        let result: Result<[String: Any], Error>
        do { result = .success(try await exercise(app: app, bundle: bundle, output: output, suite: suite)) }
        catch { result = .failure(error) }

        // Even direct AppKit launch can make this bundle the selected handler. Remove only the
        // throwaway copy's registration after its processes have exited, including on test failure.
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: domain).filter {
            $0.bundleURL?.resolvingSymlinksInPath().path == app.path
        }
        for process in running { process.forceTerminate() }
        try await wait("disposable app exit") { running.allSatisfy(\.isTerminated) }
        // cfprefsd stores named suites for the login user even with CFFIXED_USER_HOME.
        UserDefaults.standard.removePersistentDomain(forName: suite)
        CFPreferencesAppSynchronize(suite as CFString)
        let temporarySelection = defaultHandler()?.path == app.path
        try command("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", ["-u", app.path])
        try await wait("original production URL handler after removing the test copy") { defaultHandler() == originalHandler }
        try expect(catalogPreferences() == originalPreferences, "The production library preferences changed during smoke verification.")
        var report = try result.get()
        report["sourceRevision"] = bundle.object(forInfoDictionaryKey: "ResearchLibrarySourceRevision")
        report["testCopySelectedBeforeCleanup"] = temporarySelection
        report["originalHandlerVerifiedAfterCleanup"] = true
        report["productionCatalogPreferencesPreserved"] = true
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:output.appendingPathComponent("smoke.json"))
        print("Passed packaged launch, permanent copy, forced termination, relaunch, restored identity, production record links and cleanup.")
    }
    @MainActor static func exercise(app: URL, bundle: Bundle, output: URL, suite: String) async throws -> [String: Any] {
        let fm = FileManager.default
        let profile = output.appendingPathComponent("Synthetic User", isDirectory: true)
        let temp = fm.temporaryDirectory.appendingPathComponent("RL-ReleaseSmoke-"+UUID().uuidString)
        let initial = temp.appendingPathComponent("Input")
        try fm.createDirectory(at:initial,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:temp) }
        let fixture = temp.appendingPathComponent("Coverage.pdf")
        var bounds = CGRect(x:0,y:0,width:500,height:650)
        guard let pdf = CGContext(fixture as CFURL,mediaBox:&bounds,nil) else { throw Failure.check("Cannot create fixture.") }
        pdf.beginPDFPage(nil); pdf.textPosition = CGPoint(x:20,y:520)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string:"Release acceptance optics",attributes:[.font:NSFont.systemFont(ofSize:18)])),pdf)
        pdf.endPDFPage(); pdf.closePDF()
        let source = try LibraryStore(root:initial)
        let draft = try await source.prepare(fixture)
        var m = Metadata(); m[.title] = "Packaged release acceptance"; m.tags = ["synthetic"]
        let record = try await source.insert(m,reading:.reading,draft:draft)
        let identity = try await source.setting("catalog_id")
        try fm.createDirectory(at:profile,withIntermediateDirectories:true)
        func launch(_ arguments:[String]) async throws -> NSRunningApplication {
            // Launch the exact executable in a separate preferences home.
            let process = Process()
            process.executableURL = bundle.executableURL
            process.arguments = arguments
            var env = ProcessInfo.processInfo.environment
            env["CFFIXED_USER_HOME"] = profile.path
            env["RESEARCHLIBRARY_TEST_PREFERENCES"] = suite
            env["RESEARCHLIBRARY_TEST_BACKUP_HOME"] = output.path
            process.environment = env
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            do {
                try await wait("new test process") { NSRunningApplication(processIdentifier:process.processIdentifier)?.isFinishedLaunching == true }
            } catch {
                if process.isRunning { process.terminate() }
                throw error
            }
            guard let application = NSRunningApplication(processIdentifier:process.processIdentifier) else { throw Failure.check("Test process stopped during launch.") }
            return application
        }
        let start = Date()
        let first = try await launch(["-libraryLocation",initial.path])
        defer { if !first.isTerminated { first.terminate() } }
        let pid = first.processIdentifier
        try expect(first.bundleURL?.resolvingSymlinksInPath().path == app.path,"A different app bundle launched.")
        #if arch(arm64)
        let expectedArchitecture = NSBundleExecutableArchitectureARM64
        #else
        let expectedArchitecture = NSBundleExecutableArchitectureX86_64
        #endif
        let targetArchitecture = first.executableArchitecture
        try expect(targetArchitecture == expectedArchitecture, "The packaged process opened a different architecture than the acceptance runner.")
        try await wait("temporary-library Save button") { element(pid,text:"Save as Permanent Library",role:"AXButton") != nil }
        let launchSeconds = Date().timeIntervalSince(start)
        guard let save = element(pid,text:"Save as Permanent Library",role:"AXButton") else { throw Failure.check("Save button missing.") }
        try expect(AXUIElementPerformAction(save,kAXPressAction as CFString) == .success,"Cannot invoke Save as Permanent Library.")
        let target = output.appendingPathComponent("Library")
        try await wait("permanent catalog adoption") {
            fm.fileExists(atPath:target.appendingPathComponent("library.sqlite").path) &&
            element(pid,text:m[.title]) != nil && element(pid,text:"Temporary library") == nil
        }
        try expect(first.forceTerminate(),"Could not simulate unexpected termination of the isolated release.")
        try await wait("release exit") { first.isTerminated }
        let restarted = Date(); let second = try await launch([])
        defer { second.terminate() }
        try await wait("saved material after relaunch") { element(second.processIdentifier,text:m[.title]) != nil }
        let reopenSeconds = Date().timeIntervalSince(restarted)
        let permanent = try LibraryStore(root:target,allowCreate:false,expectedID:identity)
        let rows = try await permanent.records()
        try expect(rows.count == 1 && rows[0].id == record && rows[0].reading == .reading && rows[0].metadata.tags == ["synthetic"],"UUID or metadata changed after relaunch.")
        guard let attached = permanent.pdfURL(for:rows[0]) else { throw Failure.check("Missing permanent PDF.") }
        try expect(try PDFExtraction.hash(attached) == draft.hash,"PDF hash changed.")
        let backup = try await permanent.makeBackup(in:output.appendingPathComponent("Verified backups"))
        let copy = try LibraryBackup.restore(LibraryBackup.describe(backup),into:output.appendingPathComponent("Restores"))
        let restored = try LibraryStore(root:copy,allowCreate:false,expectedID:identity)
        try expect(try await restored.records().first?.id == record,"Backup restoration lost identity.")
        second.terminate()
        try await wait("release window close") { second.isTerminated }
        let scaleRoot = output.appendingPathComponent("Scale")
        try fm.createDirectory(at:scaleRoot,withIntermediateDirectories:false)
        let scale = try LibraryStore(root:scaleRoot)
        var linkRecords: [UUID] = []
        for n in 1...2000 {
            var meta = Metadata(); meta[.title] = "Synthetic scale record " + String(n); meta.tags = ["synthetic"]; meta[.summary] = "Detector response studies."
            let id = try await scale.insert(meta,reading:.unread)
            if n <= 3 { linkRecords.append(id) }
        }
        let watched = output.appendingPathComponent("Watched")
        try fm.createDirectory(at: watched, withIntermediateDirectories: false)
        let rootID = try await scale.register(watched)
        let inspection = try SQLite(at: scaleRoot.appendingPathComponent("library.sqlite"), create: false, readOnly: true)
        let scaleStart = Date()
        let large = try await launch(["-libraryLocation",scaleRoot.path])
        defer { large.terminate() }
        try await wait("2,000-record catalog") { element(large.processIdentifier,text:"2000 materials") != nil || element(large.processIdentifier,text:"2,000 materials") != nil }
        let scaleSeconds = Date().timeIntervalSince(scaleStart)
        let scalePID = large.processIdentifier
        try expect(large.bundleURL?.resolvingSymlinksInPath().path == app.path, "Unexpected application for URL testing.")
        try sendLink(to: scalePID, record: linkRecords[0], scheme: "researchlibrary")
        try await wait("legacy URL in production inspector") { element(scalePID, text: "Synthetic scale record 1") != nil }
        guard let scaleCatalog = try await scale.setting("catalog_id") else { throw Failure.check("Missing scale catalog ID.") }
        try sendLink(to: scalePID, record: linkRecords[1], catalog: scaleCatalog, scheme: "researchlibrary")
        try await wait("catalog-qualified URL in production inspector") { element(scalePID, text: "Synthetic scale record 2") != nil }
        try sendLink(to: scalePID, record: linkRecords[2], catalog: scaleCatalog, scheme: "jungle")
        try await wait("jungle alias URL in production inspector") { element(scalePID, text: "Synthetic scale record 3") != nil }
        try await wait("packaged startup sync") {
            (try? inspection.rows("SELECT 1 FROM catalog_settings WHERE key=?", ["sync.success." + rootID]) { _ in true }.first) == true
        }
        let incoming = watched.appendingPathComponent("Incoming.pdf")
        try fm.copyItem(at: fixture, to: incoming)
        func indexedID(_ relative: String) -> String? {
            try? inspection.rows("SELECT document FROM indexed_files WHERE root=? AND relative=? AND state='present'", [rootID, relative]) { $0.text(0) ?? "" }.first
        }
        try await wait("packaged file discovery") { indexedID("Incoming.pdf") != nil }
        let discovered = indexedID("Incoming.pdf")
        try fm.moveItem(at: incoming, to: watched.appendingPathComponent("Renamed.pdf"))
        try await wait("packaged rename preserving UUID") { indexedID("Renamed.pdf") == discovered && indexedID("Incoming.pdf") == nil }
        large.terminate()
        try await wait("scale release exit") { large.isTerminated }
        return ["version":"1.0.5","displayName":"Jungle","architecture": targetArchitecture == NSBundleExecutableArchitectureARM64 ? "arm64" : "x86_64",
            "coldWindowSeconds":launchSeconds,"relaunchWindowSeconds":reopenSeconds,"largeCatalogWindowSeconds":scaleSeconds,"verifiedRecords":rows.count,
            "automaticDiscoveryAndRename":true,"temporaryPromotion":true,"abruptExitAndReopen":true,"backupAndRestore":true,
            "legacyProductionLink":true,"catalogQualifiedProductionLink":true,"jungleAliasLink":true]
    }
    static func main() async {
        do { try await run() } catch { FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8)); exit(1) }
    }
}

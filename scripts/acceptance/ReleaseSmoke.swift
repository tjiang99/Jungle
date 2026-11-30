import AppKit
import ApplicationServices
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
    @MainActor static func run() async throws {
        try expect(CommandLine.arguments.count == 3,"Pass the packaged .app and a new acceptance directory.")
        let app = URL(fileURLWithPath:CommandLine.arguments[1]).resolvingSymlinksInPath()
        let output = URL(fileURLWithPath:CommandLine.arguments[2]).resolvingSymlinksInPath()
        let fm = FileManager.default
        try expect(!fm.fileExists(atPath:output.path) && !LibraryLocation.isTemporary(output),"Use a fresh non-temporary acceptance directory.")
        let bundle = Bundle(url:app)
        let domain = "org.researchlibrary.ResearchLibrary.candidate"
        try expect(bundle?.bundleIdentifier == domain && bundle?.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String == "1.0-rc2","Expected isolated release candidate.")
        try expect(NSRunningApplication.runningApplications(withBundleIdentifier:domain).isEmpty,"Close the candidate window before release verification.")
        try expect(AXIsProcessTrusted(),"Accessibility access is required for desktop verification.")
        try fm.createDirectory(at:output,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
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
        var m = Metadata(); m[.title] = "Packaged candidate acceptance"; m.tags = ["synthetic"]
        let record = try await source.insert(m,reading:.reading,draft:draft)
        let identity = try await source.setting("catalog_id")
        let suite = "org.researchlibrary.tests.packaged." + UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName:suite) }
        func launch(_ arguments:[String]) async throws -> NSRunningApplication {
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = true
            config.arguments = arguments
            config.environment = ["RESEARCHLIBRARY_TEST_PREFERENCES":suite,"RESEARCHLIBRARY_TEST_BACKUP_HOME":output.path]
            return try await NSWorkspace.shared.openApplication(at:app,configuration:config)
        }
        let start = Date()
        let first = try await launch(["-libraryLocation",initial.path])
        defer { if !first.isTerminated { first.terminate() } }
        let pid = first.processIdentifier
        try expect(first.bundleURL?.resolvingSymlinksInPath().path == app.path,"A different app bundle launched.")
        try await wait("temporary-library Save button") { element(pid,text:"Save as Permanent Library",role:"AXButton") != nil }
        let launchSeconds = Date().timeIntervalSince(start)
        guard let save = element(pid,text:"Save as Permanent Library",role:"AXButton") else { throw Failure.check("Save button missing.") }
        try expect(AXUIElementPerformAction(save,kAXPressAction as CFString) == .success,"Cannot invoke Save as Permanent Library.")
        let target = output.appendingPathComponent("Library")
        try await wait("permanent catalog adoption") {
            (UserDefaults.standard.persistentDomain(forName:suite)?["libraryLocation"] as? String) == target.path &&
            element(pid,text:m[.title]) != nil && element(pid,text:"Temporary library") == nil
        }
        try expect(first.forceTerminate(),"Could not simulate unexpected termination of the isolated candidate.")
        try await wait("candidate exit") { first.isTerminated }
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
        for n in 1...2000 {
            var meta = Metadata(); meta[.title] = "Synthetic scale record " + String(n); meta.tags = ["synthetic"]; meta[.summary] = "Detector response studies."
            _ = try await scale.insert(meta,reading:.unread)
        }
        let scaleStart = Date()
        let large = try await launch(["-libraryLocation",scaleRoot.path])
        defer { large.terminate() }
        try await wait("2,000-record catalog") { element(large.processIdentifier,text:"2000 materials") != nil || element(large.processIdentifier,text:"2,000 materials") != nil }
        let scaleSeconds = Date().timeIntervalSince(scaleStart)
        let report: [String:Any] = ["version":"1.0-rc2","architecture":ProcessInfo.processInfo.machineHardwareNameForReport,
            "coldWindowSeconds":launchSeconds,"relaunchWindowSeconds":reopenSeconds,"largeCatalogWindowSeconds":scaleSeconds,"verifiedRecords":rows.count,
            "temporaryPromotion":true,"abruptExitAndReopen":true,"backupAndRestore":true]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:output.appendingPathComponent("smoke.json"))
        print("Passed packaged launch, permanent copy, forced termination, relaunch and restored identity.")
    }
    static func main() async {
        do { try await run() } catch { FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8)); exit(1) }
    }
}

private extension ProcessInfo {
    var machineHardwareNameForReport: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }
}

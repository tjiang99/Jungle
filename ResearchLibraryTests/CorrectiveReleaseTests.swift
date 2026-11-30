import CoreText
import PDFKit
import WebKit
import XCTest
@testable import ResearchLibrary

final class CorrectiveReleaseTests: XCTestCase {
    private var temp: URL!
    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("RL042-Tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:false)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at:temp) }
    func testExplicitOpenBackupWithWALAndRestore() async throws {
        let root = temp.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        XCTAssertThrowsError(try LibraryStore(root:root,allowCreate:false))
        let s = try LibraryStore(root:root)
        let concurrent = try SQLite(at:root.appendingPathComponent("library.sqlite"),create:false)
        _ = try concurrent.rows("PRAGMA journal_mode=WAL") { $0.text(0) }
        var m = Metadata(); m[.title] = "Preserved record"
        let id = try await s.insert(m,reading:.reading)
        let catalog = try await s.setting("catalog_id")
        XCTAssertThrowsError(try LibraryStore(root:root,allowCreate:false,expectedID:UUID().uuidString))
        let repository = temp.appendingPathComponent("Recovery")
        let backup = try await s.makeBackup(in:repository)
        let info = try LibraryBackup.describe(backup)
        XCTAssertEqual(info.count,1); XCTAssertEqual(info.catalog,catalog)
        let copy = try LibraryBackup.restore(info,into:temp)
        let restored = try LibraryStore(root:copy,allowCreate:false,expectedID:catalog)
        let rows = try await restored.records()
        XCTAssertEqual(rows.map(\.id),[id]); XCTAssertEqual(rows[0].reading,.reading)
    }
    func testDateAndWorkflowWithIndependentDisclosurePermission() async throws {
        for date in ["12th August 2003","17 July 2013","2003-08-12","June 21st, 2014"] { XCTAssertTrue(TitleEvidence.rejected(date),date) }
        XCTAssertFalse(TitleEvidence.rejected("The August 2003 detector calibration"))
        XCTAssertEqual(TitleEvidence.headerDate("21st July 2021"),"21 July 2021")
        XCTAssertEqual(TitleEvidence.internalID("LHCb 2004-137"),"LHCb 2004-137")
        var m = Metadata(); m[.type] = "Analysis note"; m[.title] = "Calibration"; m[.website] = "https://example.org"
        let s = try LibraryStore(root:temp)
        _ = try await s.insert(m,reading:.reading)
        var all = try await s.records(); let original = all[0]
        XCTAssertEqual(original.reviewReasons,[]); XCTAssertTrue(BibTeX.status(original).contains("optional"))
        m.workflowOverride = .reference
        try await s.update(original,metadata:m,reading:.reading)
        all = try await s.records(); XCTAssertEqual(all[0].metadata[.website],"https://example.org"); XCTAssertNil(all[0].metadata.publicLookupAllowed)
        try await s.setPublicLookup(all,allowed:true); all = try await s.records(); XCTAssertEqual(all[0].metadata.publicLookupAllowed,true)
        try await s.setPublicLookup(all,allowed:false); all = try await s.records(); XCTAssertEqual(all[0].metadata.publicLookupAllowed,false)
        try await s.confirmTitle("Confirmed title",for:all[0]); all = try await s.records()
        var suggested = Metadata(); suggested[.title] = "Different candidate"
        let proposal = RepairProposal(item:all[0],mode:.title,proposed:suggested)
        XCTAssertTrue(proposal.selected.isEmpty); XCTAssertEqual(proposal.applying()[.title],"Confirmed title")
    }
    func testBookEditionAndMonthKeepRawTitleAndKey() throws {
        let raw = "@book{Grupen_2023, title={A title, month=July, with {$B_s$}}, month=July}"
        let formatted = try BibTeX.publisherBook(raw,edition:"2")
        XCTAssertTrue(formatted.source.contains("edition={2nd}"))
        XCTAssertTrue(formatted.source.contains(", month=jul,"))
        XCTAssertTrue(formatted.source.contains("A title, month=July, with {$B_s$}"))
        XCTAssertEqual(try BibTeX.key(in:formatted.source),"Grupen_2023")
        let changed = try BibTeX.preservingKey("Local:2023",in:" @book(  remote_key , title={{A $B_s$}} )")
        XCTAssertEqual(changed," @book(  Local:2023 , title={{A $B_s$}} )")
    }
    func testSelectedScannedRegionOmitsNeighbouringText() throws {
        let file = temp.appendingPathComponent("Printed sample.pdf")
        var rect = CGRect(x:0,y:0,width:500,height:400)
        let context = try XCTUnwrap(CGContext(file as CFURL,mediaBox:&rect,nil))
        context.beginPDFPage(nil)
        for (y,text) in [(290,"Optical calibration study"),(50,"Exclude this footer")] {
            let value = NSAttributedString(string:text,attributes:[.font:NSFont.systemFont(ofSize:25)])
            context.textPosition = CGPoint(x:40,y:y); CTLineDraw(CTLineCreateWithAttributedString(value),context)
        }
        context.endPDFPage(); context.closePDF()
        let page = try XCTUnwrap(PDFDocument(url:file)?.page(at:0))
        let text = try SelectedTitle.recognize(page,bounds:CGRect(x:25,y:270,width:390,height:68))
        XCTAssertTrue(text.localizedCaseInsensitiveContains("Optical calibration study")); XCTAssertFalse(text.contains("footer"))
    }
    func testDiscoveryInputs() throws {
        for (query,expected) in [("https://arxiv.org/pdf/hep-ph/0508047v3.pdf","hep-ph/0508047"),("https://arxiv.org/abs/1605.00433","1605.00433"),("https://www.cambridge.org/core/books/10.1017/9781009401531","10.1017/9781009401531")] {
            guard case .exact(let id) = try DiscoveryQuery.parse(query,authors:"") else { return XCTFail(query) }
            XCTAssertEqual(id.value,expected)
        }
        for isbn in ["978-1-009-40149-4","0-306-40615-2"] {
            guard case .search(_,_,true) = try DiscoveryQuery.parse(isbn,authors:"") else { return XCTFail(isbn) }
        }
        var m = Metadata(); m[.type] = MaterialType.analysis.rawValue; m[.arxiv] = "hep-ph/0508047"; m.pendingFields = ["arxiv"]
        XCTAssertNil(PublicIdentifier.forBatch(m))
        m.publicLookupAllowed = true
        XCTAssertNil(PublicIdentifier.forBatch(m))
        m[.type] = MaterialType.preprint.rawValue
        XCTAssertEqual(PublicIdentifier.forBatch(m)?.value,"hep-ph/0508047")
        XCTAssertThrowsError(try DiscoveryQuery.parse("9781009401490",authors:""))
        guard case .search(let url,_,false) = try DiscoveryQuery.parse("https://publisher.example/book?q=secret",authors:"") else { return XCTFail() }
        XCTAssertEqual(url,"https://publisher.example/book")
    }
    @MainActor func testBundledMathWithoutNetworkAndUnsupportedSource() async throws {
        let dir = try XCTUnwrap(Bundle.main.url(forResource:"Render",withExtension:"bundle"))
        let config = WKWebViewConfiguration()
        let rules = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#
        let block = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier:"RL-offline-test",encodedContentRuleList:rules)
        config.userContentController.add(try XCTUnwrap(block))
        let web = WKWebView(frame:CGRect(x:0,y:0,width:255,height:450),configuration:config)
        web.loadFileURL(dir.appendingPathComponent("preview.html"),allowingReadAccessTo:dir)
        var ready = false
        for _ in 0..<130 {
            if (try? await web.evaluateJavaScript("typeof showSource === 'function'") as? Bool) == true { ready = true; break }
            try await Task.sleep(for:.milliseconds(100))
        }
        XCTAssertTrue(ready)
        let source = #"""
        **Decay** $B_s^0 \to K^\pm \pi^\mp \pi^0$ and \(\mathrm{CP}\).

        $$
        \begin{aligned}\mathcal{B} &= \frac{\Gamma_f}{\Gamma_{\mathrm{tot}}} \\ A &= \pm 1 \end{aligned}
        $$

        Cost \$12. $\notDefined{x}$
        ~~~tex
        $x^2$
        ~~~
        <img src="https://example.invalid/never"> ![remote](https://example.invalid/image)
        """#
        _ = try await web.callAsyncJavaScript("showSource(source)",arguments:["source":source],in:nil,contentWorld:.page)
        let result = try await web.evaluateJavaScript("Array.from([document.querySelectorAll('.katex').length,document.querySelectorAll('.katex-display').length,document.querySelectorAll('.math-error').length,document.querySelectorAll('img,iframe').length,document.querySelectorAll('pre code').length])") as? [Int]
        XCTAssertEqual(result,[3,1,1,0,1])
        let visible = try await web.evaluateJavaScript("document.body.innerText") as? String ?? ""
        let overflow = try await web.callAsyncJavaScript("showSource(source); const el = document.querySelector('.katex-display'); return el.scrollWidth > el.clientWidth;",arguments:["source":"$$ " + Array(repeating:"X_{12}",count:24).joined(separator:" + ") + " $$"],in:nil,contentWorld:.page) as? Bool
        XCTAssertEqual(overflow,true)
        XCTAssertTrue(visible.contains(#"\notDefined{x}"#)); XCTAssertTrue(visible.contains("$12"))
    }
}

extension CorrectiveReleaseTests {
    func testFailedAndEmptyScanRetainTheRecordAndConfirmedDisplayTitle() async throws {
        let library = temp.appendingPathComponent("Catalog"), finder = temp.appendingPathComponent("Finder")
        for path in [library,finder] { try FileManager.default.createDirectory(at:path,withIntermediateDirectories:false) }
        let pdf = finder.appendingPathComponent("Prototype.pdf")
        let image = NSImage(size:NSSize(width:320,height:170),flipped:false) { _ in
            ("Printed prototype title" as NSString).draw(at:NSPoint(x:20,y:90),withAttributes:[.font:NSFont.systemFont(ofSize:20)])
            return true
        }
        let doc = PDFDocument(); doc.insert(try XCTUnwrap(PDFPage(image:image)),at:0); XCTAssertTrue(doc.write(to:pdf))
        let s = try LibraryStore(root:library); _ = try await s.register(finder); try await s.rescan()
        var rows = try await s.records(); let before = try XCTUnwrap(rows.first)
        try await s.confirmTitle("Independently reviewed title",for:before)
        try FileManager.default.moveItem(at:pdf,to:temp.appendingPathComponent("Held original.pdf"))
        try await s.rescan(); rows = try await s.records()
        XCTAssertEqual(rows.map(\.id),[before.id]); XCTAssertEqual(rows[0].location?.state,.missing)
        try FileManager.default.removeItem(at:finder); try await s.rescan()
        rows = try await s.records(); XCTAssertEqual(rows.map(\.id),[before.id]); XCTAssertEqual(rows[0].displayTitle,"Independently reviewed title")
    }
    @MainActor func testConnectionDraftUsesOnlySelectedCatalogLocations() {
        let model = Workspace()
        XCTAssertTrue(model.connectionDraft.vaultPath.isEmpty)
        XCTAssertTrue(model.connectionDraft.pdfRootPath.isEmpty)
        XCTAssertTrue(model.connectionDraft.destination.isEmpty)
        let first = ResearchRoot(id: "first", url: temp.appendingPathComponent("First"),
            fileID: "one", bookmark: nil, directories: [], problem: nil)
        let second = ResearchRoot(id: "second", url: temp.appendingPathComponent("Second"),
            fileID: "two", bookmark: nil, directories: [], problem: nil)
        let vault = temp.appendingPathComponent("Vault")
        model.roots = [first, second]
        XCTAssertTrue(model.connectionDraft.pdfRootPath.isEmpty)
        model.noteMappings = [second.id: NoteMapping(vault: vault, directory: "Selected", automatic: false)]
        model.scope = .physical(second.id, "")
        let mapped = model.connectionDraft
        XCTAssertEqual(mapped.vaultPath, vault.path)
        XCTAssertEqual(mapped.pdfRootPath, second.url.path)
        XCTAssertEqual(mapped.destination, "Selected")
        var saved = mapped
        saved.destination = "Custom"
        model.connection = saved
        model.scope = .physical(first.id, "")
        XCTAssertEqual(model.connectionDraft, saved)
    }

    func testBuiltInConnectedNoteTemplatesKeepArchivedSummaryInCatalog() async throws {
        let catalog = temp.appendingPathComponent("Catalog")
        let vault = temp.appendingPathComponent("Vault")
        let finder = temp.appendingPathComponent("Finder")
        for directory in [catalog, vault.appendingPathComponent(".obsidian"), finder] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let store = try LibraryStore(root: catalog)
        for template in [NoteFiles.analysis, NoteFiles.research] {
            var metadata = Metadata()
            metadata[.title] = template + " fixture"
            metadata[.abstract] = "Printed abstract."
            metadata[.summary] = "Archived personal annotation."
            let id = try await store.insert(metadata, reading: .reading)
            let config = ObsidianConnection(vaultPath: vault.path, pdfRootPath: finder.path,
                destination: "", templateName: template, customTemplate: "")
            try await store.configure(config)
            let inserted = try await store.records()
            let record = try XCTUnwrap(inserted.first { $0.id == id })
            try await store.connectedNote(record)
            let records = try await store.records()
            let linked = try XCTUnwrap(records.first { $0.id == id })
            let text = try String(contentsOf: config.target(linked), encoding: .utf8)
            XCTAssertTrue(text.contains(metadata[.abstract]))
            XCTAssertTrue(text.contains(id.uuidString))
            XCTAssertFalse(text.contains(metadata[.summary]))
            XCTAssertFalse(text.contains("## My summary"))
            XCTAssertEqual(linked.metadata[.summary], metadata[.summary])
        }
    }

    func testConfiguredVaultSingleNoteWithLiteralMathAndStableIdentity() async throws {
        let library = temp.appendingPathComponent("Catalog"), vault = temp.appendingPathComponent("Vault"), finder = temp.appendingPathComponent("Finder")
        for dir in [library,vault.appendingPathComponent(".obsidian"),finder] { try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true) }
        let s = try LibraryStore(root:library)
        var m = Metadata(); m[.title] = "Example"; m[.abstract] = #"$\Gamma$"#; m[.summary] = "**My words**"; m[.citationKey] = "Example2023"
        let id = try await s.insert(m,reading:.reading)
        var config = ObsidianConnection(vaultPath:vault.path,pdfRootPath:finder.path,destination:"Group/Study",templateName:"Custom",customTemplate:"{{uuid}}\n{{citationKey}}\n{{abstract}}\n{{summary}}\n{{pdf}}\n")
        try await s.configure(config)
        var rows = try await s.records(); try await s.connectedNote(rows[0]); rows = try await s.records()
        let file = try config.target(rows[0]); var body = try String(contentsOf:file,encoding:.utf8)
        for token in [m[.abstract],m[.summary],m[.citationKey],id.uuidString] { XCTAssertTrue(body.contains(token)) }
        body += "\nPersonal note after creation.\n"; try body.write(to:file,atomically:true,encoding:.utf8)
        try await s.connectedNote(rows[0])
        let reopened = try LibraryStore(root:library,allowCreate:false); try await reopened.rescan()
        let inventory = try NoteFiles.inventory(vault); XCTAssertEqual(inventory.map(\.id),[id]); XCTAssertEqual(try String(contentsOf:file,encoding:.utf8),body)
        config.destination = "Group/Group/Study"; XCTAssertThrowsError(try config.validate(catalog:library))
        config.destination = "../Elsewhere"; XCTAssertThrowsError(try config.validate(catalog:library))
    }
}

import CoreGraphics
import CoreText
import PDFKit
import SwiftUI
import XCTest
@testable import ResearchLibrary

final class LibraryTests: XCTestCase {
    private var directory: URL!
    private var root: URL!
    private var source: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("RLTests-\(UUID())", isDirectory: true)
        root = directory.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        source = directory.appendingPathComponent("Example.pdf")
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func fixture(_ pages: [[String]], attributes: [String: Any] = [:]) throws {
        var bounds = CGRect(x: 0, y: 0, width: 500, height: 750)
        let ctx = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &bounds, attributes as CFDictionary))
        for lines in pages {
            ctx.beginPDFPage(nil)
            for (index, line) in lines.enumerated() {
                let font = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
                let string = NSAttributedString(string: line, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                ctx.textPosition = CGPoint(x: 26, y: 700 - index * 19)
                CTLineDraw(CTLineCreateWithAttributedString(string), ctx)
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }

    func testEmbeddedAndFrontMatterCandidates() throws {
        try fixture([["A first-page heading", "DOI: 10.5555/synthetic.1", "arXiv: 2401.00234v2 [hep-ex]", "Abstract", "DOI: 10.1234/inline"],
                     ["References", "doi: 10.5555/cited"]], attributes: [kCGPDFContextTitle as String: "Embedded title", kCGPDFContextAuthor as String: "Test, Ada; Lee, Bo"])
        let info = try PDFExtraction.inspect(source)
        XCTAssertEqual(info.metadata[.title], "Embedded title")
        XCTAssertEqual(info.metadata.authors, ["Test, Ada", "Lee, Bo"])
        XCTAssertEqual(info.metadata.origins["authors"], .embedded)
        XCTAssertEqual(info.metadata[.doi], "10.5555/synthetic.1")
        XCTAssertEqual(info.metadata[.arxiv], "2401.00234v2")
        XCTAssertEqual(info.metadata.origins["doi"], .candidate)
        XCTAssertTrue(info.openingText.contains("10.5555/cited"))
        XCTAssertTrue(info.metadata[.year].isEmpty)
        XCTAssertEqual(info.pageCount, 2)
    }

    func testHeuristicNamesAndBibliographyBoundary() throws {
        try fixture([["Simulated detector response", "By Miranda Sample; Chen, Jo", "2. References",
                      "DOI: 10.5555/not-the-paper", "arXiv: 9501.01234"], ["doi: 10.1111/another"]])
        let info = try PDFExtraction.inspect(source)
        XCTAssertEqual(info.metadata[.title], "Simulated detector response")
        XCTAssertEqual(info.metadata.origins["title"], .candidate)
        XCTAssertEqual(info.metadata.authors, ["Miranda Sample", "Chen, Jo"])
        XCTAssertTrue(info.metadata[.doi].isEmpty)
        XCTAssertTrue(info.metadata[.arxiv].isEmpty)
    }

    func testConflictingIdentifiersAndOpeningPageLimit() throws {
        try fixture([["Title of paper", "DOI: 10.1234/one", "doi: 10.4567/two"], ["Second page"], ["Third page"], ["PRIVATE FOURTH PAGE"]])
        let info = try PDFExtraction.inspect(source)
        XCTAssertTrue(info.metadata[.doi].isEmpty)
        XCTAssertTrue(info.openingText.contains("Third page"))
        XCTAssertFalse(info.openingText.contains("FOURTH"))
    }

    func testScannedAndLockedPDFs() throws {
        try fixture([[]])
        let blank = try PDFExtraction.inspect(source)
        XCTAssertTrue(blank.openingText.isEmpty)
        XCTAssertTrue(blank.metadata[.title].isEmpty)
        try fixture([["Locked fixture"]], attributes: [kCGPDFContextUserPassword as String: "synthetic-password", kCGPDFContextOwnerPassword as String: "fixture-owner"])
        XCTAssertThrowsError(try PDFExtraction.inspect(source)) { XCTAssertTrue($0.localizedDescription.contains("password")) }
    }

    func testSnapshotReviewPersistenceAndPortablePreview() async throws {
        try fixture([["Study of synthetic signals", "Authors: Rin Example"], ["Page two"]])
        let original = try Data(contentsOf: source)
        let modified = try source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let store = try LibraryStore(root: root)
        let draft = try await store.prepare(source)
        let beforeSave = try await store.records()
        XCTAssertTrue(beforeSave.isEmpty)
        var confirmed = draft.extraction.metadata
        confirmed[.title] = "Reviewed signal study"
        confirmed[.collaboration] = "Synthetic Collaboration"
        confirmed[.year] = "2026"
        confirmed.tags = ["reconstruction"]
        confirmed.collections = ["Detector notes"]
        let id = try await store.insert(confirmed, reading: .reading, draft: draft)
        let records = try await store.records()
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record.id, id)
        XCTAssertEqual(record.metadata.origins["title"], .manual)
        XCTAssertEqual(record.metadata.origins["authors"], .candidate)
        XCTAssertTrue(record.verified)
        XCTAssertEqual(record.pdfPath, "PDFs/\(draft.hash).pdf")
        let preview = try XCTUnwrap(store.pdfURL(for: record))
        XCTAssertEqual(try Data(contentsOf: preview), original)
        XCTAssertEqual(try PDFExtraction.hash(preview), record.hash)
        XCTAssertEqual(PDFDocument(url: preview)?.pageCount, 2)
        XCTAssertTrue(record.matches("signal  SYNTHETIC"))
        XCTAssertTrue(record.matches("reconstruction"))
        XCTAssertFalse(record.matches("different"))
        XCTAssertTrue(Scope.collection("Detector notes").includes(record))
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertEqual(try source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, modified)

        let relocated = directory.appendingPathComponent("Relocated")
        try FileManager.default.copyItem(at: root, to: relocated)
        let reopened = try LibraryStore(root: relocated)
        let restored = try await reopened.records()
        XCTAssertEqual(restored, [record])
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(reopened.pdfURL(for: record))), original)
    }

    func testDuplicateCheckAtReviewAndConcurrentCommit() async throws {
        try fixture([["Exact duplicate fixture"]])
        let a = try LibraryStore(root: root)
        let b = try LibraryStore(root: root)
        let first = try await a.prepare(source)
        let second = try await b.prepare(source)
        let id = try await a.insert(first.extraction.metadata, reading: .unread, draft: first)
        do {
            _ = try await b.insert(second.extraction.metadata, reading: .unread, draft: second)
            XCTFail("Second writer must see the committed hash")
        } catch LibraryError.duplicate(let existing) { XCTAssertEqual(existing, id) }
        let renamed = directory.appendingPathComponent("Different name.pdf")
        try FileManager.default.copyItem(at: source, to: renamed)
        do {
            _ = try await b.prepare(renamed)
            XCTFail("File name should not affect duplicate detection")
        } catch LibraryError.duplicate(let existing) { XCTAssertEqual(existing, id) }
        let rows = try await a.records()
        XCTAssertEqual(rows.count, 1)
    }

    func testCancelAndMalformedInputLeaveNoCatalogOrManagedFile() async throws {
        try fixture([["Cancelled reference"]])
        let store = try LibraryStore(root: root)
        var draft: ImportDraft? = try await store.prepare(source)
        let staged = try XCTUnwrap(draft?.staged)
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))
        draft = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        try Data("invalid".utf8).write(to: source)
        do { _ = try await store.prepare(source); XCTFail("Expected rejection") } catch {}
        let rows = try await store.records()
        XCTAssertTrue(rows.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("PDFs").path), [])
    }

    func testSourceChangesAfterReviewDoNotChangeImportedSnapshot() async throws {
        try fixture([["Original version"]])
        let store = try LibraryStore(root: root)
        let draft = try await store.prepare(source)
        let original = try Data(contentsOf: source)
        try Data("Changed externally".utf8).write(to: source)
        _ = try await store.insert(draft.extraction.metadata, reading: .unread, draft: draft)
        let records = try await store.records()
        let file = try XCTUnwrap(records.first.flatMap(store.pdfURL))
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertEqual(try Data(contentsOf: source), Data("Changed externally".utf8))
    }

    func testManualReferencesRoundTripAndStaleEditProtection() async throws {
        let store = try LibraryStore(root: root)
        var data = Metadata()
        data[.bibtex] = #"@misc{LHCb:X, title={{LHCb} and \LaTeX{}}, author={García, I.}}"#
        data[.citationKey] = "LHCb:X"
        data.authors = ["García, I.", "Sample, J."]
        data[.notePath] = "Studies/Test.md"
        data[.vault] = "Synthetic"
        _ = try await store.insert(data, reading: .unread)
        let records = try await store.records()
        let item = try XCTUnwrap(records.first)
        XCTAssertNil(item.pdfPath)
        XCTAssertNil(item.hash)
        XCTAssertTrue(item.metadata[.doi].isEmpty)
        XCTAssertEqual(item.metadata[.bibtex], data[.bibtex])
        XCTAssertEqual(item.metadata.authors, data.authors)
        XCTAssertTrue(item.matches("garcia"))
        try await store.update(item, metadata: item.metadata, reading: .finished)
        do { try await store.update(item, metadata: item.metadata, reading: .reading); XCTFail("Expected stale revision rejection") } catch {}
        let reopened = try LibraryStore(root: root)
        let restored = try await reopened.records()
        XCTAssertEqual(restored.first?.reading, .finished)
        XCTAssertEqual(restored.first?.metadata[.notePath], "Studies/Test.md")
        XCTAssertEqual(restored.first?.revision, 2)
    }

    func testForeignAndNewerLibrariesAreRejected() throws {
        let url = root.appendingPathComponent("library.sqlite")
        let other = try SQLite(at: url, create: true)
        try other.execute("CREATE TABLE other(value TEXT)")
        XCTAssertThrowsError(try LibraryStore(root: root))
        XCTAssertEqual(try other.rows("PRAGMA user_version") { $0.text(0) }, ["0"])
        try other.execute("PRAGMA application_id = 1380731202")
        try other.execute("PRAGMA user_version = 42")
        XCTAssertThrowsError(try LibraryStore(root: root))
        XCTAssertEqual(try other.rows("PRAGMA user_version") { $0.text(0) }, ["42"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("PDFs").path))
    }

    func testReimportRecoversPublishedFileAfterTransactionFailure() async throws {
        try fixture([["Retry import fixture"]])
        let store = try LibraryStore(root: root)
        let draft = try await store.prepare(source)
        let control = try SQLite(at: root.appendingPathComponent("library.sqlite"), create: false)
        try control.execute("CREATE TRIGGER stop BEFORE INSERT ON materials BEGIN SELECT RAISE(ABORT,'test interruption'); END")
        do { _ = try await store.insert(Metadata(), reading: .unread, draft: draft); XCTFail("Expected insert failure") } catch {}
        let rows = try await store.records()
        XCTAssertTrue(rows.isEmpty)
        try control.execute("DROP TRIGGER stop")
        let retry = try await store.prepare(source)
        _ = try await store.insert(retry.extraction.metadata, reading: .unread, draft: retry)
        let after = try await store.records()
        XCTAssertEqual(after.count, 1)
        XCTAssertEqual(after.first?.hash, draft.hash)
    }

    @MainActor
    func testCatalogSortingFilteringEditingAndNativeReader() async throws {
        try fixture([["Synthetic tracking study", "Authors: Alex Sample", "Abstract",
                      "A synthetic document for testing the local PDF reader."], ["References"]])
        let store = try LibraryStore(root: root)
        let draft = try await store.prepare(source)
        var paper = draft.extraction.metadata
        paper[.year] = "2024"
        paper.tags = ["tracking"]
        paper.collections = ["Detector studies"]
        let id = try await store.insert(paper, reading: .reading, draft: draft)
        var note = Metadata()
        note[.title] = "Alignment notes"
        note[.year] = "2021"
        let noteID = try await store.insert(note, reading: .unread)
        let model = Workspace()
        model.store = store
        model.records = try await store.records()
        model.ordering = .title
        XCTAssertEqual(model.visible.map(\.id), [noteID, id])
        model.ordering = .year
        XCTAssertEqual(model.visible.map(\.id), [id, noteID])
        for scope in [Scope.state(.reading), .tag("tracking"), .collection("Detector studies")] {
            model.scope = scope
            XCTAssertEqual(model.visible.map(\.id), [id])
        }
        model.scope = .all
        model.selectedID = id
        let selected = try XCTUnwrap(model.selected)
        model.edit(selected)
        var edit = selected.metadata
        edit[.title] = "Reviewed tracking study"
        model.save(try XCTUnwrap(model.editor), edit, selected.reading)
        for _ in 0..<100 where model.busy { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertNil(model.editor)
        XCTAssertEqual(model.selected?.metadata[.title], "Reviewed tracking study")

        let host = NSHostingView(rootView: LibraryWindow(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 720),
                              styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.center()
        window.orderFront(nil)
        defer { window.close() }

        func reader(in view: NSView) -> PDFView? {
            if let pdf = view as? PDFView { return pdf }
            for child in view.subviews {
                if let found = reader(in: child) { return found }
            }
            return nil
        }
        for _ in 0..<100 where reader(in: host)?.currentPage == nil {
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        let pdf = try XCTUnwrap(reader(in: host))
        XCTAssertGreaterThan(pdf.bounds.width, 200)
        XCTAssertEqual(pdf.document?.pageCount, 2)
        XCTAssertTrue(pdf.currentPage?.string?.contains("Synthetic tracking study") == true)
        let current = try XCTUnwrap(pdf.currentPage)
        let image = current.thumbnail(of: NSSize(width: 500, height: 750), for: .cropBox)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        let attachment = XCTAttachment(data: try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), uniformTypeIdentifier: "public.png")
        attachment.name = "PDFKit rendered page"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

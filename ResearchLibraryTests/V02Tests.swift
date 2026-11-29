import AppKit
import CoreText
import XCTest
@testable import ResearchLibrary

extension LibraryTests {
    func testVersionOneMigrationPreservesCatalogAndIndexesIdentifiers() async throws {
        let url = root.appendingPathComponent("library.sqlite")
        let db = try SQLite(at: url, create: true)
        try db.execute("CREATE TABLE materials(id TEXT PRIMARY KEY, metadata_json TEXT NOT NULL, reading TEXT, imported REAL, modified REAL, revision INTEGER, verified INTEGER, pdf_path TEXT, sha256 TEXT UNIQUE, original_name TEXT)")
        try db.execute("PRAGMA application_id=1380731202")
        try db.execute("PRAGMA user_version=1")
        let id = UUID()
        let original = #"{"fields":{"type":"Internal note","doi":"https://doi.org/10.5555/ABC","bibtex":"@misc{old, title={{LHCb}}}"},"authors":["B","A"],"origins":{"doi":"User entered"},"collections":["Run 3"],"tags":[]}"#
        try db.execute("INSERT INTO materials VALUES(?,?,'Reading',123,456,7,1,NULL,NULL,NULL)", [id.uuidString, original])
        let store = try LibraryStore(root: root)
        let rows = try await store.records()
        let record = try XCTUnwrap(rows.first)
        XCTAssertEqual(record.metadata.category, .analysis)
        XCTAssertEqual(record.metadata.authors, ["B", "A"])
        XCTAssertEqual(record.revision, 7)
        XCTAssertEqual(try db.rows("SELECT metadata_json FROM materials") { $0.text(0) }, [original])
        var duplicate = Metadata()
        duplicate[.doi] = "doi:10.5555/abc"
        let matches = try await store.potentialMatches(duplicate)
        XCTAssertEqual(matches, [id])
        XCTAssertEqual(try db.rows("PRAGMA user_version") { $0.text(0) }, ["2"])
    }

    func testRecursiveDiscoveryAndInterruptedPublication() async throws {
        try fixture([["Synthetic tracking study"]])
        let store = try LibraryStore(root: root)
        let folder = directory.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let second = folder.appendingPathComponent("second.PDF")
        try FileManager.default.copyItem(at: source, to: second)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("loop"), withDestinationURL: directory)
        let draft = try await store.prepare(source)
        let scan = try ImportFiles.discover([directory, second], library: root)
        XCTAssertEqual(Set(scan.files.map(\.lastPathComponent)), ["second.PDF", "Example.pdf"])
        XCTAssertEqual(scan.skippedLinks, 1)
        let scratch = root.appendingPathComponent("PDFs/.incoming-\(UUID()).pdf")
        try Data("abandoned snapshot".utf8).write(to: scratch)
        let published = root.appendingPathComponent("PDFs/" + (try PDFExtraction.hash(scratch)) + ".pdf")
        XCTAssertEqual(link(scratch.path, published.path), 0)
        _ = try LibraryStore(root: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: published.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: draft.staged.path))
        let id = try await store.insert(draft.extraction.metadata, reading: .unread, draft: draft, confirmed: false)
        let rows = try await store.records()
        XCTAssertEqual(rows.first?.id, id)
        XCTAssertFalse(try XCTUnwrap(rows.first).verified)
    }
}

extension LibraryTests {
    func testAnalysisHeaderAndExtractedSummaryStaySeparateFromUserSummary() throws {
        try fixture([["LHCb-ANA-2024-012 v2.1", "Title: Simulated signals", "Collaboration: Fictional Collaboration",
                      "Date: 2024-02-10", "Document URL: https://example.invalid/notes/12", "Summary",
                      "A fictional analysis overview.", "1 Methods", "Not in the preview.", "References", "DOI: 10.1234/cited"]])
        let m = try PDFExtraction.inspect(source).metadata
        XCTAssertEqual(m.category, .analysis)
        XCTAssertEqual(m[.title], "Simulated signals")
        XCTAssertEqual(m[.type], "Analysis note")
        XCTAssertEqual(m[.noteID], "LHCb-ANA-2024-012")
        XCTAssertEqual(m[.revisionLabel], "v2.1")
        XCTAssertEqual(m[.documentDate], "2024-02-10")
        XCTAssertEqual(m[.website], "https://example.invalid/notes/12")
        XCTAssertEqual(m[.abstract], "A fictional analysis overview.")
        XCTAssertEqual(m.origins["abstract"], .summarySection)
        XCTAssertTrue(m[.summary].isEmpty)
        XCTAssertTrue(m[.doi].isEmpty)
        XCTAssertTrue(m[.year].isEmpty)
    }

    @MainActor
    func testBatchDiagnosticsAndPartialReview() async throws {
        let store = try LibraryStore(root: root)
        try fixture([["Document type: Preprint", "Title: Protected fixture title", "arXiv: 2401.00234v1", "Publication year: 2024"]])
        try FileManager.default.copyItem(at: source, to: directory.appendingPathComponent("another.pdf"))
        try FileManager.default.copyItem(at: source, to: directory.appendingPathComponent("renamed.pdf"))
        try fixture([["Title: Second version", "arXiv: 2401.00234v2"]])
        try Data("invalid".utf8).write(to: directory.appendingPathComponent("bad.pdf"))
        let batch = BatchImport(store: store, sources: [directory])
        for _ in 0..<150 where batch.phase == .discovering { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(batch.phase, .preview)
        batch.run()
        for _ in 0..<350 where batch.phase != .done { try await Task.sleep(nanoseconds: 10_000_000) }
        let d = try XCTUnwrap(batch.diagnostics)
        XCTAssertEqual(d.discovered, 4)
        XCTAssertEqual(d.successful, 2)
        XCTAssertEqual(d.exactDuplicates, 1)
        XCTAssertEqual(d.potentialDuplicates, 1)
        XCTAssertEqual(d.failed, 1)
        XCTAssertEqual(d.fieldsPresent["arxiv"], 2)
        XCTAssertEqual(d.requiringReview, 2)
        XCTAssertEqual(d.missingWebsite, 2)
        XCTAssertFalse(String(decoding: try d.json(), as: UTF8.self).contains("Protected fixture"))
        let records = try await store.records()
        let item = try XCTUnwrap(records.first)
        var partial = item.metadata
        partial.pendingFields = ["arxiv"]
        try await store.update(item, metadata: partial, reading: .reading)
        let result = try await store.records()
        XCTAssertEqual(result.first { $0.id == item.id }?.verified, false)
    }
}

extension LibraryTests {
    func testBibTeXValidationPreservationScopesAndCollisions() async throws {
        let store = try LibraryStore(root: root)
        var m = Metadata()
        m[.type] = "Preprint"
        m[.title] = #"A {LHCb} sample with \LaTeX{} & noise"#
        m.authors = ["Lee, A.", "García, M."]
        m[.citationKey] = "Original:Key"
        _ = try await store.insert(m, reading: .unread)
        let raw = #"@misc(private2, title={{Case} and \{literal\}}, year=2024)"#
        var n = Metadata()
        n[.type] = "Analysis note"
        n[.bibtex] = raw
        _ = try await store.insert(n, reading: .unread)
        let items = try await store.records()
        let publications = try BibTeX.export(items, explicitSelection: false)
        XCTAssertTrue(publications.contains("Original:Key"))
        XCTAssertTrue(publications.contains(#"\LaTeX{} \& noise"#))
        XCTAssertTrue(publications.contains("Lee, A. and García, M."))
        XCTAssertFalse(publications.contains("private2"))
        XCTAssertTrue(try BibTeX.export(items, explicitSelection: true).contains(raw))
        XCTAssertThrowsError(try BibTeX.export(items + items, explicitSelection: true))
        for malformed in ["@misc{key,title={unterminated}", "@misc{k,title={A} title={B}}", "@misc{x,title={X}} trailing", "@misc{x,title={A},title={B}}"] {
            XCTAssertThrowsError(try BibTeX.key(in: malformed))
        }
        var pending = try XCTUnwrap(items.first { $0.metadata.category == .publications })
        pending.metadata.pendingFields = ["title"]
        XCTAssertFalse(try BibTeX.entry(for: pending).source.contains("noise"))
    }

    func testSyntheticVaultExclusiveWritesAndEncodedURI() async throws {
        let store = try LibraryStore(root: root)
        var m = Metadata()
        m[.title] = "A {{doi}} title"
        _ = try await store.insert(m, reading: .unread)
        let records = try await store.records()
        let item = try XCTUnwrap(records.first)
        let vault = directory.appendingPathComponent("Synthetic Vault", isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        let note = vault.appendingPathComponent("η #1 & 2.md")
        let path = try VaultNotes.create(note, in: vault, template: "# {{title}}\n{{pdf}}", item: item, pdf: source)
        XCTAssertEqual(path, note.lastPathComponent)
        let bytes = try Data(contentsOf: note)
        XCTAssertTrue(String(decoding: bytes, as: UTF8.self).contains("A {{doi}} title"))
        XCTAssertThrowsError(try VaultNotes.create(note, in: vault, template: "Replace", item: item, pdf: nil))
        XCTAssertEqual(try Data(contentsOf: note), bytes)
        let uri = try VaultNotes.uri(for: VaultNotes.existing(path, in: vault))
        XCTAssertTrue(uri.absoluteString.hasPrefix("obsidian://open?path=%2F"))
        XCTAssertTrue(uri.absoluteString.contains("%23"))
        XCTAssertEqual(URLComponents(url: uri, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, note.standardizedFileURL.path)
        let outside = directory.appendingPathComponent("outside.md")
        try Data("outside".utf8).write(to: outside)
        let alias = vault.appendingPathComponent("linked.md")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: outside)
        XCTAssertThrowsError(try VaultNotes.relative(alias, in: vault))
        XCTAssertThrowsError(try VaultNotes.existing("../outside.md", in: vault))
    }
}

extension LibraryTests {
    @MainActor
    func testPerformanceAndCancellationOfSyntheticFolderImport() async throws {
        let store = try LibraryStore(root: root)
        let folder = directory.appendingPathComponent("Performance input")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        var bytes = 0
        for i in 0..<100 {
            try fixture([["Title: Synthetic detector \(i)", "LHCb-ANA-2026-\(1000 + i)", "Abstract", "A fictional overview."], ["2 Methods", "Synthetic measurement."]])
            let input = folder.appendingPathComponent("\(i).pdf")
            try FileManager.default.moveItem(at: source, to: input)
            bytes += try input.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        }
        let batch = BatchImport(store: store, sources: [folder])
        for _ in 0..<200 where batch.phase == .discovering { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(batch.discovery.files.count, 100)
        batch.run()
        var ticks = 0
        var maxGap = 0.0
        var previous = Date()
        for _ in 0..<3000 where batch.working {
            try await Task.sleep(nanoseconds: 10_000_000)
            let now = Date()
            maxGap = max(maxGap, now.timeIntervalSince(previous))
            previous = now
            ticks += 1
        }
        let d = try XCTUnwrap(batch.diagnostics)
        print("RL-PERF documents=100 pages=200 bytes=\(bytes) import_seconds=\(d.processingSeconds) main_actor_ticks=\(ticks) max_tick_gap_ms=\(maxGap * 1000)")
        XCTAssertEqual(d.successful, 100)
        XCTAssertGreaterThan(ticks, 0)
        let cancel = BatchImport(store: store, sources: [folder])
        for _ in 0..<200 where cancel.phase == .discovering { try await Task.sleep(nanoseconds: 5_000_000) }
        cancel.run()
        cancel.cancel()
        for _ in 0..<200 where cancel.working { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(cancel.cancelled)
        XCTAssertEqual(cancel.diagnostics?.unprocessed, 100)
        let rows = try await store.records()
        XCTAssertEqual(rows.count, 100)
        let files = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("PDFs").path)
        XCTAssertEqual(files.count, 100)
    }
}

extension LibraryTests {
    func testPublicationRecoveryRetainsCommittedFileAndRollbackLeavesNoPublishedFile() async throws {
        try fixture([["Synthetic rollback"]])
        let store = try LibraryStore(root: root)
        let control = try SQLite(at: root.appendingPathComponent("library.sqlite"), create: false)
        let final = root.appendingPathComponent("PDFs/" + (try PDFExtraction.hash(source)) + ".pdf")
        let abandoned = root.appendingPathComponent("PDFs/.incoming-\(UUID()).pdf")
        do {
            let draft = try await store.prepare(source)
            try control.execute("CREATE TRIGGER fail BEFORE INSERT ON materials BEGIN SELECT RAISE(ABORT, 'synthetic'); END")
            do { _ = try await store.insert(Metadata(), reading: .unread, draft: draft); XCTFail("Expected failure") } catch {}
            XCTAssertFalse(FileManager.default.fileExists(atPath: final.path))
            try control.execute("DROP TRIGGER fail")
            _ = try await store.insert(Metadata(), reading: .unread, draft: draft)
            // Leave a second staging link to simulate process exit immediately after COMMIT.
            XCTAssertEqual(link(final.path, abandoned.path), 0)
        }
        _ = try LibraryStore(root: root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: final.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: abandoned.path))
    }
}

extension LibraryTests {
    func testLayoutTitleUsesProminentFrontMatterLine() throws {
        var bounds = CGRect(x: 0, y: 0, width: 500, height: 750)
        let pdf = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &bounds, nil))
        pdf.beginPDFPage(nil)
        for (index, pair) in [("Synthetic meeting proceedings", 9), ("A geometric alignment study", 24),
                             ("Authors: Lin Example", 12), ("Abstract", 12), ("Fictional data.", 12)].enumerated() {
            let font = CTFontCreateWithName("Helvetica" as CFString, CGFloat(pair.1), nil)
            let text = NSAttributedString(string: pair.0, attributes: [.font: font])
            pdf.textPosition = CGPoint(x: 20, y: 650 - index * 40)
            CTLineDraw(CTLineCreateWithAttributedString(text), pdf)
        }
        pdf.endPDFPage()
        pdf.closePDF()
        let m = try PDFExtraction.inspect(source).metadata
        XCTAssertEqual(m[.title], "A geometric alignment study")
        XCTAssertEqual(m.origins["title"], .layout)
    }
}

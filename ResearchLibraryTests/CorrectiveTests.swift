import AppKit
import CoreText
import PDFKit
import XCTest
@testable import ResearchLibrary

extension LibraryTests {
    @MainActor func testCorrectiveOpeningPagesAndOCRBenchmarks() async throws {
        var ticks = [Date()]
        let heartbeat = Task { while !Task.isCancelled { try await Task.sleep(for: .milliseconds(20)); ticks.append(Date()) } }
        defer { heartbeat.cancel() }
        var results: [String: [Int]] = [:]
        for sample in RepairCorpus.cases {
            try RepairCorpus.write(sample, to: source)
            let start = Date()
            let url = try XCTUnwrap(source)
            let extraction = try await Task.detached { try PDFExtraction.inspect(url) }.value
            let m = extraction.metadata
            var score = results[sample.type] ?? [0, 0, 0, 0, 0]
            score[0] += 1
            score[m[.title].isEmpty ? 3 : (m[.title] == sample.title ? 1 : 2)] += 1
            if m.typeName == sample.type { score[4] += 1 }
            results[sample.type] = score
            XCTAssertEqual(m[.title], sample.title, sample.name)
            XCTAssertEqual(m.typeName, sample.type, sample.name)
            if sample.name == "book" {
                XCTAssertEqual(m.origins["title"], .ocr)
                XCTAssertEqual(extraction.ocrPages, [1])
                XCTAssertTrue(extraction.openingText.contains("Particle Detectors"))
                XCTAssertEqual(m[.edition], "Second Edition")
                XCTAssertEqual(m.authors, ["Claus Grupen", "Boris Shwartz"])
                print("RL041 OCR pages=\(extraction.pageCount) ms=\(Int(Date().timeIntervalSince(start)*1000))")
            }
            if sample.name == "book-late" { XCTAssertEqual(m.titleCandidates?.first?.page, 4) }
            if sample.name == "unresolved" {
                let draft = try await LibraryStore(root: root).prepare(url)
                XCTAssertTrue(draft.extraction.metadata[.title].isEmpty)
            }
        }
        ticks.append(Date())
        print("RL041 benchmark [total,correct,incorrect,unresolved,classification] \(results) heartbeat=\(ticks.count) maxGapMs=\(zip(ticks.dropFirst(),ticks).map { $0.timeIntervalSince($1)*1000 }.max() ?? 0)")
    }

    func testTypesetScientificScriptsAndMultilingualDegreeCover() throws {
        var bounds = CGRect(x: 0, y: 0, width: 580, height: 760)
        let pdf = try XCTUnwrap(CGContext(source as CFURL, mediaBox: &bounds, [kCGPDFContextTitle: "thesis.dvi"] as CFDictionary))
        pdf.beginPDFPage(nil)
        func draw(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat) -> CGFloat {
            let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
            pdf.textPosition = CGPoint(x: x, y: y); CTLineDraw(line, pdf)
            return x + CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        }
        _ = draw("Université des sciences", x: 100, y: 680, size: 20)
        _ = draw("École doctorale", x: 110, y: 645, size: 16)
        var x = draw("Measurements of X", x: 68, y: 494, size: 26)
        _ = draw("0", x: x, y: 504, size: 15)
        x = draw("s", x: x, y: 485, size: 15)
        x = draw(" in matter", x: x + 3, y: 494, size: 26)
        _ = draw("1", x: x + 8, y: 504, size: 15) // A title footnote, distinct from the scientific scripts.
        _ = draw("Docteur en sciences", x: 135, y: 390, size: 14)
        pdf.endPDFPage(); pdf.closePDF()
        let m = try PDFExtraction.inspect(source).metadata
        XCTAssertEqual(m.kind, .thesis)
        XCTAssertEqual(m[.title], "Measurements of Xₛ⁰ in matter")
    }

    func testGronauRealPDFAndINSPIRECitation() async throws {
        guard let path = ProcessInfo.processInfo.environment["RESEARCHLIBRARY_PUBLIC_FIXTURES"],
              ProcessInfo.processInfo.environment["RESEARCHLIBRARY_VERIFY_PUBLIC_CATALOG"] == "1" else { throw XCTSkip("Opt-in public PDF and INSPIRE benchmark.") }
        let m = try PDFExtraction.inspect(URL(fileURLWithPath: path).appendingPathComponent("rl041-gronau.pdf")).metadata
        XCTAssertEqual(m[.title], "A precise sum rule among four B → Kπ CP asymmetries")
        XCTAssertEqual(m.authors, ["Michael Gronau"])
        XCTAssertEqual(m[.arxiv], "hep-ph/0508047v3")
        XCTAssertEqual(m[.pdfVersion], "arXiv v3")
        XCTAssertEqual(m[.reportNumber], "SLAC-PUB-11380")
        let catalog = PublicCatalog()
        var expected = m; expected[.inspire] = "688948"; expected[.doi] = "10.1016/j.physletb.2005.09.014"
        let routes = PublicIdentifier.options(expected, includePending: false)
        XCTAssertEqual(Set(routes.map(\.field)), [.arxiv, .doi, .inspire, .reportNumber, .title])
        for id in routes {
            let proposal: CatalogProposal
            do {
                proposal = try await catalog.fetch(id)
            } catch {
                XCTFail("Gronau lookup via \(id.field.label) failed: \(error)")
                continue
            }
            XCTAssertEqual(proposal.metadata.kind, .journal)
            XCTAssertEqual(proposal.metadata[.year], "2005")
            XCTAssertEqual(proposal.metadata[.journal], "Phys.Lett.B")
            XCTAssertEqual(proposal.metadata[.volume], "627")
            XCTAssertEqual(proposal.metadata[.pages], "82–88")
            XCTAssertEqual(proposal.metadata[.inspire], "688948")
            XCTAssertEqual(try BibTeX.key(in: proposal.metadata[.bibtex]), "Gronau:2005kz")
            let merged = proposal.apply(Set(proposal.keys(for: m)), to: m)
            XCTAssertEqual(merged[.arxiv], "hep-ph/0508047v3")
            XCTAssertEqual(merged[.pdfVersion], "arXiv v3")
            if id.field == .inspire, let output = ProcessInfo.processInfo.environment["RESEARCHLIBRARY_BIB_OUTPUT"] {
                let store = try LibraryStore(root: root)
                _ = try await store.insert(merged, reading: .unread)
                let exported = try BibTeX.export(await store.records(), explicitSelection: true)
                XCTAssertEqual(exported.trimmingCharacters(in: .whitespacesAndNewlines),
                               proposal.metadata[.bibtex].trimmingCharacters(in: .whitespacesAndNewlines))
                try exported.write(to: URL(fileURLWithPath: output).appendingPathComponent("authoritative.bib"),
                                   atomically: true, encoding: .utf8)
            }
            print("RL041 authoritative \(id.field.rawValue) \(proposal.metadata[.bibtex].utf8.count) bytes")
        }
    }

    func testRepairPreservesOwnershipAndRollsBackStaleBatch() async throws {
        let store = try LibraryStore(root: root)
        var records: [Material] = []
        for sample in [RepairCorpus.cases[0], RepairCorpus.cases[2]] {
            try RepairCorpus.write(sample, to: source)
            let draft = try await store.prepare(source)
            var m = draft.extraction.metadata
            m[.title] = "sample.dvi"; m.origins["title"] = .embedded
            m.tags = ["keep"]; m.collections = ["A/B"]; m[.notePath] = "research note.md"; m[.vault] = "legacy-vault"
            m.pendingFields = ["title"]
            let id = try await store.insert(m, reading: .reading, draft: draft)
            // Recreate an untouched v0.4 candidate with its stored PDF provenance.
            let conn = try SQLite(at: root.appendingPathComponent("library.sqlite"), create: false)
            try conn.execute("UPDATE materials SET metadata_json=? WHERE id=?", [String(decoding: try JSONEncoder().encode(m), as: UTF8.self), id.uuidString])
            records.append(try await store.records().first { $0.id == id }!)
        }
        let a = try await store.previewRepair(records[0], mode: .metadata)
        let b = try await store.previewRepair(records[1], mode: .title)
        XCTAssertTrue(a.selected.contains("title")); XCTAssertEqual(b.selected, ["title"])
        try await store.update(b.item, metadata: b.item.metadata, reading: .finished, confirmReview: false)
        do { try await store.applyRepairs([a, b]); XCTFail("Stale batch must roll back") } catch {}
        var rows = try await store.records()
        XCTAssertEqual(rows.first { $0.id == a.id }?.metadata[.title], "sample.dvi")
        let current = try XCTUnwrap(rows.first { $0.id == b.id })
        let retry = try await store.previewRepair(current, mode: .title)
        let changedFile = try XCTUnwrap(store.pdfURL(for: current))
        let originalBytes = try Data(contentsOf: changedFile)
        try Data("changed while preview was open".utf8).write(to: changedFile, options: .atomic)
        do { try await store.applyRepairs([a, retry]); XCTFail("Changed attachment must roll back the batch") } catch {}
        rows = try await store.records()
        XCTAssertEqual(rows.first { $0.id == a.id }?.metadata[.title], "sample.dvi")
        try originalBytes.write(to: changedFile, options: .atomic)
        let restored = try await store.previewRepair(current, mode: .title)
        try await store.applyRepairs([a, restored])
        rows = try await LibraryStore(root: root).records()
        for before in records {
            let after = try XCTUnwrap(rows.first { $0.id == before.id })
            XCTAssertEqual(after.hash, before.hash); XCTAssertEqual(after.pdfPath, before.pdfPath)
            XCTAssertEqual(after.metadata[.notePath], before.metadata[.notePath]); XCTAssertEqual(after.metadata[.vault], before.metadata[.vault])
            XCTAssertEqual(after.metadata.tags, before.metadata.tags); XCTAssertEqual(after.metadata.collections, before.metadata.collections)
            XCTAssertEqual(after.reading, before.id == b.id ? .finished : .reading)
            var edited = after.metadata; edited[.title] = "My confirmed wording"
            try await store.update(after, metadata: edited, reading: after.reading)
            let saved = try await store.records().first { $0.id == after.id }!
            let protected = try await store.previewRepair(saved, mode: .title)
            XCTAssertFalse(protected.selected.contains("title"))
        }
    }

    func testManagedNoteRoundTripIdentityAndWrongVaultRoot() async throws {
        let store = try LibraryStore(root: root)
        let vault = directory.appendingPathComponent("New Vault", isDirectory: true)
        let sub = vault.appendingPathComponent("Subtree")
        for f in [vault.appendingPathComponent(".obsidian"), sub] { try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true) }
        XCTAssertThrowsError(try VaultNotes.validateRoot(sub))
        var m = Metadata(); m[.title] = "Ω & Δ"; m[.type] = "Analysis note"
        let id = try await store.insert(m, reading: .reading)
        let item = try await store.records()[0]
        let target = sub.appendingPathComponent("Ω # + &.md")
        try await store.linkManaged(item, vault: vault, target: target, create: true, template: VaultNotes.defaultTemplate)
        let doc = try String(contentsOf: target, encoding: .utf8)
        let catalog = try await store.setting("catalog_id")!
        XCTAssertTrue(doc.contains(NoteFiles.recordURL(id, catalog: catalog).absoluteString))
        let moved = sub.appendingPathComponent("Moved Ω.md")
        try FileManager.default.moveItem(at: target, to: moved)
        let linked = try await store.records()[0]
        let located = try await store.locateManagedNote(linked, vault: vault)
        XCTAssertEqual(located, moved)
        XCTAssertEqual(URLComponents(url: try VaultNotes.uri(for: moved), resolvingAgainstBaseURL: false)?.queryItems?.first?.value, moved.path)
        let after = try await store.records()[0]
        XCTAssertEqual(after.id, id); XCTAssertEqual(after.metadata[.notePath], "Subtree/Moved Ω.md")
        XCTAssertFalse(after.reviewReasons.contains { $0.contains("DOI") || $0.contains("BibTeX") })
        let legacy = "---\nlibrary_id: \"" + id.uuidString + "\"\n---\nMy original research notes.\n"
        try legacy.write(to: moved, atomically: true, encoding: .utf8)
        try await store.linkManaged(after, vault: vault, target: moved, create: false, template: "")
        let adopted = try String(contentsOf: moved, encoding: .utf8)
        XCTAssertTrue(adopted.contains("researchlibrary_uri: \"\(NoteFiles.linkScheme)://open?id=" + id.uuidString))
        XCTAssertTrue(adopted.hasSuffix("My original research notes.\n"))
    }

    func testTypedBibTeXExportAndKeyCollisionsOnSave() async throws {
        let store = try LibraryStore(root: root)
        for (i, pair) in [(MaterialType.journal, "article"), (.preprint, "misc"), (.book, "book"), (.chapter, "incollection"), (.thesis, "mastersthesis"), (.thesis, "phdthesis"), (.proceedings, "inproceedings"), (.report, "techreport")].enumerated() {
            var m = Metadata(); m[.type] = pair.0.rawValue; m[.degree] = i == 4 ? "Master of Science" : "Doctor of Philosophy"
            m[.title] = #"Optical {CP} response & 10% background in $B_s^0$ and Bₛ⁰ → K^{±}π^{∓}π⁰"#; m[.citationKey] = "Fixture" + String(i)
            m.authors = ["Example, Ada", "Sample, Ben"]; m[.year] = "2021"
            m[.journal] = pair.0 == .journal ? "Synthetic Journal" : ""; m[.publisher] = "Example Press"; m[.institution] = "Example University"; m[.bookTitle] = "Proceedings of the Synthetic Workshop"
            _ = try await store.insert(m, reading: .unread)
            let item = try await store.records().first { $0.metadata[.citationKey] == m[.citationKey] }!
            XCTAssertTrue(try BibTeX.entry(for: item).source.hasPrefix("@" + pair.1 + "{"))
        }
        let items = try await store.records()
        var duplicate = items[1].metadata; duplicate[.citationKey] = items[0].metadata[.citationKey]
        do { try await store.update(items[1], metadata: duplicate, reading: .reading); XCTFail("Collision accepted") } catch {}
        if let dir = ProcessInfo.processInfo.environment["RESEARCHLIBRARY_BIB_OUTPUT"] {
            try BibTeX.export(items, explicitSelection: true).write(to: URL(fileURLWithPath: dir).appendingPathComponent("generated.bib"), atomically: true, encoding: .utf8)
        }
    }
}

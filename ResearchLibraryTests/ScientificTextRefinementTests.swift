import AppKit
import CoreText
import Foundation
import PDFKit
import WebKit
import XCTest
@testable import ResearchLibrary

final class ScientificTextRefinementTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("RL-V1RC2-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temp)
    }

    // MARK: - Helpers for Synthetic Scientific PDFs

    private func makePDF(name: String, embeddedTitle: String? = nil, raster: Bool = false, draw: (CGContext) -> Void) throws -> URL {
        let url = temp.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        var attrs: [String: Any] = [:]
        if let embeddedTitle { attrs[kCGPDFContextTitle as String] = embeddedTitle }
        let pdf = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, attrs as CFDictionary))
        pdf.beginPDFPage(nil)
        if raster {
            let bmp = try XCTUnwrap(CGContext(data: nil, width: 1224, height: 1584, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            bmp.scaleBy(x: 2, y: 2)
            bmp.setFillColor(CGColor(gray: 1, alpha: 1))
            bmp.fill(box)
            bmp.setFillColor(CGColor(gray: 0, alpha: 1))
            draw(bmp)
            if let img = bmp.makeImage() { pdf.draw(img, in: box) }
        } else {
            pdf.setFillColor(CGColor(gray: 0, alpha: 1))
            draw(pdf)
        }
        pdf.endPDFPage()
        pdf.closePDF()
        return url
    }

    @discardableResult
    private func drawLine(_ ctx: CGContext, _ text: String, x: CGFloat, y: CGFloat, size: CGFloat, fontName: String = "Helvetica") -> CGFloat {
        let font = CTFontCreateWithName(fontName as CFString, size, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        ctx.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, ctx)
        return x + CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    private func drawCentered(_ ctx: CGContext, _ text: String, y: CGFloat, size: CGFloat, fontName: String = "Helvetica") {
        let font = CTFontCreateWithName(fontName as CFString, size, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        ctx.textPosition = CGPoint(x: max(36, (612 - w) / 2), y: y)
        CTLineDraw(line, ctx)
    }

    // MARK: - 1. Journal Headers Rejected & Parsed as Journal Article

    func testJournalCitationBannersAreRejectedAsTitlesAndParsedIntoJournalMetadata() throws {
        let banners = [
            "PHYSICAL REVIEW D 102, 112012 (2020)",
            "PHYSICAL REVIEW LETTERS 115, 072001 (2015)",
            "Phys. Rev. D 98, 032004 (2018)",
            "Physics Letters B 810 (2020) 135800",
            "JHEP 06 (2016) 092",
            "Eur. Phys. J. C (2021) 81:450",
            "Published in Phys. Rev. D102 (2020) 112012"
        ]
        for banner in banners {
            XCTAssertTrue(TitleEvidence.rejected(banner), "Journal banner must be rejected as title: \(banner)")
            XCTAssertNotNil(FrontPageMetadata.parseJournalBanner(banner), "Journal banner should parse: \(banner)")
        }

        let noteLines = ["Calibration log", "Abstract", "A brief observation.", "References", "PHYSICAL REVIEW D 102, 112012 (2020)"]
        var note = Metadata()
        FrontPageMetadata.apply(to: &note, lines: PDFExtraction.frontMatter(noteLines.joined(separator: "\n")), pages: [noteLines.joined(separator: "\n")])
        XCTAssertTrue(note[.journal].isEmpty)
        XCTAssertFalse(note.kind == .journal)

        let prose = "Published in two volumes, the data support this result."
        for footer in ["Published in Phys. Rev. D102 (2020) 112012", "© 2020 CERN", "†Full author list given at the end of the paper."] {
            var material = Metadata()
            let front = ["Abstract", prose, "The limit is 0.24.", footer].joined(separator: "\n")
            FrontPageMetadata.apply(to: &material, lines: [], pages: [front, "Unheaded introduction text."])
            XCTAssertEqual(material[.abstract], prose + "\nThe limit is 0.24.")
        }

        let parsedPRD = try XCTUnwrap(FrontPageMetadata.parseJournalBanner("PHYSICAL REVIEW D 102, 112012 (2020)"))
        XCTAssertEqual(parsedPRD.journal, "Physical Review D")
        XCTAssertEqual(parsedPRD.volume, "102")
        XCTAssertEqual(parsedPRD.pages, "112012")
        XCTAssertEqual(parsedPRD.year, "2020")

        let url = try makePDF(name: "prd-102-112012.pdf", embeddedTitle: "First observation of the decay Lb -> etac(1S) p K-") { ctx in
            drawCentered(ctx, "PHYSICAL REVIEW D 102, 112012 (2020)", y: 745, size: 12, fontName: "Helvetica-Bold")
            var x = drawLine(ctx, "First observation of the decay ", x: 85, y: 690, size: 17, fontName: "Helvetica-Bold")
            x = drawLine(ctx, "Λ", x: x, y: 690, size: 17, fontName: "Helvetica-Bold")
            _ = drawLine(ctx, "0", x: x, y: 697, size: 11, fontName: "Helvetica-Bold")
            x = drawLine(ctx, "b", x: x, y: 685, size: 11, fontName: "Helvetica-Bold")
            x = drawLine(ctx, " → η", x: x + 2, y: 690, size: 17, fontName: "Helvetica-Bold")
            x = drawLine(ctx, "c", x: x, y: 685, size: 11, fontName: "Helvetica-Bold")
            x = drawLine(ctx, "(1S)pK", x: x + 1, y: 690, size: 17, fontName: "Helvetica-Bold")
            _ = drawLine(ctx, "−", x: x, y: 697, size: 11, fontName: "Helvetica-Bold")
            drawCentered(ctx, "R. Aaij et al.", y: 650, size: 11)
            drawCentered(ctx, "(LHCb Collaboration)", y: 634, size: 10)
            drawLine(ctx, "DOI: 10.1103/PhysRevD.102.112012", x: 72, y: 590, size: 9)
            drawLine(ctx, "Abstract", x: 72, y: 555, size: 11, fontName: "Helvetica-Bold")
            drawLine(ctx, "First observation of a charmless beauty baryon decay.", x: 72, y: 535, size: 10)
        }
        let m = try PDFExtraction.inspect(url).metadata
        XCTAssertEqual(m[.title], "First observation of the decay Λ_{b}⁰ → η_{c}(1S)pK⁻")
        XCTAssertFalse(m[.title].contains("PHYSICAL REVIEW"))
        XCTAssertEqual(m.kind, .journal)
        XCTAssertEqual(m[.journal], "Physical Review D")
        XCTAssertEqual(m[.volume], "102")
        XCTAssertEqual(m[.pages], "112012")
        XCTAssertEqual(m[.year], "2020")
        XCTAssertEqual(m[.doi], "10.1103/PhysRevD.102.112012")
    }

    // MARK: - 2. Multiline Math, Antiparticle Bars, Charges, Scanned Covers & Corrupted Fonts

    func testMultilineMathAntiparticleBarsAndScannedJournalCovers() throws {
        // EPJC banner + combining bar B̄⁰ → D⁺π⁻π⁰ (verifies PDFKit glyph-map fix prevents truncation)
        let epjc = try makePDF(name: "epjc-bar.pdf") { ctx in
            drawCentered(ctx, "Eur. Phys. J. C (2021) 81:450", y: 750, size: 12, fontName: "Helvetica-Bold")
            drawCentered(ctx, "Amplitude analysis of B̄⁰ → D⁺π⁻π⁰ transitions", y: 690, size: 19, fontName: "Helvetica-Bold")
            drawCentered(ctx, "K. Author", y: 655, size: 12)
            drawLine(ctx, "Abstract", x: 72, y: 620, size: 11, fontName: "Helvetica-Bold")
            drawLine(ctx, "Amplitude study.", x: 72, y: 600, size: 10)
        }
        let epjcMeta = try PDFExtraction.inspect(epjc).metadata
        XCTAssertEqual(epjcMeta[.title], "Amplitude analysis of B̄⁰ → D⁺π⁻π⁰ transitions")
        XCTAssertEqual(epjcMeta.kind, .journal)

        // PLB banner + √s = 13 TeV continuation + draft embedded title
        let plb = try makePDF(name: "plb-sqrt.pdf", embeddedTitle: "Journal Paper Final v3") { ctx in
            drawCentered(ctx, "Physics Letters B 810 (2020) 135800", y: 750, size: 12, fontName: "Helvetica-Bold")
            drawCentered(ctx, "Precision study of CP violation in charm decays", y: 690, size: 19, fontName: "Helvetica-Bold")
            drawCentered(ctx, "at √s = 13 TeV", y: 662, size: 19, fontName: "Helvetica-Bold")
            drawCentered(ctx, "M. Example and J. Sample", y: 625, size: 12)
            drawLine(ctx, "Abstract", x: 72, y: 590, size: 11, fontName: "Helvetica-Bold")
            drawLine(ctx, "Measurement at 13 TeV.", x: 72, y: 570, size: 10)
        }
        let plbMeta = try PDFExtraction.inspect(plb).metadata
        XCTAssertEqual(plbMeta[.title], "Precision study of CP violation in charm decays at √s = 13 TeV")
        XCTAssertEqual(plbMeta.kind, .journal)

        // Single PUA glyph in title MUST reject PUA, trigger OCR, and NEVER pick PHYSICAL REVIEW D banner
        let pua = try makePDF(name: "prd-single-pua.pdf") { ctx in
            drawCentered(ctx, "PHYSICAL REVIEW D 102, 112012 (2020)", y: 745, size: 12, fontName: "Helvetica-Bold")
            drawCentered(ctx, "Observation of exotic baryon \u{E010} decays", y: 690, size: 18, fontName: "Helvetica-Bold")
            drawLine(ctx, "DOI: 10.1103/PhysRevD.102.112012", x: 72, y: 615, size: 9)
        }
        let puaMeta = try PDFExtraction.inspect(pua).metadata
        XCTAssertFalse(puaMeta[.title].localizedCaseInsensitiveContains("PHYSICAL REVIEW"))
        XCTAssertFalse(ScientificText.hasCorruptedGlyphs(puaMeta[.title]))
        XCTAssertEqual(puaMeta.kind, .journal)

        // Scanned journal cover
        let scanned = try makePDF(name: "scanned-prd.pdf", raster: true) { ctx in
            drawCentered(ctx, "PHYSICAL REVIEW D 104, 052002 (2021)", y: 745, size: 12, fontName: "Helvetica-Bold")
            drawCentered(ctx, "Angular analysis of semileptonic charm decays", y: 685, size: 22, fontName: "Helvetica-Bold")
            drawCentered(ctx, "in proton-proton collisions", y: 655, size: 22, fontName: "Helvetica-Bold")
            drawCentered(ctx, "By R. Sample", y: 615, size: 13)
        }
        let scannedMeta = try PDFExtraction.inspect(scanned).metadata
        XCTAssertTrue(scannedMeta[.title].localizedCaseInsensitiveContains("Angular analysis of semileptonic charm decays"))
        XCTAssertFalse(scannedMeta[.title].localizedCaseInsensitiveContains("PHYSICAL REVIEW"))
        XCTAssertEqual(scannedMeta.kind, .journal)
    }

    // MARK: - 3. Use as Title Selection Reconstruction & Region Comparison

    func testPDFSelectionExtractionRestoresScriptsAndRegionComparisonReturnsBoth() throws {
        let url = try makePDF(name: "selection-scripts.pdf") { ctx in
            var x = drawLine(ctx, "First observation of the decay ", x: 85, y: 690, size: 17, fontName: "Helvetica-Bold")
            x = drawLine(ctx, "Λ", x: x, y: 690, size: 17, fontName: "Helvetica-Bold")
            _ = drawLine(ctx, "0", x: x, y: 697, size: 11, fontName: "Helvetica-Bold")
            x = drawLine(ctx, "b", x: x, y: 685, size: 11, fontName: "Helvetica-Bold")
            x = drawLine(ctx, " → η", x: x + 2, y: 690, size: 17, fontName: "Helvetica-Bold")
            x = drawLine(ctx, "c", x: x, y: 685, size: 11, fontName: "Helvetica-Bold")
            x = drawLine(ctx, "(1S)pK", x: x + 1, y: 690, size: 17, fontName: "Helvetica-Bold")
            _ = drawLine(ctx, "−", x: x, y: 697, size: 11, fontName: "Helvetica-Bold")
        }
        let doc = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(doc.page(at: 0))
        let region = CGRect(x: 70, y: 675, width: 470, height: 42)
        let sel = try XCTUnwrap(page.selection(for: region))
        let extracted = ScientificText.extractSelection(sel, in: doc)
        XCTAssertEqual(extracted.reconstructed, "First observation of the decay Λ_{b}⁰ → η_{c}(1S)pK⁻")
        XCTAssertFalse(extracted.hasCorruptedGlyphs)

        let comparison = SelectedTitle.compareRegion(page, bounds: region, in: doc)
        XCTAssertEqual(comparison.pdfText, "First observation of the decay Λ_{b}⁰ → η_{c}(1S)pK⁻")
        XCTAssertFalse(comparison.ocrText.isEmpty)
        XCTAssertEqual(comparison.preferred, comparison.pdfText)
    }

    // MARK: - 4. Provider MathML/HTML-to-TeX & INSPIRE Abstract Preference

    func testProviderMathMLAndHTMLConvertToCanonicalTeXAndINSPIREPrefersTeXAbstract() throws {
        // Crossref MathML exact PRD 102, 112012 title
        let crPRD = #"""
        {"message":{"DOI":"10.1103/PhysRevD.102.112012","type":"journal-article","title":["First observation of the decay <mml:math xmlns:mml=\"http://www.w3.org/1998/Math/MathML\" display=\"inline\"><mml:msubsup><mml:mi mathvariant=\"normal\">Λ</mml:mi><mml:mi>b</mml:mi><mml:mn>0</mml:mn></mml:msubsup><mml:mo>→</mml:mo><mml:msub><mml:mi>η</mml:mi><mml:mi>c</mml:mi></mml:msub><mml:mo stretchy=\"false\">(</mml:mo><mml:mn>1</mml:mn><mml:mi>S</mml:mi><mml:mo stretchy=\"false\">)</mml:mo><mml:mi>p</mml:mi><mml:msup><mml:mi>K</mml:mi><mml:mo>−</mml:mo></mml:msup></mml:math>"],"container-title":["Physical Review D"],"published":{"date-parts":[[2020,12,17]]}}}
        """#
        let prd = try PublicCatalog().crossref(Data(crPRD.utf8), id: PublicIdentifier(.doi, "10.1103/physrevd.102.112012"))
        XCTAssertEqual(prd.metadata[.title], #"First observation of the decay $\Lambda_b^0 \to \eta_c(1S)pK^-$"#)

        // MathML mover (bar), msqrt, HTML sub/sup
        let crRich = #"""
        {"message":{"DOI":"10.1007/JHEP01(2021)001","type":"journal-article","title":["Measurement of <mml:math><mml:mover><mml:mi>B</mml:mi><mml:mo>¯</mml:mo></mml:mover><mml:msup><mml:mrow/><mml:mn>0</mml:mn></mml:msup><mml:mo>→</mml:mo><mml:msub><mml:mi>P</mml:mi><mml:mi>c</mml:mi></mml:msub><mml:mo>(</mml:mo><mml:mn>4312</mml:mn><mml:msup><mml:mo>)</mml:mo><mml:mo>+</mml:mo></mml:msup></mml:math> and <i>B</i><sub><i>s</i></sub><sup>0</sup> at <mml:math><mml:msqrt><mml:mi>s</mml:mi></mml:msqrt><mml:mo>=</mml:mo><mml:mn>13</mml:mn><mml:mtext> TeV</mml:mtext></mml:math>"],"container-title":["JHEP"],"published":{"date-parts":[[2021,1,1]]}}}
        """#
        let rich = try PublicCatalog().crossref(Data(crRich.utf8), id: nil)
        XCTAssertTrue(rich.metadata[.title].contains(#"\bar{B}^0 \to P_c(4312)^+"#))
        XCTAssertTrue(rich.metadata[.title].contains(#"$B_s^0$"#))
        XCTAssertTrue(rich.metadata[.title].contains(#"\sqrt{s} = 13\,\mathrm{TeV}"#))

        // INSPIRE abstract preference: arXiv structured TeX with < 0.24 inequality beats flattened APS
        let insJSON = #"""
        {"metadata":{"control_number":1808401,"titles":[{"title":"First observation of the decay $\\Lambda_b^0 \\to \\eta_c(1S) p K^-$","source":"arXiv"}],"dois":[{"value":"10.1103/PhysRevD.102.112012","material":"publication"}],"abstracts":[{"source":"APS","value":"Flattened APS abstract B(Lb)/B(Jpsi)<0.24 10-4 -0.19+0.22"},{"source":"arXiv","value":"A study of $\\Lambda_b^0 \\to \\eta_c(1S) p K^-$ yields $(1.06\\pm0.16^{+0.22}_{-0.19})\\times 10^{-4}$ and \\begin{equation*}\\frac{\\mathcal{B}(A)}{\\mathcal{B}(B)} < 0.24\\end{equation*} at 90% CL."}],"document_type":["article"],"publication_info":[{"journal_title":"Phys.Rev.D","journal_volume":"102","artid":"112012","year":2020}]}}
        """#
        let ins = try PublicCatalog().inspire(Data(insJSON.utf8), id: nil)
        XCTAssertTrue(ins.metadata[.abstract].contains(#"\begin{equation*}\frac{\mathcal{B}(A)}{\mathcal{B}(B)} < 0.24\end{equation*}"#))
        XCTAssertTrue(ins.metadata[.abstract].contains(#"^{+0.22}_{-0.19}"#))
        XCTAssertFalse(ins.metadata[.abstract].contains("Flattened APS"))
    }

    // MARK: - 5. Inline Math Parser, Validation, Search & Obsidian Filename Sanitization

    func testInlineMathRenderingParserValidationSearchAndFilename() async throws {
        let texTitle = #"First observation of the decay $\Lambda_b^0 \to \eta_c(1S) p K^-$"#
        XCTAssertNil(ScientificText.validateTeX(texTitle))
        let runs = ScientificText.parseInlineMath(texTitle)
        XCTAssertFalse(runs.contains(where: \.isError))
        let renderedText = runs.map(\.text).joined()
        XCTAssertTrue(renderedText.contains("Λ"))
        XCTAssertTrue(renderedText.contains("η"))
        XCTAssertTrue(renderedText.contains("→"))
        XCTAssertTrue(runs.contains { $0.text == "b" && $0.script == .subscriptScript })
        XCTAssertTrue(runs.contains { $0.text == "0" && $0.script == .superscript })
        XCTAssertTrue(runs.contains { $0.text == "c" && $0.script == .subscriptScript })
        XCTAssertTrue(runs.contains { $0.text == "−" && $0.script == .superscript })

        // Complex HEP notation: antiparticle bar, calligraphic B, sqrt(s), frac, charges
        let complex = #"$\mathcal{B}(\bar{B}_s^0 \to K^\pm \pi^\mp \pi^0)$ at $\sqrt{s} = 13\,\mathrm{TeV}$ with $P_c(4312)^+$"#
        XCTAssertNil(ScientificText.validateTeX(complex))
        let complexRuns = ScientificText.parseInlineMath(complex)
        XCTAssertFalse(complexRuns.contains(where: \.isError))
        let complexPlain = ScientificText.plainUnicode(complex)
        XCTAssertTrue(complexPlain.contains("ℬ"))
        XCTAssertTrue(complexPlain.contains("B\u{0304}"))
        XCTAssertTrue(complexPlain.contains("√s"))
        XCTAssertTrue(complexPlain.contains("13"))
        XCTAssertTrue(complexPlain.contains("TeV"))

        // Invalid / unbalanced TeX degrades gracefully and preserves source
        let invalid = #"Unbalanced decay $\Lambda_b^0 \to \eta_c"#
        XCTAssertNotNil(ScientificText.validateTeX(invalid))
        let invalidRuns = ScientificText.parseInlineMath(invalid)
        XCTAssertTrue(invalidRuns.contains(where: \.isError))
        XCTAssertTrue(invalidRuns.map(\.text).joined().contains(#"$\Lambda_b^0"#))

        // Search works by ordinary particle names, Unicode, and TeX in both catalog filter & FTS5
        let libDir = temp.appendingPathComponent("Lib")
        try FileManager.default.createDirectory(at: libDir, withIntermediateDirectories: true)
        let store = try LibraryStore(root: libDir)
        var m = Metadata()
        m[.title] = texTitle
        m[.abstract] = #"Measurement of $\mathcal{B}(\Lambda_b^0 \to \eta_c(1S) p K^-)$ and search for $P_c(4312)^+$."#
        let id = try await store.insert(m, reading: .reading)
        let rows = try await store.records()
        let item = try XCTUnwrap(rows.first)
        for q in ["Lambda_b", "eta_c", "Λb", "ηc", "\\Lambda_b", "1S", "K-"] {
            XCTAssertTrue(item.matches(q), "Catalog quick filter should match '\(q)'")
        }
        let fts = FullTextIndex(catalog: "test", root: store.root, cache: temp.appendingPathComponent("SearchCache"))
        _ = try fts.update(rows, store: store)
        for q in ["Lambda_b", "eta_c", "4312", "observation"] {
            XCTAssertEqual(try fts.search(q).first?.document, id, "FTS5 should match '\(q)'")
        }

        // Clean Obsidian filename from TeX title (no raw $ or \)
        let base = NoteFiles.basename(texTitle)
        XCTAssertEqual(base, "First observation of the decay Λb⁰ → ηc(1S)pK⁻")
        XCTAssertFalse(base.contains("$"))
        XCTAssertFalse(base.contains("\\"))
    }

    // MARK: - 6. Auto-Match Recovery, Non-Destructive Batch Repair, BibTeX & Legacy Summary Preservation

    func testAutoMatchRecoveryBatchRepairBibTeXAndLegacySummaryPreservation() async throws {
        let pdfURL = try makePDF(name: "prd-repair.pdf") { ctx in
            drawCentered(ctx, "PHYSICAL REVIEW D 102, 112012 (2020)", y: 745, size: 12, fontName: "Helvetica-Bold")
            var x = drawLine(ctx, "First observation of the decay ", x: 85, y: 690, size: 17, fontName: "Helvetica-Bold")
            x = drawLine(ctx, "Λ", x: x, y: 690, size: 17, fontName: "Helvetica-Bold")
            _ = drawLine(ctx, "0", x: x, y: 697, size: 11, fontName: "Helvetica-Bold")
            x = drawLine(ctx, "b", x: x, y: 685, size: 11, fontName: "Helvetica-Bold")
            x = drawLine(ctx, " → η", x: x + 2, y: 690, size: 17, fontName: "Helvetica-Bold")
            x = drawLine(ctx, "c", x: x, y: 685, size: 11, fontName: "Helvetica-Bold")
            x = drawLine(ctx, "(1S)pK", x: x + 1, y: 690, size: 17, fontName: "Helvetica-Bold")
            _ = drawLine(ctx, "−", x: x, y: 697, size: 11, fontName: "Helvetica-Bold")
            drawLine(ctx, "DOI: 10.1103/PhysRevD.102.112012", x: 72, y: 615, size: 9)
        }
        let libRoot = temp.appendingPathComponent("RepairLib")
        try FileManager.default.createDirectory(at: libRoot, withIntermediateDirectories: true)
        let store = try LibraryStore(root: libRoot)
        let draft = try await store.prepare(pdfURL)

        // Simulate a legacy saved record from v1.0-rc where title was wrongly stored as "PHYSICAL REVIEW D 102, 112012 (2020)",
        // type was Unclassified, AND the user had a previously authored legacy `summary`.
        var broken = Metadata()
        broken[.title] = "PHYSICAL REVIEW D 102, 112012 (2020)"
        broken.origins["title"] = .layout
        broken.pendingFields = ["title"]
        broken[.doi] = "10.1103/PhysRevD.102.112012"
        broken[.summary] = "Preserved legacy user notes written in v0.4.2"
        broken.publicLookupAllowed = true
        let brokenID = try await store.insert(broken, reading: .reading, draft: draft, confirmed: true)
        // Simulate a legacy v1.0-rc persisted record whose title origin was `.layout` (not `.manual`)
        let legacyJSON = String(decoding: try JSONEncoder().encode(broken), as: UTF8.self)
        try await store.db.execute("UPDATE materials SET metadata_json=? WHERE id=?", [legacyJSON, brokenID.uuidString])
        let brokenRows = try await store.records()
        let savedBroken = try XCTUnwrap(brokenRows.first { $0.id == brokenID })

        // Non-destructive local batch repair (`identify`) heals broken header title + journal classification while preserving legacy summary
        let report = try await store.identify([savedBroken], apply: true, inspectVault: false)
        XCTAssertTrue(report[0].appliedFields.contains("title"))
        let repairedRows = try await store.records()
        let repaired = try XCTUnwrap(repairedRows.first { $0.id == brokenID })
        XCTAssertEqual(repaired.metadata[.title], "First observation of the decay Λ_{b}⁰ → η_{c}(1S)pK⁻")
        XCTAssertEqual(repaired.metadata.kind, .journal)
        XCTAssertEqual(repaired.metadata[.summary], "Preserved legacy user notes written in v0.4.2")

        // Auto-match recovery also works directly from a broken journal-header title when exact DOI is present
        var cand = Metadata()
        cand[.title] = #"First observation of the decay $\Lambda_b^0 \to \eta_c(1S) p K^-$"#
        cand[.doi] = "10.1103/PhysRevD.102.112012"
        cand[.collaboration] = "LHCb"
        cand[.year] = "2020"
        cand[.journal] = "Phys. Rev. D"
        cand[.type] = MaterialType.journal.rawValue
        cand[.citationKey] = "LHCb:2020kkc"
        cand[.bibtex] = #"@article{LHCb:2020kkc, collaboration={LHCb}, title={First observation of the decay $\Lambda_b^0 \to \eta_c(1S) p K^-$}, journal={Phys. Rev. D}, volume={102}, pages={112012}, year={2020}, doi={10.1103/PhysRevD.102.112012}}"#
        let prop = CatalogProposal(origin: .inspireCatalog, metadata: cand, bibliographyOrigin: .inspireCatalog, matchConfidence: .exact, matchScore: 1.0)
        let decision = AutoMatchEngine.evaluate(
            local: savedBroken.metadata,
            route: .exactIdentifier(.doi, "10.1103/physrevd.102.112012"),
            discovery: DiscoveryResult(outcome: .exact(prop), candidates: [prop], providerNotes: [], hadNetworkFailure: false),
            completedTop: prop
        )
        guard case .autoAccept(let accepted, _) = decision else {
            return XCTFail("Expected exact DOI auto-accept when local title was a rejected journal header, got \(decision.label)")
        }
        let defaults = accepted.defaults(for: savedBroken.metadata)
        XCTAssertTrue(defaults.contains("title"))
        let merged = accepted.apply(defaults, to: savedBroken.metadata)
        XCTAssertEqual(merged[.title], cand[.title])
        XCTAssertEqual(merged[.summary], "Preserved legacy user notes written in v0.4.2")

        // A researcher may confirm a field without retyping the PDF-extracted characters.
        // Confirming clears the pending field while retaining its extraction provenance.
        var confirmed = savedBroken
        confirmed.metadata.pendingFields = []
        XCTAssertFalse(accepted.defaults(for: confirmed.metadata).contains("title"))
        XCTAssertFalse(RepairProposal(item: confirmed, mode: .title, proposed: cand).selected.contains("title"))
        confirmed.metadata.pendingFields = nil
        XCTAssertFalse(accepted.defaults(for: confirmed.metadata).contains("title"))
        XCTAssertFalse(RepairProposal(item: confirmed, mode: .title, proposed: cand).selected.contains("title"))

        // Manual title MUST NEVER be overwritten by repair or catalog defaults
        try await store.confirmTitle("My Custom Manual Title", for: repaired)
        let manualRows = try await store.records()
        let manualRec = try XCTUnwrap(manualRows.first { $0.id == brokenID })
        XCTAssertFalse(accepted.defaults(for: manualRec.metadata).contains("title"))
        let repairProp = RepairProposal(item: manualRec, mode: .title, proposed: cand)
        XCTAssertFalse(repairProp.selected.contains("title"))
        XCTAssertEqual(repairProp.applying()[.title], "My Custom Manual Title")

        // BibTeX normalization cleans MathML into valid TeX and local generation handles canonical TeX titles cleanly
        let rawMathMLBib = #"@article{Test2020, author={Aaij, R.}, title={Decay <mml:math><mml:msubsup><mml:mi>Λ</mml:mi><mml:mi>b</mml:mi><mml:mn>0</mml:mn></mml:msubsup><mml:mo>→</mml:mo><mml:msub><mml:mi>η</mml:mi><mml:mi>c</mml:mi></mml:msub></mml:math>}, journal={Phys. Rev. D}, year={2020}}"#
        let normBib = try BibTeX.normalizeProvider(rawMathMLBib, metadata: cand, provider: .crossrefCatalog)
        XCTAssertTrue(normBib.source.contains(#"$\Lambda_b^0 \to \eta_c$"#))
        XCTAssertNil(BibTeX.fieldWarning(in: normBib.source))

        let generated = try BibTeX.generateEntry(from: cand, allowPending: true)
        XCTAssertTrue(generated.source.contains(#"$\Lambda_b^0 \to \eta_c(1S) p K^-$"#))
        XCTAssertNil(BibTeX.fieldWarning(in: generated.source))

        // Default new-note template omits My summary while custom {{summary}} templates keep working
        XCTAssertFalse(VaultNotes.defaultTemplate.contains("{{summary}}"))
        let vault = temp.appendingPathComponent("Vault")
        try FileManager.default.createDirectory(at: vault.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        let noteURL = vault.appendingPathComponent("NewNote.md")
        _ = try VaultNotes.create(noteURL, in: vault, template: VaultNotes.defaultTemplate, item: repaired, pdf: nil)
        let noteBody = try String(contentsOf: noteURL, encoding: .utf8)
        XCTAssertFalse(noteBody.contains("Preserved legacy user notes"))
    }

    func testNativeFormulaScopeAndUnsupportedSourceSurviveRendering() {
        XCTAssertEqual(ScientificText.plainUnicode(#"$\frac{a+b}{c+d}$"#), "(a + b)/(c + d)")
        XCTAssertEqual(ScientificText.plainUnicode(#"$\sqrt{x+y}$"#), "√(x + y)")
        for source in [#"$K^$"#, #"$\unknown{B^+}$"#, #"$\bar{\unknown}$"#, #"$\frac{a}$"#, #"$B_{s_{2}}$"#] {
            let runs = ScientificText.parseInlineMath(source)
            XCTAssertTrue(runs.contains(where: \.isError))
            XCTAssertEqual(runs.map(\.text).joined(), source)
        }
        let vector = ScientificText.parseInlineMath(#"$\mathbf{\bar{B}}$"#)
        XCTAssertTrue(vector.contains { $0.bold && $0.text == "B\u{0304}" })
        let roman = ScientificText.parseInlineMath(#"$\mathrm{B_s^0}$"#)
        XCTAssertTrue(roman.contains { $0.text == "s" && $0.script == .subscriptScript })
        XCTAssertTrue(roman.contains { $0.text == "0" && $0.script == .superscript })
        let product = ScientificText.markupToTeX("<math><mi>η</mi><mi>p</mi></math>")
        XCTAssertEqual(product, #"$\eta p$"#)
        XCTAssertEqual(ScientificText.plainUnicode(product), "ηp")
        let isotope = "<math><mmultiscripts><mi>B</mi><mi>s</mi><mn>0</mn><mprescripts/><none/><mn>14</mn></mmultiscripts></math>"
        XCTAssertEqual(ScientificText.markupToTeX(isotope), "${}^{14}B_s^0$")
    }

    // MARK: - 7. Offline KaTeX Abstract Rendering with \begin{equation*} & Asymmetric Uncertainties

    @MainActor func testOfflineKaTeXRendersArxivEquationStarAndAsymmetricUncertainties() async throws {
        let dir = try XCTUnwrap(Bundle.main.url(forResource: "Render", withExtension: "bundle"))
        let config = WKWebViewConfiguration()
        let rules = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#
        let block = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "RL-v1rc2-offline", encodedContentRuleList: rules)
        config.userContentController.add(try XCTUnwrap(block))
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 420, height: 480), configuration: config)
        web.loadFileURL(dir.appendingPathComponent("preview.html"), allowingReadAccessTo: dir)
        var ready = false
        for _ in 0..<130 {
            if (try? await web.evaluateJavaScript("typeof showSource === 'function'") as? Bool) == true { ready = true; break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(ready)

        let abstractSource = #"""
        The decay $\Lambda_b^0 \to \eta_c(1S) p K^-$ is observed with branching fraction $(1.06 \pm 0.16 \pm 0.06^{+0.22}_{-0.19}) \times 10^{-4}$ at $\sqrt{s} = 13\,\mathrm{TeV}$. A search for $P_c(4312)^+$ yields \begin{equation*} \frac{\mathcal{B}(\Lambda_b^0 \to P_c(4312)^+ K^-) \times \mathcal{B}(P_c(4312)^+ \to \eta_c(1S) p)}{\mathcal{B}(\Lambda_b^0 \to \eta_c(1S) p K^-)} < 0.24 \end{equation*} at the 90% confidence level.
        """#
        _ = try await web.callAsyncJavaScript("showSource(source)", arguments: ["source": abstractSource], in: nil, contentWorld: .page)
        let counts = try await web.evaluateJavaScript("Array.from([document.querySelectorAll('.katex').length, document.querySelectorAll('.katex-display').length, document.querySelectorAll('.math-error').length])") as? [Int]
        XCTAssertEqual(counts, [5, 1, 0])
    }
}

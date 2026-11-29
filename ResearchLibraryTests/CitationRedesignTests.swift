import CoreGraphics
import CoreText
import XCTest
@testable import ResearchLibrary

private final class RedesignMockTransport: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, String))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (code, body) = try XCTUnwrap(Self.handler)(request)
            let url = try XCTUnwrap(request.url)
            let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

final class CitationRedesignTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("RL-Redesign-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        RedesignMockTransport.handler = nil
        try? FileManager.default.removeItem(at: temp)
    }

    private func mockCatalog(_ handler: @escaping (URLRequest) throws -> (Int, String)) -> PublicCatalog {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RedesignMockTransport.self]
        RedesignMockTransport.handler = handler
        return PublicCatalog(session: URLSession(configuration: config))
    }

    func testINSPIREErratumMultipleDOIsAndArtidAndMathML() async throws {
        let inspireJSON = #"""
        {
          "metadata": {
            "control_number": 860907,
            "titles": [{"title": "Asymptotic <math display=\"inline\"><mi>b</mi></math>-hadron tests"}],
            "authors": [{"full_name": "Cowan, Glen"}, {"full_name": "Cranmer, Kyle"}],
            "dois": [
              {"value": "10.1140/epjc/s10052-011-1554-0"},
              {"value": "10.1140/epjc/s10052-013-2501-z", "material": "erratum"},
              {"value": "10.48550/arXiv.1007.1727"}
            ],
            "arxiv_eprints": [{"value": "1007.1727"}],
            "report_numbers": [{"value": "LHCb-PAPER-2018-006"}, {"value": "CERN-EP-2018-086"}],
            "publication_info": [
              {"year": 2011, "artid": "1554", "journal_title": "Eur.Phys.J.C", "journal_volume": "71"},
              {"year": 2013, "artid": "2501", "material": "erratum", "journal_title": "Eur.Phys.J.C", "journal_volume": "73"}
            ],
            "document_type": ["article"]
          }
        }
        """#
        let bib = "@article{Cowan:2010js,\n  author = \"Cowan, Glen and Cranmer, Kyle\",\n  title = \"{Asymptotic b-hadron tests}\",\n  journal = \"Eur. Phys. J. C\",\n  volume = \"71\",\n  pages = \"1554\",\n  year = \"2011\",\n  doi = \"10.1140/epjc/s10052-011-1554-0\"\n}"
        let catalog = mockCatalog { req in
            XCTAssertTrue(req.value(forHTTPHeaderField: "User-Agent")?.contains("ResearchLibrary") == true)
            let url = req.url!.absoluteString
            if url.contains("format=bibtex") { return (200, bib) }
            if url.contains("inspirehep.net/api/") { return (200, inspireJSON) }
            return (404, "")
        }
        let proposal = try await catalog.fetch(.init(.doi, "10.1140/epjc/s10052-011-1554-0"))
        XCTAssertEqual(proposal.metadata[.doi], "10.1140/epjc/s10052-011-1554-0")
        XCTAssertEqual(proposal.metadata[.year], "2011")
        XCTAssertEqual(proposal.metadata[.journal], "Eur.Phys.J.C")
        XCTAssertEqual(proposal.metadata[.volume], "71")
        XCTAssertEqual(proposal.metadata[.pages], "1554")
        XCTAssertEqual(proposal.metadata[.arxiv], "1007.1727")
        XCTAssertEqual(proposal.metadata[.reportNumber], "LHCb-PAPER-2018-006")
        XCTAssertEqual(proposal.metadata[.title], "Asymptotic b-hadron tests")
        XCTAssertEqual(proposal.metadata.kind, .journal)
        XCTAssertEqual(proposal.metadata[.citationKey], "Cowan:2010js")
    }

    func testMixedCaseReportNumberAndAuthorMatchingAndNoiseRejection() async throws {
        // Mixed-case LHCb report number must be recognized, while internal LHCb-ANA/INT stays blocked!
        guard case .exact(let pubRep) = try DiscoveryQuery.parse("LHCb-PAPER-2018-006", authors: "") else {
            return XCTFail("Expected exact report number")
        }
        XCTAssertEqual(pubRep.field, .reportNumber)
        XCTAssertEqual(pubRep.value, "LHCb-PAPER-2018-006")

        var internalMeta = Metadata(); internalMeta[.reportNumber] = "LHCb-ANA-2024-001"
        XCTAssertTrue(PublicIdentifier.options(internalMeta, includePending: true).isEmpty)

        // Author matching across initials, apostrophes, accents, and collaborations
        XCTAssertTrue(PublicIdentifier.authorMatches("Y. Nir", "Nir, Yosef"))
        XCTAssertTrue(PublicIdentifier.authorMatches("H. J. Lipkin", "Lipkin, Harry J."))
        XCTAssertTrue(PublicIdentifier.authorMatches("Philippe d'Argent", "d'Argent, Philippe"))
        XCTAssertTrue(PublicIdentifier.authorMatches("Joaquim Matías", "Matias, Joaquim"))
        XCTAssertTrue(PublicIdentifier.authorMatches("LHCb Collaboration", "LHCb"))
        XCTAssertFalse(PublicIdentifier.authorMatches("Andrew Crocombe", "Powell, Thomas"))

        // Noise rejection: unrelated Crossref hits must NOT be accepted for a fictional title
        let catalog = mockCatalog { req in
            let host = req.url?.host ?? ""
            if host == "inspirehep.net" { return (200, #"{"hits":{"total":0,"hits":[]}}"#) }
            if host == "api.crossref.org" {
                return (200, #"{"message":{"items":[{"DOI":"10.1000/unrelated","type":"journal-article","title":["Completely Different Biology Paper"],"author":[{"given":"John","family":"Doe"}],"published":{"date-parts":[[2020]]}}]}}"#)
            }
            if host == "export.arxiv.org" { return (200, #"<feed xmlns="http://www.w3.org/2005/Atom"></feed>"#) }
            return (404, "")
        }
        let discovery = try await catalog.discover(query: "Quantum Chromodynamic Correction to Fictional Zeta-Prime Decays",
                                                   authors: "Eleanor Vance-Nonexistent", localMetadata: nil)
        if case .unresolved = discovery.outcome {
            XCTAssertTrue(discovery.candidates.isEmpty)
        } else {
            XCTFail("Expected unresolved outcome for fictional work")
        }
    }

    func testOpenLibraryISBNFallbackAndCrossrefBookChapterMapping() async throws {
        let olJSON = #"""
        {
          "ISBN:0201503972": {
            "title": "An Introduction to Quantum Field Theory",
            "authors": [{"name": "Michael E. Peskin"}, {"name": "Daniel V. Schroeder"}],
            "publishers": [{"name": "Addison-Wesley"}],
            "publish_date": "1995",
            "identifiers": {"isbn_10": ["0201503972"], "isbn_13": ["9780201503975"]},
            "url": "https://openlibrary.org/books/OL1088573M"
          }
        }
        """#
        let catalog = mockCatalog { req in
            let host = req.url?.host ?? ""
            if host == "api.crossref.org" { return (200, #"{"message":{"items":[]}}"#) }
            if host == "inspirehep.net" { return (200, #"{"hits":{"total":0,"hits":[]}}"#) }
            if host == "openlibrary.org" { return (200, olJSON) }
            return (404, "")
        }
        let discovery = try await catalog.discover(query: "0-201-50397-2", authors: "", localMetadata: nil)
        guard case .exact(let book) = discovery.outcome else { return XCTFail("Expected exact Open Library match") }
        let completed = try await catalog.complete(book)
        XCTAssertEqual(completed.origin, .openLibrary)
        XCTAssertEqual(completed.metadata[.year], "1995")
        XCTAssertEqual(completed.metadata[.publisher], "Addison-Wesley")
        XCTAssertEqual(completed.metadata[.citationKey], "Peskin:1995")
        XCTAssertTrue(completed.metadata[.bibtex].hasPrefix("@book{Peskin:1995,"))

        // Crossref book chapter: container-title [series, book title] must map to bookTitle, NOT journal!
        let chapJSON = #"""
        {"message":{"DOI":"10.1007/978-3-030-65771-0_4","type":"book-chapter","title":["Track <i>Models</i>"],"container-title":["Particle Acceleration and Detection","Pattern Recognition, Tracking and Vertex Reconstruction in Particle Detectors"],"author":[{"given":"Rudolf","family":"Frühwirth"}],"issued":{"date-parts":[[2020,11,23]]},"publisher":"Springer"}}
        """#
        let chap = try catalog.crossref(Data(chapJSON.utf8), id: .init(.doi, "10.1007/978-3-030-65771-0_4"))
        XCTAssertEqual(chap.metadata.kind, .chapter)
        XCTAssertEqual(chap.metadata[.title], "Track Models")
        XCTAssertEqual(chap.metadata[.bookTitle], "Pattern Recognition, Tracking and Vertex Reconstruction in Particle Detectors")
        XCTAssertTrue(chap.metadata[.journal].isEmpty)
        XCTAssertEqual(chap.metadata[.year], "2020")
    }

    func testBibTeXNormalizationValidationCollisionResolutionAndResilientExport() async throws {
        // 1. Normalization of URL citation key, bare month macro, HTML entities, duplicate fields, leading @comment
        let messyProvider = """
        @comment{Exported by DataCite}
        @phdthesis{https://doi.org/10.5075/epfl-thesis-4651,
          title = {Sensitivity to B_s &gt; mu mu &amp; Tracking},
          author = {Bettler, Marc-Olivier},
          school = {EPFL},
          month = July,
          year = {2010},
          year = {2010}
        }
        """
        var thesisMeta = Metadata(); thesisMeta.authors = ["Marc-Olivier Bettler"]; thesisMeta[.year] = "2010"
        let normalized = try BibTeX.normalizeProvider(messyProvider, metadata: thesisMeta, provider: .dataCite)
        XCTAssertEqual(normalized.key, "Bettler:2010")
        XCTAssertTrue(normalized.source.contains("month = jul"))
        XCTAssertTrue(normalized.source.contains("$>$"))
        XCTAssertTrue(normalized.source.contains("\\&"))
        XCTAssertFalse(normalized.source.contains("@comment"))
        XCTAssertEqual(try BibTeX.key(in: normalized.source), "Bettler:2010")

        // 2. Unescaped underscore in title triggers LaTeX warning
        let badUnderscore = "@article{Test:2024, title={Decay B_s to pi}, author={A. Author}, journal={JHEP}, year={2024}}"
        XCTAssertNotNil(BibTeX.fieldWarning(in: badUnderscore))

        // 3. Resilient library export includes Lecture notes & Technical reports, skips unreviewed records and Analysis notes, and resolves key collisions!
        let store = try LibraryStore(root: temp)
        var lecture = Metadata()
        lecture[.type] = MaterialType.lecture.rawValue
        lecture[.title] = "Flavour Physics"
        lecture[.citationKey] = "Shared:2024"
        lecture[.bibtex] = "@inproceedings{Shared:2024,\n  author = {Y. Nir},\n  title = {Flavour Physics},\n  booktitle = {CERN School},\n  year = {2015}\n}"
        lecture.origins["bibtex"] = .inspireCatalog
        _ = try await store.insert(lecture, reading: .reading)

        var report = Metadata()
        report[.type] = MaterialType.report.rawValue
        report[.title] = "Detector Technical Report"
        report[.citationKey] = "Shared:2024b"
        report[.bibtex] = "@techreport{Shared:2024b,\n  author = {{LHCb Collaboration}},\n  title = {Detector Technical Report},\n  institution = {CERN},\n  year = {2024}\n}"
        report.origins["bibtex"] = .inspireCatalog
        _ = try await store.insert(report, reading: .unread)

        // Unreviewed paper without BibTeX (used to crash whole library export in v0.4.2!)
        var unreviewed = Metadata(); unreviewed[.type] = MaterialType.journal.rawValue; unreviewed[.title] = "Unfetched Paper"
        _ = try await store.insert(unreviewed, reading: .unread, confirmed: false)

        // Analysis note (must be Not Required and skipped in library export)
        var analysis = Metadata(); analysis[.type] = MaterialType.analysis.rawValue; analysis[.title] = "Internal Calibration"; analysis[.noteID] = "LHCb-ANA-2024-001"
        _ = try await store.insert(analysis, reading: .reading)

        let all = try await store.records()
        XCTAssertEqual(BibTeX.assess(all.first { $0.metadata.workflow == .analysis }!).status, .notRequired)
        XCTAssertEqual(BibTeX.assess(all.first { $0.metadata[.title] == "Unfetched Paper" }!).status, .identificationRequired)
        XCTAssertEqual(BibTeX.assess(all.first { $0.metadata[.title] == "Flavour Physics" }!).status, .ready)

        let batch = try BibTeX.exportBatch(all, explicitSelection: false)
        XCTAssertEqual(batch.exportedCount, 2)
        XCTAssertEqual(batch.skipped.count, 1) // Unfetched Paper skipped cleanly; analysis note excluded!
        XCTAssertTrue(batch.bibtex.contains("Shared:2024"))
        XCTAssertTrue(batch.bibtex.contains("Shared:2024b"))

        // 4. Key collision auto-resolution when applying a catalog proposal
        var collidingProposalMeta = Metadata()
        collidingProposalMeta[.title] = "Another 2024 Paper"
        collidingProposalMeta[.citationKey] = "Shared:2024"
        collidingProposalMeta[.bibtex] = "@article{Shared:2024,\n  author = {B. Author},\n  title = {Another 2024 Paper},\n  journal = {Phys. Rev. D},\n  year = {2024}\n}"
        let collidingProposal = CatalogProposal(origin: .inspireCatalog, metadata: collidingProposalMeta, bibliographyOrigin: .inspireCatalog)
        let targetRecord = try XCTUnwrap(all.first { $0.metadata[.title] == "Unfetched Paper" })
        try await store.applyCatalog(collidingProposal, selected: ["title", "bibtex"], to: targetRecord)
        let afterApply = try await store.records()
        let updated = try XCTUnwrap(afterApply.first { $0.id == targetRecord.id })
        XCTAssertEqual(updated.metadata[.citationKey], "Shared:2024a")
        XCTAssertTrue(updated.metadata[.bibtex].contains("@article{Shared:2024a,"))
    }

    func testPDFInlineFooterDOIAndMultiPageISBNExtraction() throws {
        let pdfURL = temp.appendingPathComponent("FooterDOIAndColophonISBN.pdf")
        var bounds = CGRect(x: 0, y: 0, width: 520, height: 740)
        let ctx = try XCTUnwrap(CGContext(pdfURL as CFURL, mediaBox: &bounds, nil))
        let pages = [
            ["A Study of Synthetic Particles", "Jane Researcher", "Abstract", "This study investigates synthetic modes.", "Published in JHEP · DOI: 10.1007/JHEP06(2016)092."],
            ["Copyright 2023 Example Press", "ISBN 978-1-009-40149-4 (Hardback)", "ISBN 978-1-009-40151-7 (Paperback)"]
        ]
        for lines in pages {
            ctx.beginPDFPage(nil)
            for (idx, line) in lines.enumerated() {
                let font = CTFontCreateWithName("Helvetica" as CFString, 13, nil)
                let attr = NSAttributedString(string: line, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                ctx.textPosition = CGPoint(x: 30, y: 680 - idx * 24)
                CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()

        let extracted = try PDFExtraction.inspect(pdfURL).metadata
        XCTAssertEqual(extracted[.doi], "10.1007/JHEP06(2016)092")
        XCTAssertTrue(extracted.normalizedISBNs.contains("9781009401494"))
        XCTAssertTrue(extracted.normalizedISBNs.contains("9781009401517"))
    }
}

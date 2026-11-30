import XCTest
@testable import ResearchLibrary

private final class AutoMatchMockProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, String))?
    static var requestCount = 0

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requestCount += 1
        do {
            let (code, body) = try XCTUnwrap(Self.handler)(request)
            let url = try XCTUnwrap(request.url)
            let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}

final class AutoMatchAndIntegrityTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("RL-AutoMatch-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        AutoMatchMockProtocol.requestCount = 0
        AutoMatchMockProtocol.handler = nil
    }

    override func tearDownWithError() throws {
        AutoMatchMockProtocol.handler = nil
        AutoMatchMockProtocol.requestCount = 0
        try? FileManager.default.removeItem(at: temp)
    }

    private func mockCatalog(_ handler: @escaping (URLRequest) throws -> (Int, String)) -> PublicCatalog {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AutoMatchMockProtocol.self]
        AutoMatchMockProtocol.requestCount = 0
        AutoMatchMockProtocol.handler = handler
        return PublicCatalog(session: URLSession(configuration: config))
    }

    private func makeMaterial(_ fields: [Field: String], authors: [String] = [], allowed: Bool? = true, pending: Set<String>? = nil, origins: [String: Origin] = [:]) -> Material {
        var m = Metadata()
        for (k, v) in fields { m[k] = v }
        m.authors = authors
        m.publicLookupAllowed = allowed
        m.pendingFields = pending
        m.origins = origins
        return Material(id: UUID(), metadata: m, reading: .unread, imported: Date(), modified: Date(), revision: 1, verified: pending == nil, pdfPath: nil, hash: nil, originalName: nil)
    }

    func testSinglePDFImportKeepsOnlyUnconfirmedAbstractEligibleForMatching() async throws {
        let printed = "The detector response was measured with a calibrated optical reference."
        let deposited = #"The detector response was measured at $\sqrt{s} = 13$ TeV."#
        let edited = "My corrected transcription from the printed page."
        let paper = temp.appendingPathComponent("optics.pdf")
        var cover = RepairCorpus.cases[0]
        cover.pages[0].append((printed, 12))
        try RepairCorpus.write(cover, to: paper)
        let catalog = mockCatalog { _ in XCTFail("An unauthorized import reached the network"); return (403, "") }
        let authors = ["Ruiz, Ana", "Soto, Mary"]

        for (review, expected, origin) in [("untouched", deposited, Origin.inspireCatalog),
                                           ("confirmed", printed, .abstractSection),
                                           ("edited", edited, .manual),
                                           ("cleared", "", nil as Origin?),
                                           ("offline", printed, .abstractSection)] {
            let root = temp.appendingPathComponent(review)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            let store = try LibraryStore(root: root)
            let draft = try await store.prepare(paper)
            var metadata = EditorSession(draft: draft).metadata
            XCTAssertEqual(metadata[.abstract], printed, review)
            XCTAssertEqual(metadata.pendingFields, ["abstract"], review)
            metadata.publicLookupAllowed = review != "offline"
            metadata.authors = authors
            switch review {
            case "confirmed": metadata.pendingFields?.remove("abstract")
            case "edited": metadata.editAbstract(edited)
            case "cleared": metadata.editAbstract("")
            default: break
            }
            let id = try await store.insert(metadata, reading: .reading, draft: draft)
            let saved = try await store.records()
            let record = try XCTUnwrap(saved.first { $0.id == id })
            let decision: AutoMatchDecision
            if review == "offline" {
                decision = try await AutoMatchEngine.match(item: record, pdfURL: store.pdfURL(for: record), catalog: catalog)
                guard case .notAuthorized = decision else { return XCTFail("Expected a local-only import") }
            } else {
                var provider = Metadata()
                provider[.abstract] = deposited
                provider.authors = Array(authors.reversed())
                decision = .autoAccept(proposal: CatalogProposal(origin: .inspireCatalog, metadata: provider), reason: "Synthetic verified provider")
            }
            try await store.applyAutoMatch(decision, to: record)
            let reopened = try LibraryStore(root: root, allowCreate: false)
            let records = try await reopened.records()
            let after = try XCTUnwrap(records.first { $0.id == id }).metadata
            XCTAssertEqual(after[.abstract], expected, review)
            XCTAssertEqual(after.origins["abstract"], origin, review)
            XCTAssertEqual(after.pendingFields?.contains("abstract"), review == "offline", review)
            XCTAssertEqual(after.authors, authors, review)
        }
        XCTAssertEqual(AutoMatchMockProtocol.requestCount, 0)
    }

    func testAutoMatchOnImportAuthorizedVsUnauthorizedVsAnalysis() async throws {
        let inspirePaperJSON = #"""
        {
          "metadata": {
            "control_number": 688469,
            "titles": [{"title": "A precise sum rule among four B -> K pi CP asymmetries"}],
            "authors": [{"full_name": "Gronau, Michael"}],
            "dois": [{"value": "10.1016/j.physletb.2005.09.014"}],
            "arxiv_eprints": [{"value": "hep-ph/0507253"}],
            "publication_info": [{"year": 2005, "journal_title": "Phys.Lett.B", "journal_volume": "627", "page_start": "82", "page_end": "88"}],
            "document_type": ["article"]
          }
        }
        """#
        let bib = "@article{Gronau:2005kz,\n  author = \"Gronau, Michael\",\n  title = \"{A precise sum rule among four B -> K pi CP asymmetries}\",\n  journal = \"Phys. Lett. B\",\n  volume = \"627\",\n  pages = \"82--88\",\n  year = \"2005\",\n  doi = \"10.1016/j.physletb.2005.09.014\",\n  eprint = \"hep-ph/0507253\",\n  archivePrefix = \"arXiv\"\n}"

        let catalog = mockCatalog { req in
            let url = req.url!.absoluteString
            if url.contains("format=bibtex") { return (200, bib) }
            if url.contains("inspirehep.net/api/arxiv/hep-ph/0507253") { return (200, inspirePaperJSON) }
            return (404, "")
        }

        // 1. Analysis note: NEVER makes network requests even if publicLookupAllowed were true!
        let analysis = makeMaterial([.type: MaterialType.analysis.rawValue, .title: "Internal Run 3 Calibration", .noteID: "LHCb-ANA-2024-009"], allowed: true)
        let analysisDecision = try await AutoMatchEngine.match(item: analysis, catalog: catalog)
        if case .notRequired = analysisDecision { } else { XCTFail("Expected notRequired for analysis note") }
        XCTAssertEqual(AutoMatchMockProtocol.requestCount, 0)
        XCTAssertEqual(BibTeX.assess(analysis).status, .notRequired)
        XCTAssertTrue(analysis.reviewReasons.isEmpty)

        // 2. Unauthorized Reference material: makes ZERO network requests!
        let unauthorized = makeMaterial([.type: MaterialType.journal.rawValue, .title: "A precise sum rule among four B -> K pi CP asymmetries", .arxiv: "hep-ph/0507253"], authors: ["Michael Gronau"], allowed: nil)
        let unauthDecision = try await AutoMatchEngine.match(item: unauthorized, catalog: catalog)
        if case .notAuthorized = unauthDecision { } else { XCTFail("Expected notAuthorized") }
        XCTAssertEqual(AutoMatchMockProtocol.requestCount, 0)
        XCTAssertEqual(BibTeX.assess(unauthorized).status, .notAuthorized)

        // 3. Authorized public Reference material: auto-matches and persists automatically!
        let store = try LibraryStore(root: temp)
        var authorizedMeta = unauthorized.metadata
        authorizedMeta.publicLookupAllowed = true
        authorizedMeta[.pdfVersion] = "arXiv:hep-ph/0507253v2"
        let id = try await store.insert(authorizedMeta, reading: .unread)
        let insertedList = try await store.records()
        let inserted = try XCTUnwrap(insertedList.first { $0.id == id })

        let decision = try await AutoMatchEngine.match(item: inserted, catalog: catalog)
        guard case .autoAccept(let proposal, _) = decision else {
            return XCTFail("Expected autoAccept for authorized legacy arXiv paper, got \(decision.label)")
        }
        XCTAssertEqual(proposal.metadata[.doi], "10.1016/j.physletb.2005.09.014")
        try await store.applyAutoMatch(decision, to: inserted)

        let savedList = try await store.records()
        let saved = try XCTUnwrap(savedList.first { $0.id == id })
        XCTAssertEqual(BibTeX.assess(saved).status, .ready)
        XCTAssertEqual(saved.metadata[.citationKey], "Gronau:2005kz")
        XCTAssertEqual(saved.metadata[.doi], "10.1016/j.physletb.2005.09.014")
        // Local PDF arXiv version is preserved alongside the published journal citation!
        XCTAssertEqual(saved.metadata[.pdfVersion], "arXiv:hep-ph/0507253v2")
    }

    func testExactIdentifiersISBNAndReportNumberAutoAccept() async throws {
        // Edition-specific ISBN auto-accepts cleanly even if Crossref returns multiple entries
        let bookBib = "@book{Grupen:2023,\n  author = {Grupen, Claus and Shwartz, Boris},\n  title = {Particle Detectors},\n  publisher = {Cambridge University Press},\n  edition = {2nd},\n  year = {2023},\n  isbn = {9781009401494},\n  doi = {10.1017/9781009401531}\n}"
        var candMeta = Metadata()
        candMeta[.type] = MaterialType.book.rawValue
        candMeta[.title] = "Particle Detectors"
        candMeta.authors = ["Claus Grupen", "Boris Shwartz"]
        candMeta[.year] = "2023"
        candMeta[.edition] = "2"
        candMeta[.publisher] = "Cambridge University Press"
        candMeta[.isbn] = "9781009401494"
        candMeta[.doi] = "10.1017/9781009401531"
        candMeta[.citationKey] = "Grupen:2023"
        candMeta[.bibtex] = bookBib
        let p2023 = CatalogProposal(origin: .crossrefCatalog, metadata: candMeta, bibliographyOrigin: .crossrefCatalog, matchConfidence: .exact, matchScore: 1.0)

        var oldMeta = candMeta; oldMeta[.year] = "2008"; oldMeta[.doi] = "10.1017/cbo9780511534966"; oldMeta[.isbn] = "9780521840064"
        let p2008 = CatalogProposal(origin: .crossrefCatalog, metadata: oldMeta, bibliographyOrigin: .crossrefCatalog, matchConfidence: .likely, matchScore: 0.7)

        var localBook = Metadata()
        localBook[.type] = MaterialType.book.rawValue
        localBook[.title] = "Particle Detectors"
        localBook.authors = ["Claus Grupen", "Boris Shwartz"]
        localBook[.isbn] = "978-1-009-40149-4"
        localBook.publicLookupAllowed = true

        let route = AutoMatchEngine.preferredRoute(for: localBook)
        XCTAssertEqual(route, .isbn("9781009401494"))
        let decision = AutoMatchEngine.evaluate(
            local: localBook,
            route: route,
            discovery: DiscoveryResult(outcome: .exact(p2023), candidates: [p2023, p2008], providerNotes: [], hadNetworkFailure: false),
            completedTop: p2023
        )
        if case .autoAccept = decision { } else { XCTFail("Edition-specific ISBN should auto-accept, got \(decision.label)") }

        // Public report number route vs internal report number block
        var pubRep = Metadata()
        pubRep[.type] = MaterialType.journal.rawValue
        pubRep[.reportNumber] = "LHCb-PAPER-2018-006"
        XCTAssertEqual(AutoMatchEngine.preferredRoute(for: pubRep), .exactIdentifier(.reportNumber, "LHCb-PAPER-2018-006"))

        var intRep = Metadata()
        intRep[.type] = MaterialType.report.rawValue
        intRep[.reportNumber] = "LHCb-ANA-2024-001"
        XCTAssertEqual(AutoMatchEngine.preferredRoute(for: intRep), .insufficient)
    }

    func testAmbiguousBookEditionsAndMultipleIdentitiesRouteToNeedsReview() async throws {
        // 1. Two book editions WITHOUT ISBN/DOI -> MUST route to Needs review!
        var m2023 = Metadata()
        m2023[.type] = MaterialType.book.rawValue; m2023[.title] = "Particle Detectors"; m2023.authors = ["Claus Grupen", "Boris Shwartz"]
        m2023[.year] = "2023"; m2023[.doi] = "10.1017/9781009401531"; m2023[.publisher] = "Cambridge University Press"
        m2023[.citationKey] = "Grupen:2023"
        m2023[.bibtex] = "@book{Grupen:2023, author={Grupen, Claus and Shwartz, Boris}, title={Particle Detectors}, publisher={CUP}, year={2023}}"
        let p2023 = CatalogProposal(origin: .crossrefCatalog, metadata: m2023, bibliographyOrigin: .crossrefCatalog, matchConfidence: .likely, matchScore: 0.92)

        var m2008 = m2023; m2008[.year] = "2008"; m2008[.doi] = "10.1017/cbo9780511534966"
        let p2008 = CatalogProposal(origin: .crossrefCatalog, metadata: m2008, bibliographyOrigin: .crossrefCatalog, matchConfidence: .likely, matchScore: 0.88)

        var localNoISBN = Metadata()
        localNoISBN[.type] = MaterialType.book.rawValue
        localNoISBN[.title] = "Particle Detectors"
        localNoISBN.authors = ["Claus Grupen", "Boris Shwartz"]
        localNoISBN.publicLookupAllowed = true

        let decision = AutoMatchEngine.evaluate(
            local: localNoISBN,
            route: .titleAndCreator(title: "Particle Detectors", creator: "Claus Grupen; Boris Shwartz"),
            discovery: DiscoveryResult(outcome: .likely(p2023, alternatives: [p2008]), candidates: [p2023, p2008], providerNotes: [], hadNetworkFailure: false),
            completedTop: p2023
        )
        guard case .needsReview(let reason, _, let candidates, _) = decision else {
            return XCTFail("Book without ISBN across multiple editions must require review")
        }
        XCTAssertTrue(reason.localizedCaseInsensitiveContains("edition"))
        XCTAssertEqual(candidates.count, 2)

        // Verify Needs review candidates persist cleanly in SQLite and appear in BibTeX.assess!
        let store = try LibraryStore(root: temp)
        let id = try await store.insert(localNoISBN, reading: .unread)
        let recordList = try await store.records()
        let record = try XCTUnwrap(recordList.first { $0.id == id })
        try await store.applyAutoMatch(decision, to: record)
        let afterList = try await store.records()
        let after = try XCTUnwrap(afterList.first { $0.id == id })
        let assessment = BibTeX.assess(after)
        XCTAssertEqual(assessment.status, .needsReview)
        XCTAssertTrue(assessment.needsUserDecision)
        XCTAssertEqual(assessment.pendingCandidates.count, 2)
        XCTAssertTrue(after.reviewReasons.contains { $0.contains("Citation:") })

        // 2. Short title-only without authors -> MUST require review!
        var titleOnlyMeta = Metadata(); titleOnlyMeta[.type] = MaterialType.journal.rawValue; titleOnlyMeta[.title] = "Flavour Physics"
        let titleOnlyDecision = AutoMatchEngine.evaluate(
            local: titleOnlyMeta,
            route: .titleOnly("Flavour Physics"),
            discovery: DiscoveryResult(outcome: .likely(p2023, alternatives: []), candidates: [p2023], providerNotes: [], hadNetworkFailure: false),
            completedTop: p2023
        )
        if case .needsReview(let r, _, _, _) = titleOnlyDecision {
            XCTAssertTrue(r.localizedCaseInsensitiveContains("insufficient"))
        } else {
            XCTFail("Short title-only match must require review")
        }
    }

    func testConflictingIdentifiersAndCitedReferenceDOIGuard() {
        var cand = Metadata()
        cand[.type] = MaterialType.journal.rawValue
        cand[.title] = "Completely Unrelated Cited Paper About Neutrinos"
        cand.authors = ["Jane Cited"]
        cand[.year] = "2019"
        cand[.doi] = "10.1103/PhysRevD.99.012345"
        cand[.journal] = "Phys. Rev. D"
        cand[.citationKey] = "Cited:2019"
        cand[.bibtex] = "@article{Cited:2019, author={Cited, Jane}, title={Completely Unrelated Cited Paper About Neutrinos}, journal={Phys. Rev. D}, year={2019}}"
        let prop = CatalogProposal(origin: .inspireCatalog, metadata: cand, bibliographyOrigin: .inspireCatalog, matchConfidence: .exact, matchScore: 1.0)

        // 1. Cited-reference DOI guard: DOI matched a completely different title than the imported PDF!
        var localCited = Metadata()
        localCited[.type] = MaterialType.journal.rawValue
        localCited[.title] = "Measurement of CP Violation in B_s -> K pi Decays at LHCb"
        localCited[.doi] = "10.1103/PhysRevD.99.012345"
        let citedDecision = AutoMatchEngine.evaluate(
            local: localCited,
            route: .exactIdentifier(.doi, "10.1103/PhysRevD.99.012345"),
            discovery: DiscoveryResult(outcome: .exact(prop), candidates: [prop], providerNotes: [], hadNetworkFailure: false),
            completedTop: prop
        )
        guard case .needsReview(let reason1, _, _, _) = citedDecision else {
            return XCTFail("Cited-reference DOI whose title contradicts local title must NEVER auto-accept!")
        }
        XCTAssertTrue(reason1.localizedCaseInsensitiveContains("Title disagrees"))

        // 2. Conflicting non-arXiv DOI: local DOI != candidate DOI
        var localConflict = cand
        localConflict[.doi] = "10.1007/JHEP01(2020)001"
        let conflictDecision = AutoMatchEngine.evaluate(
            local: localConflict,
            route: .titleAndCreator(title: cand[.title], creator: "Jane Cited"),
            discovery: DiscoveryResult(outcome: .likely(prop, alternatives: []), candidates: [prop], providerNotes: [], hadNetworkFailure: false),
            completedTop: prop
        )
        guard case .needsReview(let reason2, _, _, _) = conflictDecision else {
            return XCTFail("Conflicting DOIs must require review")
        }
        XCTAssertEqual(reason2, "Identifier conflict")

        // 3. arXiv DataCite DOI (10.48550/arXiv.*) upgrading to published journal DOI IS allowed!
        var localArxivDOI = cand
        localArxivDOI[.doi] = "10.48550/arXiv.1901.00001"
        localArxivDOI[.arxiv] = "1901.00001"
        var candWithArxiv = cand; candWithArxiv[.arxiv] = "1901.00001"
        let propArxiv = CatalogProposal(origin: .inspireCatalog, metadata: candWithArxiv, bibliographyOrigin: .inspireCatalog, matchConfidence: .exact, matchScore: 1.0)
        let upgradeDecision = AutoMatchEngine.evaluate(
            local: localArxivDOI,
            route: .exactIdentifier(.arxiv, "1901.00001"),
            discovery: DiscoveryResult(outcome: .exact(propArxiv), candidates: [propArxiv], providerNotes: [], hadNetworkFailure: false),
            completedTop: propArxiv
        )
        if case .autoAccept = upgradeDecision { } else { XCTFail("arXiv DataCite DOI upgrading to published journal DOI should auto-accept") }

        // 4. Disjoint ISBN conflict -> Needs review
        var localISBN = cand; localISBN[.type] = MaterialType.book.rawValue; localISBN[.isbn] = "9780521840064"; localISBN[.doi] = ""
        var candISBN = cand; candISBN[.type] = MaterialType.book.rawValue; candISBN[.isbn] = "9781009401494"; candISBN[.doi] = ""
        let propISBN = CatalogProposal(origin: .crossrefCatalog, metadata: candISBN, bibliographyOrigin: .crossrefCatalog, matchConfidence: .likely, matchScore: 0.9)
        let isbnConflict = AutoMatchEngine.evaluate(
            local: localISBN,
            route: .titleAndCreator(title: cand[.title], creator: "Jane Cited"),
            discovery: DiscoveryResult(outcome: .likely(propISBN, alternatives: []), candidates: [propISBN], providerNotes: [], hadNetworkFailure: false),
            completedTop: propISBN
        )
        guard case .needsReview(let isbnReason, _, _, _) = isbnConflict else {
            return XCTFail("Disjoint ISBNs must require review")
        }
        XCTAssertEqual(isbnReason, "Book edition conflict")
    }

    func testWrongAuthorFictionalTitleAndProviderFailures() async throws {
        // 1. Author disagreement -> Needs review
        var cand = Metadata()
        cand[.type] = MaterialType.journal.rawValue
        cand[.title] = "Amplitude Analysis of Multi-Body Charm Decays"
        cand.authors = ["Alice Smith"]
        cand[.year] = "2022"; cand[.journal] = "JHEP"; cand[.citationKey] = "Smith:2022"
        cand[.bibtex] = "@article{Smith:2022, author={Smith, Alice}, title={Amplitude Analysis of Multi-Body Charm Decays}, journal={JHEP}, year={2022}}"
        let prop = CatalogProposal(origin: .inspireCatalog, metadata: cand, bibliographyOrigin: .inspireCatalog, matchConfidence: .likely, matchScore: 0.9)

        var localWrongAuthor = cand
        localWrongAuthor.authors = ["Bob Unrelated"]
        let authorDecision = AutoMatchEngine.evaluate(
            local: localWrongAuthor,
            route: .titleAndCreator(title: cand[.title], creator: "Bob Unrelated"),
            discovery: DiscoveryResult(outcome: .likely(prop, alternatives: []), candidates: [prop], providerNotes: [], hadNetworkFailure: false),
            completedTop: prop
        )
        guard case .needsReview(let r, _, _, _) = authorDecision else {
            return XCTFail("Disagreeing authors must route to Needs review")
        }
        XCTAssertTrue(r.localizedCaseInsensitiveContains("author"))

        // 2. HTTP 503 provider failure -> Lookup failed without altering saved fields!
        let failingCatalog = mockCatalog { _ in (503, "Service Unavailable") }
        let store = try LibraryStore(root: temp)
        var meta = Metadata()
        meta[.type] = MaterialType.journal.rawValue
        meta[.title] = "Preserved Local Title"
        meta[.doi] = "10.1000/test-503"
        meta.authors = ["Ada Physicist"]
        meta.publicLookupAllowed = true
        let id = try await store.insert(meta, reading: .reading)
        let recList = try await store.records()
        let rec = try XCTUnwrap(recList.first { $0.id == id })

        let failDecision = try await AutoMatchEngine.match(item: rec, catalog: failingCatalog)
        guard case .lookupFailed(_, _, let isNet) = failDecision else {
            return XCTFail("Expected lookupFailed on HTTP 503, got \(failDecision.label)")
        }
        XCTAssertTrue(isNet)
        try await store.applyAutoMatch(failDecision, to: rec)

        let afterFailList = try await store.records()
        let afterFail = try XCTUnwrap(afterFailList.first { $0.id == id })
        XCTAssertEqual(afterFail.metadata[.title], "Preserved Local Title")
        XCTAssertEqual(afterFail.metadata.authors, ["Ada Physicist"])
        XCTAssertEqual(BibTeX.assess(afterFail).status, .lookupFailed)
    }

    func testPreservesUserConfirmedTitleExistingCitationKeysUUIDsObsidianNotesAndBatchCancellation() async throws {
        let store = try LibraryStore(root: temp)

        // Record A: existing valid citation -> MUST be preserved!
        var existingMeta = Metadata()
        existingMeta[.type] = MaterialType.journal.rawValue
        existingMeta[.title] = "My Custom Display Title"
        existingMeta.authors = ["First Author"]
        existingMeta[.year] = "2021"
        existingMeta[.citationKey] = "MyKey:2021"
        existingMeta[.bibtex] = "@article{MyKey:2021, author={Author, First}, title={My Custom Display Title}, journal={JHEP}, year={2021}}"
        existingMeta[.notePath] = "Notes/MyPaper.md"
        existingMeta[.vault] = "PhDVault"
        existingMeta.origins["title"] = .manual
        existingMeta.origins["bibtex"] = .manual
        existingMeta.publicLookupAllowed = true
        let idA = try await store.insert(existingMeta, reading: .finished)

        // Record B: user-confirmed custom title + linked Obsidian note, no BibTeX yet -> auto-match preserves manual title, UUID, notePath, vault, AND resolves key collision against Record A!
        var manualTitleMeta = Metadata()
        manualTitleMeta[.type] = MaterialType.journal.rawValue
        manualTitleMeta[.title] = "My Preferred Short Title"
        manualTitleMeta.authors = ["First Author"]
        manualTitleMeta[.notePath] = "Notes/SecondPaper.md"
        manualTitleMeta[.vault] = "PhDVault"
        manualTitleMeta.origins["title"] = .manual
        manualTitleMeta.publicLookupAllowed = true
        let idB = try await store.insert(manualTitleMeta, reading: .reading)

        let recs = try await store.records()
        let recA = try XCTUnwrap(recs.first { $0.id == idA })
        let recB = try XCTUnwrap(recs.first { $0.id == idB })

        // Verify Record A is preserved without network calls
        let unusedCatalog = mockCatalog { _ in XCTFail("Should not call network for existing ready citation"); return (500, "") }
        let decisionA = try await AutoMatchEngine.match(item: recA, catalog: unusedCatalog)
        if case .preserved = decisionA { } else { XCTFail("Expected .preserved for valid existing citation") }

        // Apply auto-match to Record B with colliding key MyKey:2021 and a different provider title
        var candB = Metadata()
        candB[.type] = MaterialType.journal.rawValue
        candB[.title] = "Very Long Official Publisher Title That Should Not Overwrite User Confirmed Title"
        candB.authors = ["First Author"]
        candB[.year] = "2021"
        candB[.journal] = "Phys. Rev. D"
        candB[.citationKey] = "MyKey:2021"
        candB[.bibtex] = "@article{MyKey:2021,\n  author = {Author, First},\n  title = {Very Long Official Publisher Title},\n  journal = {Phys. Rev. D},\n  year = {2021}\n}"
        let propB = CatalogProposal(origin: .inspireCatalog, metadata: candB, bibliographyOrigin: .inspireCatalog, matchConfidence: .exact, matchScore: 1.0)
        try await store.applyAutoMatch(.autoAccept(proposal: propB, reason: "Exact match"), to: recB)

        let updatedList = try await store.records()
        let updatedB = try XCTUnwrap(updatedList.first { $0.id == idB })
        XCTAssertEqual(updatedB.id, idB)
        XCTAssertEqual(updatedB.metadata[.title], "My Preferred Short Title") // Manual title preserved!
        XCTAssertEqual(updatedB.metadata[.notePath], "Notes/SecondPaper.md")  // Obsidian note preserved!
        XCTAssertEqual(updatedB.metadata[.vault], "PhDVault")
        XCTAssertEqual(updatedB.metadata[.citationKey], "MyKey:2021a")         // Key collision resolved!
        XCTAssertTrue(updatedB.metadata[.bibtex].contains("@article{MyKey:2021a,"))
        XCTAssertEqual(BibTeX.assess(updatedB).status, .ready)

        // Verify Needs review scope excludes records currently in matchingIDs!
        var pendingRec = updatedB
        pendingRec.metadata[.bibtex] = ""
        pendingRec.metadata.providerEvidence = ["Last lookup status": CitationStatus.needsReview.rawValue, "Last lookup reason": "Ambiguous"]
        XCTAssertTrue(Scope.unreviewed.includes(pendingRec, matchingIDs: []))
        XCTAssertFalse(Scope.unreviewed.includes(pendingRec, matchingIDs: [pendingRec.id]))

        // Verify cancellation throws CancellationError cleanly
        let cancelTask = Task { () throws -> AutoMatchDecision in
            withUnsafeCurrentTask { $0?.cancel() }
            try Task.checkCancellation()
            return try await AutoMatchEngine.match(item: recB, catalog: unusedCatalog)
        }
        do {
            _ = try await cancelTask.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected
        }
    }

    @MainActor
    func testCatalogIntegrityAuditSnapshotsAllTrashedRelaunchAndBulkTrashGuard() async throws {
        let store = try LibraryStore(root: temp)
        var ids: [UUID] = []
        for i in 1...4 {
            var m = Metadata()
            m[.type] = i == 4 ? MaterialType.analysis.rawValue : MaterialType.journal.rawValue
            m[.title] = "Integrity Record \(i)"
            m.authors = ["Author \(i)"]
            m[.year] = "2024"
            if i == 1 {
                m[.citationKey] = "Auth:2024"
                m[.bibtex] = "@article{Auth:2024, author={Author 1}, title={Integrity Record 1}, journal={JHEP}, year={2024}}"
            }
            ids.append(try await store.insert(m, reading: .unread))
        }

        // Verify snapshot tracks active count = 4
        let snap1 = try await store.catalogCountSnapshot()
        XCTAssertEqual(snap1.active, 4)
        XCTAssertEqual(snap1.deleted, 0)
        XCTAssertEqual(snap1.previousActive, 4)

        // Verify acceptance report classifies all 4 records accurately
        let report = try await store.citationAcceptanceReport()
        XCTAssertEqual(report.count, 4)
        XCTAssertEqual(report.filter { $0.citationStatus == CitationStatus.notRequired.rawValue }.count, 1)
        XCTAssertEqual(report.filter { $0.citationStatus == CitationStatus.ready.rawValue }.count, 1)
        XCTAssertEqual(report.filter { $0.citationStatus == CitationStatus.notAuthorized.rawValue }.count, 2)
        let md = LibraryStore.formatAcceptanceMarkdown(report, sourceLabel: temp.path)
        XCTAssertTrue(md.contains("Verified / Ready"))
        XCTAssertTrue(md.contains("Not required"))

        // Verify Workspace.requestTrash demands confirmation for >= 3 items!
        let allRecords = try await store.records()
        let workspace = Workspace()
        workspace.store = store
        workspace.records = allRecords
        workspace.requestTrash(allRecords)
        XCTAssertEqual(workspace.trashConfirmation.count, 4)

        // Soft-delete all 4 records -> verify modified updates, snapshot detects active=0/deleted=4, and reopen preserves recoverable state!
        let beforeModified = allRecords[0].modified
        try await Task.sleep(for: .milliseconds(30))
        try await store.manage(allRecords, operation: .trash)

        let reopened = try LibraryStore(root: temp)
        let snapAfterTrash = try await reopened.catalogCountSnapshot()
        XCTAssertEqual(snapAfterTrash.active, 0)
        XCTAssertEqual(snapAfterTrash.deleted, 4)
        XCTAssertEqual(snapAfterTrash.previousActive, 4) // Preserves prior non-zero count for integrity warnings!
        let trashedRecords = try await reopened.records()
        XCTAssertTrue(trashedRecords.allSatisfy(\.deleted))
        XCTAssertGreaterThan(trashedRecords[0].modified, beforeModified)

        // Restore all 4 records -> UUIDs and BibTeX survive intact!
        try await reopened.manage(trashedRecords, operation: .restore)
        let restored = try await reopened.records()
        XCTAssertEqual(restored.filter { !$0.deleted }.count, 4)
        XCTAssertEqual(Set(restored.map(\.id)), Set(ids))
        XCTAssertEqual(restored.first { $0.id == ids[0] }?.metadata[.citationKey], "Auth:2024")
    }
}

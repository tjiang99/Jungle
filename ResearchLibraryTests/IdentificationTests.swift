import Cocoa
import CoreText
import PDFKit
import XCTest
@testable import ResearchLibrary

final class IdentificationTests: XCTestCase {
    func cover(_ header: String, title: [String], trailing: [String] = ["Abstract", "An open synthetic exercise."]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Synthetic-" + UUID().uuidString + ".pdf")
        var bounds = CGRect(x: 0, y: 0, width: 600, height: 800)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        func line(_ text: String, _ y: CGFloat, _ font: NSFont) {
            context.textPosition = CGPoint(x: 72, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font:font])), context)
        }
        line(header, 730, .systemFont(ofSize: 11))
        for (i, t) in title.enumerated() { line(t, 620-CGFloat(i)*27, .boldSystemFont(ofSize: 21)) }
        for (i,t) in trailing.enumerated() { line(t, 455-CGFloat(i)*19, .systemFont(ofSize: 12)) }
        context.endPDFPage(); context.closePDF()
        return url
    }

    func testPlaceholderInternalCoverWithSymbolOnlyTitleContinuation() throws {
        let url = try cover("LHCb-ANA-20XX-YYY", title: ["Study of the synthetic decay", "K⁰ → π⁰", "with a calibration sample"])
        defer { try? FileManager.default.removeItem(at: url) }
        let m = try PDFExtraction.inspect(url).metadata
        XCTAssertEqual(m.workflow, .analysis)
        XCTAssertEqual(m.kind, .analysis)
        XCTAssertEqual(m[.noteID], "LHCb-ANA-20XX-YYY")
        XCTAssertEqual(m[.title], "Study of the synthetic decay K⁰ → π⁰ with a calibration sample")
        XCTAssertTrue(PublicIdentifier.isInternalMetadata(m))
    }

    func testBiblioMentionAndLogoAloneDoNotImplyInternalClassification() throws {
        for header in ["LHCb collaboration", "LHCb-PAPER-2024-001", "LHCb-CONF-2020-003"] {
            let url = try cover(header, title:["Detector calibration with optical pulses"], trailing:["References","LHCb-ANA-2016-413"])
            defer { try? FileManager.default.removeItem(at:url) }
            let m = try PDFExtraction.inspect(url).metadata
            XCTAssertNotEqual(m.workflow, .analysis)
            XCTAssertTrue(m[.noteID].isEmpty)
        }
    }

    func testSlideCoverPrefersPrintedTitleAndSpeakersAndIgnoresReferences() throws {
        let url = try cover("Physics working group meeting", title: ["Calibration of synthetic", "photon samples"],
                            trailing: ["Presented by Ada Lovelace, Li Ming and Éva Noël (CERN)",
                                       "Example University", "12 December 2025", "Abstract",
                                       "DOI: 10.1234/irrelevant", "arXiv:2001.00001"])
        defer { try? FileManager.default.removeItem(at: url) }
        let m = try PDFExtraction.inspect(url, slides: true).metadata
        XCTAssertEqual(m.kind, .slides)
        XCTAssertEqual(m[.title], "Calibration of synthetic photon samples")
        XCTAssertEqual(m.authors, ["Ada Lovelace", "Li Ming", "Éva Noël"])
        XCTAssertEqual(m.populatedKeys, ["type", "category", "title", "authors"])
        XCTAssertEqual(m.origins["title"], .layout)
        XCTAssertEqual(m.origins["authors"], .layout)
        XCTAssertTrue(PublicIdentifier.options(m, includePending: true).isEmpty)
        XCTAssertThrowsError(try BibTeX.generateEntry(from: m, allowPending: true))
        let anonymous = try cover("CERN", title: ["Synthetic detector performance"],
                                  trailing: ["Example University", "15 September 2024", "Abstract"])
        defer { try? FileManager.default.removeItem(at: anonymous) }
        let unknown = try PDFExtraction.inspect(anonymous, slides: true).metadata
        XCTAssertTrue(unknown.authors.isEmpty)
    }

    func testSlideFolderAndExistingRecordsNeedNoReviewOrCatalogRewrite() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("JungleSlides-" + UUID().uuidString)
        let shelf = root.appendingPathComponent("Research")
        let slides = shelf.appendingPathComponent("Slides/Session")
        let library = root.appendingPathComponent("Library")
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: slides, withIntermediateDirectories: true)
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        let temp = try cover("Workshop presentation", title: ["Synthetic detector response"],
                             trailing: ["A. Reader", "Example University", "Abstract", "DOI: 10.1111/example"])
        defer { try? fm.removeItem(at: temp) }
        let pdf = slides.appendingPathComponent("sample.pdf")
        try fm.copyItem(at: temp, to: pdf)
        let original = try Data(contentsOf: pdf)
        let store = try LibraryStore(root: library)
        let draft = try await store.prepare(pdf, followOriginal: true)
        XCTAssertEqual(draft.extraction.metadata.kind, .slides)
        let id = try await store.register(shelf)
        try await store.syncRoot(id)
        let rows = try await store.records()
        let fresh = try XCTUnwrap(rows.first)
        XCTAssertEqual(fresh.metadata.kind, .slides)
        XCTAssertEqual(fresh.metadata.category, .slides)
        XCTAssertTrue(Scope.category(.slides).includes(fresh))
        XCTAssertFalse(Scope.category(.other).includes(fresh))
        XCTAssertEqual(fresh.metadata.authors, ["A. Reader"])
        XCTAssertTrue(fresh.metadata[.doi].isEmpty)
        XCTAssertFalse(PDFExtraction.isSlideSource(shelf.appendingPathComponent("SlidesArchive/a.pdf")))
        let db = try SQLite(at: library.appendingPathComponent("library.sqlite"), create: false)
        var old = Metadata()
        old[.type] = MaterialType.preprint.rawValue
        old[.title] = "Old proposed heading"
        old[.abstract] = "Unconfirmed legacy text"
        old.authors = ["Manual Speaker"]
        old.origins["authors"] = .manual
        old.pendingFields = ["title", "type", "abstract"]
        old.publicLookupAllowed = true
        old.providerEvidence = ["Last lookup status": "Needs review"]
        let raw = String(decoding: try JSONEncoder().encode(old), as: UTF8.self)
        try db.execute("UPDATE materials SET metadata_json=? WHERE id=?", [raw, fresh.id.uuidString])
        let reopened = try LibraryStore(root: library)
        try await reopened.syncRoot(id)
        let existing = try await reopened.records()
        XCTAssertEqual(existing.count, 1)
        let slide = try XCTUnwrap(existing.first)
        XCTAssertEqual(slide.id, fresh.id)
        XCTAssertEqual(slide.revision, fresh.revision)
        XCTAssertEqual(slide.metadata.workflow, .slides)
        XCTAssertEqual(slide.metadata.category, .slides)
        XCTAssertTrue(CatalogFilters(type: "Slides").includes(slide))
        XCTAssertFalse(CatalogFilters(type: "Unclassified").includes(slide))
        XCTAssertEqual(slide.metadata[.title], "Synthetic detector response")
        XCTAssertEqual(slide.metadata.authors, ["Manual Speaker"])
        XCTAssertEqual(BibTeX.assess(slide).status, .notRequired)
        XCTAssertTrue(slide.reviewReasons.isEmpty)
        XCTAssertFalse(Scope.unreviewed.includes(slide))
        XCTAssertFalse(LibraryAttention.allCases.contains { $0.includes(slide) })
        XCTAssertEqual(try db.rows("SELECT metadata_json FROM materials") { $0.text(0)! }, [raw])
        try await reopened.update(slide, metadata: slide.metadata, reading: .finished, confirmReview: false)
        let saved = try db.rows("SELECT metadata_json FROM materials") { $0.text(0)! }
        XCTAssertEqual(try JSONDecoder().decode(Metadata.self, from: Data(saved[0].utf8)), old)
        let latest = try await reopened.records()
        try await reopened.setMaterialType(latest, to: MaterialType.lecture.rawValue)
        let corrected = try await reopened.records()
        XCTAssertEqual(corrected.first?.metadata.kind, .lecture)
        try await reopened.setMaterialType(corrected, to: MaterialType.slides.rawValue)
        let manual = try await reopened.records()
        XCTAssertEqual(manual.first?.metadata.origins["type"], .manual)
        XCTAssertEqual(manual.first?.metadata[.title], "Synthetic detector response")
        XCTAssertEqual(manual.first?.metadata.authors, ["Manual Speaker"])
        XCTAssertEqual(try Data(contentsOf: pdf), original)
    }

    func testSlideCategoryForOlderManagedCopiesAndSavedSlideTypes() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("JungleManagedSlides-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let url = try cover("Workshop", title: ["Synthetic optics study"], trailing: ["Ada Reader"])
        defer { try? fm.removeItem(at: url) }
        let store = try LibraryStore(root: root)
        let draft = try await store.prepare(url)
        var old = Metadata()
        old.collections = ["Workshop/sLiDeS/Day 1"]
        old[.type] = MaterialType.unclassified.rawValue
        old[.category] = Category.other.rawValue
        old.pendingFields = ["type"]
        let id = try await store.insert(old, reading: .unread, draft: draft, confirmed: false)
        let rows = try await store.records()
        let deck = try XCTUnwrap(rows.first { $0.id == id })
        XCTAssertEqual(deck.metadata.typeName, "Slides")
        XCTAssertEqual(deck.metadata.category, .slides)
        XCTAssertFalse(LibraryAttention.unclassified.includes(deck))
        XCTAssertFalse(deck.canAutoMatch)
        XCTAssertFalse(deck.canApproveAsIs)
        XCTAssertEqual(deck.metadata[.title], "Synthetic optics study")
        XCTAssertEqual(deck.storedSlideMetadata?[.type], "Unclassified")

        var previous = Metadata()
        previous[.type] = "Slides"
        previous[.category] = "Other research materials"
        XCTAssertEqual(previous.category, .slides)
        XCTAssertEqual(previous[.category], "Other research materials")
        previous.setManualMaterialType("Thesis")
        XCTAssertEqual(previous.category, .publications)
        XCTAssertEqual(previous.workflow, .reference)
    }

    func testInternalHeaderVariationsAndHistoricalLayout() {
        for header in ["LhCb : iNt / 2024 / 017", "LHC8–ANA–2O2X–0YY", "LHCb 2003-091", "LHCb-ANA-20XX-YYY"] {
            XCTAssertNotNil(TitleEvidence.internalID(header), header)
        }
        for header in ["LHCb-PAPER-2021-004","LHCb-CONF-2015-008", "See also LHCb-ANA-2003-091"] {
            XCTAssertNil(TitleEvidence.internalID(header), header)
        }
    }

    func testPublicNoteCoverAndCDSRecordAreIndependentOfJournalStatus() throws {
        let url = try cover("CERN-LHCb-PUB-2024-007", title: ["Synthetic photon calibration"],
                            trailing: ["LHCb-PUB-2024-007", "CDS record: https://cds.cern.ch/record/12345",
                                       "Abstract", "Synthetic example."])
        defer { try? FileManager.default.removeItem(at: url) }
        let m = try PDFExtraction.inspect(url).metadata
        XCTAssertEqual(m.kind, .publicNote)
        XCTAssertEqual(m.workflow, .reference)
        XCTAssertEqual(m[.reportNumber], "LHCb-PUB-2024-007")
        XCTAssertEqual(m[.institution], "CERN")
        XCTAssertEqual(m.cdsRecordURL?.absoluteString, "https://cds.cern.ch/record/12345")
        XCTAssertTrue(m[.publicationStatus].isEmpty)
        XCTAssertNotEqual(m.publicLookupAllowed, true)
        XCTAssertFalse(PublicIdentifier.isInternalMetadata(m))
        var legacy = Metadata()
        legacy[.website] = "https://repository.cern/records/034yx-nt191/?download=1"
        let thesis = ["Doctoral thesis", legacy[.website], "Abstract", "LHCb-PUB-2024-007"]
        DocumentClassification.apply(to: &legacy, openings: [thesis], pages: [thesis.joined(separator: "\n")])
        XCTAssertEqual(legacy.kind, .thesis)
        let record = Material(id: UUID(), metadata: legacy, reading: .unread, imported: Date(), modified: Date(),
                              revision: 1, verified: false, pdfPath: nil, hash: nil, originalName: nil)
        XCTAssertTrue(CatalogFilters(cdsOnly: true).includes(record))
        XCTAssertNil(Metadata.cdsURL("https://cds.cern.ch.example.org/record/12345"))
        XCTAssertNil(Metadata.cdsURL("https://repository.cern/docs/faq"))
        XCTAssertTrue(DocumentIdentity.classify(["LHCb-PUB-2024-007", "Confidential"]).restrictsLookup)
        XCTAssertTrue(DocumentIdentity.classify(["LHCb-INT-2024-007", legacy[.website]]).restrictsLookup)
        XCTAssertEqual(DocumentIdentity.classify(["LHCb-PUB-2024-007", "LHCb-PUB-2024-008"]).disposition, .undetermined)
    }

    func testCDSReportClearsCitationReviewAndExportsWithoutJournalOrDOI() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/examples/LHCb-PUB-2015-016.bib")
        var m = Metadata()
        m.setManualMaterialType(MaterialType.publicNote.rawValue)
        m[.reportNumber] = "LHCb-PUB-2015-016"
        m.providerEvidence = ["Last lookup status": "Needs review"]
        m.publicLookupAllowed = true
        var row = Material(id: UUID(), metadata: m, reading: .unread, imported: Date(), modified: Date(),
                           revision: 1, verified: false, pdfPath: nil, hash: nil, originalName: nil)
        XCTAssertTrue(row.needsCitationDecision)
        row.metadata[.bibtex] = try String(contentsOf: fixture, encoding: .utf8)
        XCTAssertEqual(BibTeX.assess(row).status, .ready)
        XCTAssertFalse(row.needsCitationDecision)
        XCTAssertTrue(CatalogFilters(cdsOnly: true).includes(row))
        let exported = try BibTeX.parseEntry(BibTeX.exportBatch([row], explicitSelection: true).bibtex)
        XCTAssertEqual(exported.fields["number"], m[.reportNumber])
        XCTAssertNil(exported.fields["journal"])
        XCTAssertNil(exported.fields["doi"])
        XCTAssertEqual(exported.fields["author"]?.components(separatedBy: " and").count, 8)
        row.metadata[.reportNumber] = "LHCb-PUB-2015-099"
        XCTAssertFalse(BibTeX.assess(row).isExportable)
        m[.cdsRecord] = "https://cds.cern.ch/record/2042173"
        m[.institution] = "CERN"
        let generated = try BibTeX.parseEntry(BibTeX.generateEntry(from: m).source)
        XCTAssertEqual(generated.type, "techreport")
        XCTAssertEqual(generated.fields["url"], m[.cdsRecord])
        XCTAssertEqual(generated.fields["number"], m[.reportNumber])
        m.pendingFields = ["reportNumber", "cdsRecord"]
        let pending = try BibTeX.parseEntry(BibTeX.generateEntry(from: m).source)
        XCTAssertNil(pending.fields["number"])
        XCTAssertNil(pending.fields["url"])

        var journal = m
        journal[.type] = MaterialType.journal.rawValue
        let candidate = CatalogProposal(origin: .crossrefCatalog, metadata: journal)
        let decision = AutoMatchEngine.evaluate(local: m, route: .exactIdentifier(.reportNumber, m[.reportNumber]),
            discovery: DiscoveryResult(outcome: .exact(candidate), candidates: [candidate], providerNotes: [], hadNetworkFailure: false),
            completedTop: candidate)
        guard case .needsReview(let reason, _, _, _) = decision else { return XCTFail("Accepted the journal version") }
        XCTAssertEqual(reason, "Check the public note citation")
    }
}

extension IdentificationTests {
    func testLegacyAuthorizationCannotDiscloseAnInternalCoverWithPreviouslySavedPublicDOI() async throws {
        let url = try cover("LHCb-ANA-20XX-YYY", title:["Synthetic calibration holdout"])
        defer { try? FileManager.default.removeItem(at:url) }
        var m = Metadata(); m[.title] = "Stale public title"; m[.type] = MaterialType.preprint.rawValue
        m[.doi] = "10.0000/test"; m.authors = ["Example Author"]; m.publicLookupAllowed = true
        let item = Material(id:UUID(),metadata:m,reading:.unread,imported:Date(),modified:Date(),revision:1,verified:false,pdfPath:nil,hash:nil,originalName:nil)
        let spy = URLSessionConfiguration.ephemeral
        spy.protocolClasses = [IdentificationNetworkTrap.self]
        let decision = try await AutoMatchEngine.match(item:item,pdfURL:url,catalog:PublicCatalog(session:URLSession(configuration:spy)))
        guard case .notRequired = decision else { return XCTFail("A private physical cover overrides stale authorization") }
        XCTAssertThrowsError(try DocumentIdentity.lookupEvidence(for:item,pdf:url))
    }
    func testUncertaintyLocalQualityAndCitationDecisionsAreIndependent() throws {
        var m = Metadata()
        m[.title] = "Local reading sample"; m.pendingFields = ["title"]
        m.identification = .classify(["LHCb Collaboration","Draft v2","Local reading sample"])
        XCTAssertEqual(m.identification?.disposition,.potentiallyPrivate)
        XCTAssertTrue(PublicIdentifier.isInternalMetadata(m))
        var row = Material(id:UUID(),metadata:m,reading:.unread,imported:Date(),modified:Date(),revision:1,verified:false,pdfPath:nil,hash:nil,originalName:nil)
        XCTAssertFalse(Scope.unreviewed.includes(row)); XCTAssertTrue(LibraryAttention.title.includes(row))
        m.identification = .classify(["Detector response","Doctoral thesis","Example University"]); row.metadata = m
        XCTAssertFalse(PublicIdentifier.isInternalMetadata(m))
        XCTAssertTrue(LibraryAttention.authorization.includes(row)); XCTAssertFalse(Scope.unreviewed.includes(row))
        m.publicLookupAllowed = true; m.providerEvidence = ["Last lookup status":"Needs review","Last lookup reason":"Two conflicting editions"]; row.metadata = m
        XCTAssertTrue(Scope.unreviewed.includes(row)); XCTAssertFalse(Scope.unreviewed.includes(row,matchingIDs:[row.id]))
    }
}
private final class IdentificationNetworkTrap: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { XCTFail("Private input reached the network transport"); client?.urlProtocol(self,didFailWithError:URLError(.cancelled)) }
    override func stopLoading() {}
}

extension IdentificationTests {
    func testRecordedProviderEvidenceAndTypesetterCorrections() throws {
        let fixtures = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/acceptance/recordings")
        let data = try Data(contentsOf:fixtures.appendingPathComponent("inspire-688948.json"))
        let source = try String(contentsOf:fixtures.appendingPathComponent("inspire-688948.bib"),encoding:.utf8)
        let result = try PublicCatalog().inspire(data,id:PublicIdentifier(.inspire,"688948"))
        XCTAssertEqual(result.metadata[.doi],"10.1016/j.physletb.2005.09.014")
        XCTAssertEqual(try BibTeX.normalizeProvider(source,metadata:result.metadata,provider:.inspireCatalog).key,"Gronau:2005kz")
        var thesis = Metadata(); thesis[.institution] = "Synthetic University"
        let raw = "@phdthesis{example,author={Surname, Name},title={Example},year={2020}}"
        let exported = try BibTeX.normalizeProvider(raw,metadata:thesis,provider:.dataCite)
        XCTAssertTrue(exported.source.contains("school={Synthetic University}"))
        var preprint = Metadata(); preprint[.arxiv] = "2501.00001"
        let draft = try BibTeX.normalizeProvider("@article{synthetic,year=2025,eprint={2501.00001}}",metadata:preprint,provider:.inspireCatalog)
        XCTAssertTrue(draft.source.hasPrefix("@misc{synthetic")); XCTAssertTrue(draft.source.contains("howpublished={arXiv:2501.00001}"))
    }
}

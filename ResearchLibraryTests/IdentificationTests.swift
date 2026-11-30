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

    func testInternalHeaderVariationsAndHistoricalLayout() {
        for header in ["LhCb : iNt / 2024 / 017", "LHC8–ANA–2O2X–0YY", "LHCb 2003-091", "LHCb-ANA-20XX-YYY"] {
            XCTAssertNotNil(TitleEvidence.internalID(header), header)
        }
        for header in ["LHCb-PAPER-2021-004","LHCb-CONF-2015-008", "See also LHCb-ANA-2003-091"] {
            XCTAssertNil(TitleEvidence.internalID(header), header)
        }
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

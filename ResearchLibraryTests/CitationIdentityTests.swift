import NaturalLanguage
import XCTest
@testable import ResearchLibrary

extension LibraryTests {
    func testConflictingConfirmedDOIIsReportedAndOtherReferencesStillExport() throws {
        var m = Metadata(); m[.title] = "Detector study"; m[.doi] = "10.1234/correct"
        m[.bibtex] = "@article{first,title={Detector study},author={A. Reader},journal={Example},year=2020,doi={10.1234/wrong}}"
        let row = Material(id:UUID(),metadata:m,reading:.reading,imported:Date(),modified:Date(),revision:1,verified:true,pdfPath:nil,hash:nil,originalName:nil)
        let proposal = CatalogProposal(origin:.crossrefCatalog,metadata:m)
        let decision = AutoMatchEngine.evaluate(local:m,route:.exactIdentifier(.doi,m[.doi]),
            discovery:DiscoveryResult(outcome:.exact(proposal),candidates:[proposal],providerNotes:[],hadNetworkFailure:false),completedTop:proposal)
        guard case .needsReview(let reason,_,_,_) = decision else { return XCTFail("Accepted the wrong provider citation DOI") }
        XCTAssertEqual(reason,"Provider citation identifiers disagree")
        XCTAssertTrue(row.needsCitationDecision)
        XCTAssertFalse(BibTeX.assess(row).isExportable)
        XCTAssertThrowsError(try BibTeX.entry(for:row))
        var good = row; good.metadata[.doi] = "https://doi.org/10.1234/wrong"
        let export = try BibTeX.exportBatch([row,good],explicitSelection:false)
        XCTAssertEqual(export.exportedCount,1); XCTAssertEqual(export.skipped.count,1)
        var unconfirmed = row; unconfirmed.metadata.pendingFields = ["doi"]
        XCTAssertNil(BibTeX.identityConflict(try BibTeX.parseEntry(m[.bibtex]),metadata:unconfirmed.metadata))
    }
    func testRecordedArticleAndAddendumHaveDistinctDOIs() throws {
        let directory = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/acceptance/recordings")
        let data = try Data(contentsOf:directory.appendingPathComponent("inspire-1852846-identifiers.json"))
        let raw = try String(contentsOf:directory.appendingPathComponent("inspire-1852846.bib"),encoding:.utf8)
        let catalog = PublicCatalog()
        let proposal = try catalog.inspire(data,id:PublicIdentifier(.inspire,"1852846"))
        let primary = "10.1038/s41567-021-01478-8"
        let supplement = "10.1038/s41567-023-02095-3"
        XCTAssertEqual(try BibTeX.parseEntry(raw).fields["doi"],supplement)
        let result = try BibTeX.normalizeProvider(raw,metadata:proposal.metadata,provider:.inspireCatalog,evidence:proposal.evidence)
        let entry = try BibTeX.parseEntry(result.source)
        XCTAssertEqual(entry.fields["doi"],primary)
        XCTAssertEqual(entry.fields["year"],proposal.metadata[.year])
        XCTAssertEqual(entry.fields["pages"],"277--282")
        XCTAssertTrue(entry.fields["note"]?.contains("Addendum") == true)
        XCTAssertTrue(result.changes.contains(where: { $0.contains(supplement) }))
        XCTAssertThrowsError(try catalog.inspire(data,id:PublicIdentifier(.doi,supplement)))
        let unmatched = try BibTeX.normalizeProvider(raw,metadata:proposal.metadata,provider:.inspireCatalog)
        XCTAssertEqual(try BibTeX.parseEntry(unmatched.source).fields["doi"],supplement)
    }
    func testLocalAuthorCheckReportsOnlyExistingIdentifiers() throws {
        var m = Metadata(); m[.title] = "Detector monitoring"
        let tagger = NLTagger(tagSchemes:[.nameType])
        let check = LocalBylineCheck.assess(lines:["Maya Okafor","Physics Department"],metadata:m,using:tagger)
        XCTAssertEqual(check.proposedTitle,"Detector monitoring")
        XCTAssertNil(check.candidateRecordIdentifier)
        XCTAssertFalse(check.unresolvedQuestions.isEmpty)
        XCTAssertEqual(m.authors,[])
        m[.doi] = "10.1234/printed"
        XCTAssertEqual(LocalBylineCheck.assess(lines:[],metadata:m,using:tagger).candidateRecordIdentifier,"10.1234/printed")
    }
    func testScientificContradictionsRequireCitationReview() {
        let localTitle = #"Observation of the decay $B^+ \to K^+ \pi^0$"#
        for (lhs,rhs) in [
            (localTitle,#"Observation of the decay $B^+ \to K^- \pi^0$"#),
            (localTitle,#"Observation of the decay $B^+ \to D^+ \pi^0$"#),
            (#"Measurement of $\bar{B}^0$ decays"#,"Measurement of B⁰ decays"),
            (#"Measurement of $K_{c}$ decays"#,#"Measurement of $K^{c}$ decays"#)
        ] {
            var local = Metadata(); local[.title] = lhs; local.authors = ["Reader, A."]
            var candidate = local; candidate[.title] = rhs
            candidate[.bibtex] = "@article{Study,title={" + rhs + "},author={Reader, A.},journal={J},year=2020}"
            let proposal = CatalogProposal(origin:.crossrefCatalog,metadata:candidate)
            let discovery = DiscoveryResult(outcome:.exact(proposal),candidates:[proposal],providerNotes:[],hadNetworkFailure:false)
            let decision = AutoMatchEngine.evaluate(local:local,route:.titleAndCreator(title:lhs,creator:"Reader"),discovery:discovery,completedTop:proposal)
            guard case .needsReview(let reason,_,_,_) = decision else { return XCTFail("Accepted conflicting scientific identities: " + rhs) }
            XCTAssertEqual(reason,"Scientific notation differs")
        }
    }

    func testMathBibTeXPreservesDelimitersRadicandAndXMLProse() throws {
        var m = Metadata()
        m[.title] = #"Yield at \(\Lambda_b^0 \to K^-\) and √s; $Λb$"#
        let generated = try BibTeX.generateEntry(from:m).source
        XCTAssertTrue(generated.contains(#"\(\Lambda_b^0 \to K^-\)"#))
        XCTAssertTrue(generated.contains(#"\sqrt{s}"#))
        XCTAssertTrue(generated.contains(#"$\Lambda{}b$"#))
        let bib = #"@article{Report,title="R&amp;D of <mml:math><mml:msub><mml:mi>η</mml:mi><mml:mi>c</mml:mi></mml:msub></mml:math>",author={Reader, A.},year=2020,journal={Report}}"#
        let normalized = try BibTeX.normalizeProvider(bib,metadata:m,provider:.crossrefCatalog)
        XCTAssertEqual(try BibTeX.parseEntry(normalized.source).fields["title"],#"{R\&D of $\eta_c$}"#)
    }
}

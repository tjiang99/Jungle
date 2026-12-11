import AppKit
import CoreText
import Foundation
import XCTest
@testable import ResearchLibrary

final class NavigationAndClassificationTests: XCTestCase {
    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writePDF(to url: URL, lines: [String]) throws {
        var box = CGRect(x: 0, y: 0, width: 540, height: 720)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw NSError(domain: "TestPDF", code: 1)
        }
        ctx.beginPDFPage(nil)
        for (idx, line) in lines.enumerated() {
            let font = CTFontCreateWithName((idx == 0 ? "Helvetica-Bold" : "Helvetica") as CFString, idx == 0 ? 18 : 12, nil)
            let attr = NSAttributedString(string: line, attributes: [.font: font])
            ctx.textPosition = CGPoint(x: 36, y: 650 - CGFloat(idx * 24))
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        ctx.endPDFPage()
        ctx.closePDF()
    }

    func testManualMaterialTypeSingleAndBatchPreservesIdentityMetadataAndLinks() async throws {
        let dir = try makeTempDir("RL-NavType")
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = dir.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)

        let store = try LibraryStore(root: lib)

        var m1 = Metadata()
        m1[.title] = #"First observation of $\Lambda_b^0 \to \eta_c(1S)pK^-$"#
        m1[.type] = MaterialType.unclassified.rawValue
        m1[.notePath] = "Papers/LbToEtacPK.md"
        m1[.vault] = "/tmp/SyntheticVault"
        m1.authors = ["Aaij, R.", "Beteta, C. A."]
        m1.collections = ["CharmlessBdecay/Run3"]
        m1.tags = ["amplitude", "charmonium"]
        m1.pendingFields = ["type"]
        let id1 = try await store.insert(m1, reading: .reading, confirmed: false)

        var m2 = Metadata()
        m2[.title] = "Calorimeter timing calibration study"
        m2[.type] = MaterialType.preprint.rawValue
        m2.authors = ["Smith, J."]
        m2.collections = ["ECAL"]
        m2.tags = ["calibration"]
        let id2 = try await store.insert(m2, reading: .finished, confirmed: true)

        // Single manual change: Unclassified -> Journal article
        let initial = try await store.records()
        let r1 = try XCTUnwrap(initial.first { $0.id == id1 })
        try await store.setMaterialType([r1], to: MaterialType.journal.rawValue)

        let afterSingle = try await store.records()
        let updated1 = try XCTUnwrap(afterSingle.first { $0.id == id1 })
        XCTAssertEqual(updated1.id, id1)
        XCTAssertEqual(updated1.metadata.typeName, MaterialType.journal.rawValue)
        XCTAssertEqual(updated1.metadata.category, .publications)
        XCTAssertEqual(updated1.metadata.origins["type"], .manual)
        XCTAssertEqual(updated1.metadata.origins["category"], .manual)
        XCTAssertFalse(updated1.metadata.pendingFields?.contains("type") == true)
        XCTAssertEqual(updated1.metadata[.title], m1[.title])
        XCTAssertEqual(updated1.metadata.authors, m1.authors)
        XCTAssertEqual(updated1.reading, .reading)
        XCTAssertEqual(updated1.metadata.collections, ["CharmlessBdecay/Run3"])
        XCTAssertEqual(updated1.metadata.tags, ["amplitude", "charmonium"])
        XCTAssertEqual(updated1.metadata[.notePath], "Papers/LbToEtacPK.md")
        XCTAssertEqual(updated1.metadata[.vault], "/tmp/SyntheticVault")

        // Batch manual change to a custom material type
        let r2 = try XCTUnwrap(afterSingle.first { $0.id == id2 })
        try await store.setMaterialType([updated1, r2], to: "Detector memo")

        // Reopen database from disk to verify persistence
        let reopened = try LibraryStore(root: lib, allowCreate: false)
        let persisted = try await reopened.records()
        let p1 = try XCTUnwrap(persisted.first { $0.id == id1 })
        let p2 = try XCTUnwrap(persisted.first { $0.id == id2 })

        XCTAssertEqual(p1.metadata.typeName, "Detector memo")
        XCTAssertEqual(p1.metadata.origins["type"], .manual)
        XCTAssertEqual(p1.metadata.category, .other)
        XCTAssertEqual(p1.metadata[.notePath], "Papers/LbToEtacPK.md")
        XCTAssertEqual(p1.metadata.collections, ["CharmlessBdecay/Run3"])
        XCTAssertEqual(p1.reading, .reading)

        XCTAssertEqual(p2.metadata.typeName, "Detector memo")
        XCTAssertEqual(p2.metadata.origins["type"], .manual)
        XCTAssertEqual(p2.metadata.collections, ["ECAL"])
        XCTAssertEqual(p2.reading, .finished)
    }

    func testLocalApprovalLeavesThesisUnchangedAndCanBeReopened() async throws {
        let dir = try makeTempDir("Jungle-LocalReview")
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        defer {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        let store = try LibraryStore(root: dir, reviewSuite: suite)
        var m = Metadata()
        m[.type] = MaterialType.thesis.rawValue
        m[.title] = "Synthetic unpublished thesis"
        m.authors = ["Ada Reader"]
        m.pendingFields = ["title", "authors"]
        m.publicLookupAllowed = true
        m.providerEvidence = ["Last lookup status": "Needs review", "Last lookup reason": "No reliable match"]
        let id = try await store.insert(m, reading: .reading, confirmed: false)
        let second = try await store.insert(m, reading: .unread, confirmed: false)
        let db = try SQLite(at: dir.appendingPathComponent("library.sqlite"), create: false)
        func snapshot() throws -> [String] {
            try db.rows("SELECT metadata_json,revision,modified,verified,reading FROM materials WHERE id=?", [id.uuidString]) {
                row in (0...4).map { row.text(Int32($0)) ?? "" }.joined(separator: "|")
            }
        }
        let original = try snapshot()
        let before = try await store.records()
        let thesis = try XCTUnwrap(before.first { $0.id == id })
        XCTAssertTrue(thesis.needsCitationDecision)
        try await store.setLocalApproval(true, for: thesis)
        let reopened = try LibraryStore(root: dir, reviewSuite: suite)
        let records = try await reopened.records()
        let accepted = try XCTUnwrap(records.first { $0.id == id })
        XCTAssertTrue(accepted.approvedAsIs)
        XCTAssertFalse(accepted.verified)
        XCTAssertEqual(accepted.metadata, thesis.metadata)
        XCTAssertEqual(try snapshot(), original)
        XCTAssertFalse(Scope.unreviewed.includes(accepted))
        XCTAssertEqual(records.filter { Scope.unreviewed.includes($0) }.map(\.id), [second])
        XCTAssertTrue(accepted.reviewReasons.isEmpty)
        XCTAssertFalse(accepted.canAutoMatch)
        XCTAssertTrue(BatchCitationRequest(items: [accepted]).items.isEmpty)
        XCTAssertEqual(BibTeX.displayAssessment(accepted).status, .approvedAsIs)
        XCTAssertFalse(BibTeX.displayAssessment(accepted).isExportable)
        XCTAssertEqual(BibTeX.assess(accepted).status, .needsReview)
        XCTAssertThrowsError(try BibTeX.exportBatch([accepted], explicitSelection: false)) {
            XCTAssertTrue($0.localizedDescription.contains("No ready citations"))
        }
        guard case .preserved = try await AutoMatchEngine.match(item: accepted) else {
            return XCTFail("An approved thesis must skip automatic matching")
        }
        try await reopened.setLocalApproval(false, for: accepted)
        let restored = try await reopened.records()
        XCTAssertTrue(try XCTUnwrap(restored.first { $0.id == id }).needsCitationDecision)
        XCTAssertEqual(try snapshot(), original)

        try await reopened.setLocalApproval(true, for: thesis)
        try await reopened.update(thesis, metadata: thesis.metadata, reading: .finished, confirmReview: false)
        let afterReading = try await reopened.records()
        let read = try XCTUnwrap(afterReading.first { $0.id == id })
        XCTAssertTrue(read.approvedAsIs)
        var revised = read.metadata
        revised[.doi] = "10.1234/now-available"
        try await reopened.update(read, metadata: revised, reading: .finished, confirmReview: false)
        let changed = try await reopened.records()
        XCTAssertTrue(try XCTUnwrap(changed.first { $0.id == id }).needsCitationDecision)
        do {
            try await reopened.setLocalApproval(true, for: read)
            XCTFail("A stale approval must be refused")
        } catch { XCTAssertTrue(error.localizedDescription.contains("changed")) }
    }

    func testChangingToAnalysisNoteDisablesLookupClearsNeedsReviewAndPreservesOptionalBibTeX() async throws {
        let dir = try makeTempDir("RL-ToAnalysis")
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = dir.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)

        let store = try LibraryStore(root: lib)

        // Record 1: Reference material currently in Needs review with lookup enabled
        var m1 = Metadata()
        m1[.title] = "Preliminary angular fit cross-checks"
        m1[.type] = MaterialType.preprint.rawValue
        m1.publicLookupAllowed = true
        m1.providerEvidence = [
            "Last lookup status": CitationStatus.needsReview.rawValue,
            "Last lookup reason": "Multiple plausible candidates",
            "Last lookup detail": "Compare candidates locally."
        ]
        let id1 = try await store.insert(m1, reading: .reading)

        // Record 2: Reference material with optional existing BibTeX and citation key
        var m2 = Metadata()
        m2[.title] = "Internal trigger performance writeup"
        m2[.type] = MaterialType.report.rawValue
        m2.authors = ["Trigger Group"]
        m2[.year] = "2026"
        m2[.citationKey] = "InternalTrig:2026"
        m2[.bibtex] = "@techreport{InternalTrig:2026, author={Trigger Group}, title={Internal trigger performance writeup}, year={2026}}"
        m2.publicLookupAllowed = true
        let id2 = try await store.insert(m2, reading: .unread)

        let initial = try await store.records()
        let before1 = try XCTUnwrap(initial.first { $0.id == id1 })
        let before2 = try XCTUnwrap(initial.first { $0.id == id2 })
        XCTAssertTrue(before1.needsCitationDecision, "Reference with pending review reason should start in Needs review")
        XCTAssertTrue(Scope.unreviewed.includes(before1))

        // Change both to Analysis note
        try await store.setMaterialType([before1, before2], to: MaterialType.analysis.rawValue)

        let after = try await store.records()
        let a1 = try XCTUnwrap(after.first { $0.id == id1 })
        let a2 = try XCTUnwrap(after.first { $0.id == id2 })

        for rec in [a1, a2] {
            XCTAssertEqual(rec.metadata.typeName, MaterialType.analysis.rawValue)
            XCTAssertEqual(rec.metadata.workflow, .analysis)
            XCTAssertEqual(rec.metadata.category, .analysis)
            XCTAssertEqual(rec.metadata.origins["type"], .manual)
            XCTAssertEqual(rec.metadata.publicLookupAllowed, false)
            XCTAssertTrue(PublicIdentifier.isInternalMetadata(rec.metadata))
            XCTAssertFalse(rec.needsCitationDecision)
            XCTAssertFalse(Scope.unreviewed.includes(rec))
            XCTAssertTrue(rec.reviewReasons.isEmpty)
        }

        // Record without BibTeX reports Not required; record with optional BibTeX preserves it intact
        XCTAssertEqual(BibTeX.assess(a1).status, .notRequired)
        XCTAssertEqual(BibTeX.assess(a2).status, .ready)
        XCTAssertEqual(a2.metadata[.citationKey], "InternalTrig:2026")
        XCTAssertTrue(a2.metadata[.bibtex].contains("InternalTrig:2026"))
    }

    func testChangingFromAnalysisNoteNeverAutoAuthorizesLookupAndProtectsInternalIdentifiers() async throws {
        let dir = try makeTempDir("RL-FromAnalysis")
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = dir.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)

        let store = try LibraryStore(root: lib)

        // Case A: Analysis note with genuine internal cover markers & LHCb-ANA noteID
        var internalNote = Metadata()
        internalNote[.title] = "Run 3 tracking efficiency note"
        internalNote[.type] = MaterialType.analysis.rawValue
        internalNote[.noteID] = "LHCb-ANA-2026-042"
        internalNote[.reportNumber] = "LHCb-ANA-2026-042"
        internalNote.identification = DocumentIdentity(
            disposition: .internalNote,
            reasons: ["Internal identifier on the opening page"],
            identifier: "LHCb-ANA-2026-042"
        )
        internalNote.publicLookupAllowed = false
        let idInternal = try await store.insert(internalNote, reading: .reading)

        // Case B: Non-internal document previously misclassified as Analysis note
        var plainNote = Metadata()
        plainNote[.title] = "Precision measurement of charm mixing"
        plainNote[.type] = MaterialType.analysis.rawValue
        plainNote.workflowOverride = .analysis
        plainNote.authors = ["Aaij, R."]
        plainNote[.year] = "2024"
        plainNote.publicLookupAllowed = false
        let idPlain = try await store.insert(plainNote, reading: .unread)

        let initial = try await store.records()
        let rInternal = try XCTUnwrap(initial.first { $0.id == idInternal })
        let rPlain = try XCTUnwrap(initial.first { $0.id == idPlain })

        try await store.setMaterialType([rInternal, rPlain], to: MaterialType.journal.rawValue)

        let after = try await store.records()
        let uInternal = try XCTUnwrap(after.first { $0.id == idInternal })
        let uPlain = try XCTUnwrap(after.first { $0.id == idPlain })

        // Internal markers must STILL block external disclosure and never authorize lookup
        XCTAssertEqual(uInternal.metadata.typeName, MaterialType.journal.rawValue)
        XCTAssertEqual(uInternal.metadata.origins["type"], .manual)
        XCTAssertEqual(uInternal.metadata.publicLookupAllowed, false)
        XCTAssertTrue(PublicIdentifier.isInternalMetadata(uInternal.metadata))
        XCTAssertTrue(PublicIdentifier.options(uInternal.metadata, includePending: true).isEmpty)
        XCTAssertNil(PublicIdentifier.forBatch(uInternal.metadata))

        // Plain record reclassified away from Analysis note becomes reference, but NEVER auto-authorizes lookup
        XCTAssertEqual(uPlain.metadata.typeName, MaterialType.journal.rawValue)
        XCTAssertEqual(uPlain.metadata.workflow, .reference)
        XCTAssertNil(uPlain.metadata.workflowOverride)
        XCTAssertEqual(uPlain.metadata.publicLookupAllowed, false)
        XCTAssertEqual(BibTeX.assess(uPlain).status, .notAuthorized)
    }

    func testManualClassificationProtectedFromAutomaticOverwriteButReclassifiableExplicitly() async throws {
        let dir = try makeTempDir("RL-ManualProtect")
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = dir.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)

        let pdfURL = dir.appendingPathComponent("SyntheticPreprint.pdf")
        try writePDF(to: pdfURL, lines: [
            "Preprint",
            "arXiv:2401.12345v1 [hep-ex] 15 Jan 2024",
            "Measurement of synthetic meson branching fractions",
            "A. Researcher, B. Scientist",
            "Abstract",
            "A synthetic preprint fixture used to test classification protection."
        ])

        let store = try LibraryStore(root: lib)
        let draft = try await store.prepare(pdfURL)
        let id = try await store.insert(draft.extraction.metadata, reading: .unread, draft: draft, confirmed: false)

        let initialRecs = try await store.records()
        let loaded = try XCTUnwrap(initialRecs.first { $0.id == id })
        // User manually classifies this PDF as a Lecture note
        try await store.setMaterialType([loaded], to: MaterialType.lecture.rawValue)

        // 1. Automatic rescan must not overwrite manual material type
        try await store.rescan()
        let rescanRecs = try await store.records()
        let afterRescan = try XCTUnwrap(rescanRecs.first { $0.id == id })
        XCTAssertEqual(afterRescan.metadata.typeName, MaterialType.lecture.rawValue)
        XCTAssertEqual(afterRescan.metadata.origins["type"], .manual)

        // 2. Automatic local identification must not overwrite manual material type
        let rows = try await store.identify([afterRescan], apply: true)
        XCTAssertEqual(rows.count, 1)
        XCTAssertFalse(rows[0].appliedFields.contains("type"))
        let identifyRecs = try await store.records()
        let afterIdentify = try XCTUnwrap(identifyRecs.first { $0.id == id })
        XCTAssertEqual(afterIdentify.metadata.typeName, MaterialType.lecture.rawValue)
        XCTAssertEqual(afterIdentify.metadata.origins["type"], .manual)

        // 3. Online catalog enrichment defaults must not overwrite manual material type
        var onlineMeta = Metadata()
        onlineMeta[.title] = "Measurement of synthetic meson branching fractions"
        onlineMeta[.type] = MaterialType.journal.rawValue
        onlineMeta[.year] = "2024"
        let proposal = CatalogProposal(origin: .inspireCatalog, metadata: onlineMeta)
        let defaultSelected = proposal.defaults(for: afterIdentify.metadata)
        XCTAssertFalse(defaultSelected.contains("type"), "Online defaults must never overwrite a manual material type")
        try await store.applyCatalog(proposal, selected: defaultSelected, to: afterIdentify)
        let catalogRecs = try await store.records()
        let afterCatalog = try XCTUnwrap(catalogRecs.first { $0.id == id })
        XCTAssertEqual(afterCatalog.metadata.typeName, MaterialType.lecture.rawValue)

        // 4. Explicit user-initiated reclassification allows reconsidering the saved type
        var repair = try await store.previewRepair(afterCatalog, mode: .classification)
        XCTAssertTrue(repair.keys.contains("type"), "Explicit reclassification should propose the PDF's detected type")
        XCTAssertFalse(repair.selected.contains("type"), "Manual type must not be auto-checked by default")
        XCTAssertTrue(repair.isToggleable("type"), "User must be able to opt-in to reconsider a manual type during explicit reclassification")
        repair.selected.insert("type")
        try await store.applyRepairs([repair])

        let reclassifyRecs = try await store.records()
        let afterExplicitReclassify = try XCTUnwrap(reclassifyRecs.first { $0.id == id })
        XCTAssertEqual(afterExplicitReclassify.metadata.typeName, MaterialType.preprint.rawValue)
    }

    @MainActor
    func testContextualFilteringWithinCollectionScopedCountsAndSidebarPersistence() throws {
        let suite = "org.researchlibrary.tests." + UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        setenv("RESEARCHLIBRARY_TEST_PREFERENCES", suite, 1)
        defer { unsetenv("RESEARCHLIBRARY_TEST_PREFERENCES") }

        let ws = Workspace()
        func makeRecord(title: String, type: MaterialType, reading: ReadingState, collections: [String], tags: [String]) -> Material {
            var m = Metadata()
            m[.title] = title
            m[.type] = type.rawValue
            m[.category] = type.category.rawValue
            m.collections = collections
            m.tags = tags
            return Material(
                id: UUID(), metadata: m, reading: reading,
                imported: Date(), modified: Date(), revision: 1, verified: true,
                pdfPath: nil, hash: nil, originalName: nil
            )
        }

        ws.records = [
            makeRecord(title: "Run 3 B-decay note", type: .analysis, reading: .reading, collections: ["CharmlessBdecay/Run3"], tags: ["amplitude", "calibration"]),
            makeRecord(title: "Run 3 journal paper", type: .journal, reading: .finished, collections: ["CharmlessBdecay/Run3"], tags: ["amplitude"]),
            makeRecord(title: "Legacy preprint", type: .preprint, reading: .unread, collections: ["CharmlessBdecay/Legacy"], tags: ["legacy"]),
            makeRecord(title: "ECAL calibration book", type: .book, reading: .reading, collections: ["ECAL"], tags: ["ecal"])
        ]

        // Scope to parent collection CharmlessBdecay -> includes Run3 + Legacy, excludes ECAL
        ws.scope = .collection("CharmlessBdecay")
        XCTAssertEqual(ws.scopeTitle, "CharmlessBdecay")
        XCTAssertEqual(ws.scopedRecords.count, 3)
        XCTAssertEqual(ws.visible.count, 3)

        // In-scope counts must exclude ECAL's Book and #ecal tag
        let typeMap = Dictionary(uniqueKeysWithValues: ws.scopedTypeCounts.map { ($0.name, $0.count) })
        XCTAssertEqual(typeMap[MaterialType.analysis.rawValue], 1)
        XCTAssertEqual(typeMap[MaterialType.journal.rawValue], 1)
        XCTAssertEqual(typeMap[MaterialType.preprint.rawValue], 1)
        XCTAssertNil(typeMap[MaterialType.book.rawValue])

        let tagMap = Dictionary(uniqueKeysWithValues: ws.scopedTagCounts.map { ($0.name, $0.count) })
        XCTAssertEqual(tagMap["amplitude"], 2)
        XCTAssertEqual(tagMap["calibration"], 1)
        XCTAssertNil(tagMap["ecal"])

        // Compose Type + Reading Status + Tag filters within CharmlessBdecay
        ws.filters.type = MaterialType.analysis.rawValue
        ws.filters.reading = ReadingState.reading.rawValue
        ws.filters.tag = "calibration"
        XCTAssertEqual(ws.visible.count, 1)
        XCTAssertEqual(ws.visible.first?.displayTitle, "Run 3 B-decay note")

        // Reset filters restores the full collection
        ws.filters = CatalogFilters()
        XCTAssertEqual(ws.visible.count, 3)

        // Sidebar collapse/expand persistence across Workspace relaunch
        XCTAssertTrue(ws.isSidebarExpanded("section.library"))
        XCTAssertTrue(ws.isSidebarExpanded("section.collections"))
        XCTAssertTrue(ws.isSidebarExpanded("section.maintenance"))
        XCTAssertTrue(ws.isSidebarExpanded("collection.CharmlessBdecay"))

        ws.setSidebarExpanded("section.maintenance", false)
        ws.setSidebarExpanded("collection.CharmlessBdecay", false)
        XCTAssertFalse(ws.isSidebarExpanded("section.maintenance"))
        XCTAssertFalse(ws.isSidebarExpanded("collection.CharmlessBdecay"))

        let relaunched = Workspace()
        XCTAssertTrue(relaunched.isSidebarExpanded("section.library"))
        XCTAssertTrue(relaunched.isSidebarExpanded("section.collections"))
        XCTAssertFalse(relaunched.isSidebarExpanded("section.maintenance"))
        XCTAssertFalse(relaunched.isSidebarExpanded("collection.CharmlessBdecay"))
    }
}

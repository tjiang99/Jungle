import Foundation
import XCTest
@testable import ResearchLibrary

final class JungleAuditAndBrandingTests: XCTestCase {
    func testRedirectSecurityPolicyBlocksPublicSuffixConfusionAndHTTPDowngrade() {
        // Legitimate same-host and provider subdomain redirects
        XCTAssertTrue(CatalogRedirects.isAllowedRedirect(from: "inspirehep.net", to: URL(string: "https://inspirehep.net/api/literature/1808401")))
        XCTAssertTrue(CatalogRedirects.isAllowedRedirect(from: "doi.org", to: URL(string: "https://data.crossref.org/10.1103/PhysRevD.102.112012")))
        XCTAssertTrue(CatalogRedirects.isAllowedRedirect(from: "dx.doi.org", to: URL(string: "https://api.datacite.org/dois/10.48550/arXiv.2007.11292")))
        XCTAssertTrue(CatalogRedirects.isAllowedRedirect(from: "openlibrary.org", to: URL(string: "https://archive.org/metadata/example")))
        XCTAssertTrue(CatalogRedirects.isAllowedRedirect(from: "export.arxiv.org", to: URL(string: "https://arxiv.org/abs/2007.11292")))

        // Blocked: HTTP downgrade, multi-label public-suffix confusion, arbitrary external host
        XCTAssertFalse(CatalogRedirects.isAllowedRedirect(from: "inspirehep.net", to: URL(string: "http://inspirehep.net/api/literature/1")))
        XCTAssertFalse(CatalogRedirects.isAllowedRedirect(from: "good.co.uk", to: URL(string: "https://evil.co.uk/phish")))
        XCTAssertFalse(CatalogRedirects.isAllowedRedirect(from: "doi.org", to: URL(string: "https://evil.example.org/payload")))
        XCTAssertFalse(CatalogRedirects.isAllowedRedirect(from: "api.crossref.org", to: URL(string: "https://notcrossref.org/works")))
        XCTAssertFalse(CatalogRedirects.isAllowedRedirect(from: "inspirehep.net", to: URL(string: "file:///etc/passwd")))
    }

    func testPublicCatalogRejectsNonHTTPSInitialRequest() async {
        let catalog = PublicCatalog()
        do {
            _ = try await catalog.get(URL(string: "http://inspirehep.net/api/literature/1")!)
            XCTFail("Expected non-HTTPS URL to be rejected before network dispatch")
        } catch let error as CatalogFailure {
            if case .invalid = error {
                // Expected rejection of non-HTTPS initial URL
            } else {
                XCTFail("Expected CatalogFailure.invalid, got \(error)")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testURLSchemeAcceptsLegacyResearchLibraryAndJungleAlias() {
        let docID = UUID()
        let catID = UUID().uuidString

        let legacy = URL(string: "researchlibrary://open?id=\(docID.uuidString)")!
        let qualified = URL(string: "researchlibrary://open?id=\(docID.uuidString)&catalog=\(catID)")!
        let jungleAlias = URL(string: "jungle://open?id=\(docID.uuidString)&catalog=\(catID)")!
        let jungleLegacy = URL(string: "jungle://open?id=\(docID.uuidString)")!
        let unsafeScheme = URL(string: "javascript://open?id=\(docID.uuidString)")!
        let badPath = URL(string: "jungle://open/extra?id=\(docID.uuidString)")!
        let badHost = URL(string: "jungle://delete?id=\(docID.uuidString)")!

        XCTAssertEqual(NoteFiles.recordID(legacy)?.id, docID)
        XCTAssertNil(NoteFiles.recordID(legacy)?.catalog)
        XCTAssertEqual(NoteFiles.recordID(qualified)?.id, docID)
        XCTAssertEqual(NoteFiles.recordID(qualified)?.catalog, catID)
        XCTAssertEqual(NoteFiles.recordID(jungleAlias)?.id, docID)
        XCTAssertEqual(NoteFiles.recordID(jungleAlias)?.catalog, catID)
        XCTAssertEqual(NoteFiles.recordID(jungleLegacy)?.id, docID)
        XCTAssertNil(NoteFiles.recordID(unsafeScheme))
        XCTAssertNil(NoteFiles.recordID(badPath))
        XCTAssertNil(NoteFiles.recordID(badHost))
    }

    func testExistingResearchLibraryCatalogOpensCleanlyUnderJungleBranding() async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("Jungle-Compat-" + UUID().uuidString)
        let lib = temp.appendingPathComponent("Library")
        let vault = temp.appendingPathComponent("Vault")
        try fm.createDirectory(at: lib, withIntermediateDirectories: true)
        try fm.createDirectory(at: vault.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }

        let store = try LibraryStore(root: lib)
        var meta = Metadata()
        meta[.title] = #"First observation of the decay $\Lambda_b^0 \to \eta_c(1S)pK^-$"#
        meta[.citationKey] = "LHCb:2020kkc"
        meta[.bibtex] = "@article{LHCb:2020kkc, title={First observation of the decay $\\Lambda_b^0 \\to \\eta_c(1S)pK^-$}, year={2020}}"
        meta[.summary] = "Archived legacy researcher summary preserved across rebrand."
        meta.authors = ["Aaij, R."]
        meta.origins["title"] = .manual
        let id = try await store.insert(meta, reading: .reading)
        let rawCatID = try await store.setting("catalog_id")
        let catID = try XCTUnwrap(rawCatID)

        // Verify a newly created Obsidian note uses backward-compatible researchlibrary_uri and Jungle link label
        let noteURL = vault.appendingPathComponent("Observation.md")
        let initialRecords = try await store.records()
        let item = try XCTUnwrap(initialRecords.first)
        _ = try VaultNotes.create(noteURL, in: vault, template: VaultNotes.defaultTemplate, item: item, pdf: nil, catalog: catID)
        let noteContent = try String(contentsOf: noteURL, encoding: .utf8)
        XCTAssertTrue(noteContent.contains("library_id: \"\(id.uuidString)\""))
        XCTAssertTrue(noteContent.contains("researchlibrary_uri: \""))
        XCTAssertTrue(noteContent.contains("[Open in Jungle](<"))

        // Reopen with expected catalog ID and verify full metadata & citation preservation
        let reopened = try LibraryStore(root: lib, allowCreate: false, expectedID: catID)
        let reopenedRecords = try await reopened.records()
        let loaded = try XCTUnwrap(reopenedRecords.first)
        XCTAssertEqual(loaded.id, id)
        XCTAssertEqual(loaded.metadata[.title], meta[.title])
        XCTAssertEqual(loaded.metadata[.citationKey], "LHCb:2020kkc")
        XCTAssertEqual(loaded.metadata[.summary], "Archived legacy researcher summary preserved across rebrand.")
        XCTAssertEqual(loaded.reading, .reading)

        // Verify User-Agent advertises Jungle and preserves ResearchLibrary compatibility token
        XCTAssertTrue(PublicCatalog.userAgent.hasPrefix("Jungle/1.0.1"))
        XCTAssertTrue(PublicCatalog.userAgent.contains("ResearchLibrary"))

        // Verify acceptance report header dynamically references Jungle (no stale v1.0-rc2)
        let rows = try await reopened.citationAcceptanceReport()
        let md = LibraryStore.formatAcceptanceMarkdown(rows, sourceLabel: "~/Library")
        XCTAssertTrue(md.contains("Jungle"))
        XCTAssertFalse(md.contains("v1.0-rc2"))
    }
}

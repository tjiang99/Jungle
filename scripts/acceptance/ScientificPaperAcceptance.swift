import Foundation

/// Run with the public arXiv:2007.11292 PDF. The hash gate confines live lookup to this fixture.
@main struct ScientificPaperAcceptance {
    static func require(_ success: Bool, _ message: String) throws {
        if !success { throw LibraryError.message(message) }
    }

    static func main() async throws {
        guard CommandLine.arguments.count == 2 else { throw LibraryError.message("Supply the public arXiv:2007.11292 PDF.") }
        let source = URL(fileURLWithPath: CommandLine.arguments[1])
        let hash = "9aeee33695fd5b844b9ee20e3143a428b91fa6043a0c71631521c539efba7b72"
        try require(try PDFExtraction.hash(source) == hash, "Public fixture hash mismatch.")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ResearchLibrary-PublicScience-" + UUID().uuidString)
        try FileManager.default.createDirectory(at:root, withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = try LibraryStore(root: root)
        let draft = try await store.prepare(source)
        var metadata = draft.metadataForReview
        let expected = #"First observation of the decay $\Lambda_b^0 \to \eta_c(1S)pK^-$"#
        let localTitle = "First observation of the decay Λ_{b}⁰ → η_{c}(1S)pK⁻"
        try require(metadata[.title] == localTitle, "Incorrect title from local PDF: " + metadata[.title])
        try require(metadata.kind == .journal, "Local article classification failed.")
        try require(metadata[.abstract].hasSuffix("95% confidence level."), "Printed abstract included material beyond its last sentence.")
        try require(metadata.pendingFields == [Field.abstract.rawValue], "The editor's initial review selection did not identify the extracted abstract.")
        metadata.publicLookupAllowed = true
        let id = try await store.insert(metadata, reading: .reading, draft: draft)
        guard let item = try await store.records().first(where:{ $0.id == id }) else { throw LibraryError.message("Missing imported record.") }
        let decision = try await AutoMatchEngine.match(item:item, pdfURL:store.pdfURL(for:item))
        guard case .autoAccept = decision else { throw LibraryError.message("Expected automatic match, received " + decision.label) }
        let saved = try await store.applyAutoMatch(decision,to:item)
        let rendered = ScientificText.plainUnicode(expected).filter { !$0.isWhitespace }
        for field in [Field.title, .sourceTitle] {
            let actual = ScientificText.plainUnicode(saved.metadata[field]).filter { !$0.isWhitespace }
            try require(actual == rendered, "The matched title lost scientific notation.")
        }
        try require(saved.metadata.identifier(.doi) == "10.1103/physrevd.102.112012", "Wrong DOI.")
        try require(saved.metadata[.citationKey] == "LHCb:2020kkc", "Unexpected reference key.")
        let entry = try BibTeX.parseEntry(saved.metadata[.bibtex])
        try require(entry.fields["doi"]?.lowercased() == saved.metadata.identifier(.doi), "BibTeX DOI mismatch.")
        try require((entry.fields["title"] ?? "").contains(#"\eta"#) && (entry.fields["title"] ?? "").contains(#"\Lambda"#), "The entry lost the decay notation.")
        let abstract = saved.metadata[.abstract]
        try require(abstract.contains(#"\Lambda"#) && abstract.contains(#"\begin{equation*}"#), "The deposited mathematical abstract was lost.")
        try require(saved.metadata.origins["abstract"] == .inspireCatalog && saved.metadata.pendingFields?.contains("abstract") == false, "The matched abstract has incorrect confirmation or provenance.")
        let cache = root.appendingPathComponent("Index")
        let index = FullTextIndex(catalog:id.uuidString, root:root, cache:cache)
        _ = try index.update([saved],store:store)
        try require(try index.search("Lambda_b eta_c").first?.document == id, "The index did not find the particle names.")
        try await store.confirmTitle(expected,for:saved)
        let reopened = try LibraryStore(root:root,allowCreate:false)
        guard let after = try await reopened.records().first(where:{ $0.id == id }) else { throw LibraryError.message("Reopening lost the record.") }
        try require(after.metadata[.title] == expected && after.metadata.origins["title"] == .manual, "Manual title or provenance lost.")
        let review = try await reopened.previewRepair(after,mode:.metadata)
        try require(!review.selected.contains("title"), "A rescan proposed replacing the confirmed title.")
        let runs = ScientificText.parseInlineMath(after.metadata[.title])
        try require(runs.contains { $0.text == "b" && $0.script == .subscriptScript } && runs.contains { $0.text == "−" && $0.script == .superscript }, "Rendering lost a script or the kaon charge.")
        try require(try BibTeX.exportBatch([after],explicitSelection:true).exportedCount == 1, "The reopened citation could not be exported.")
        try require(try PDFExtraction.hash(source) == hash, "Source PDF changed.")
        print("Public 20-page PDF passed local extraction, classification, authorized match, abstract, search, manual correction, reopening and BibTeX export.")
        print("Local title:", localTitle)
        print("Deposited title:", saved.metadata[.sourceTitle])
        print("Citation:", after.metadata[.citationKey], after.metadata[.doi])
    }
}

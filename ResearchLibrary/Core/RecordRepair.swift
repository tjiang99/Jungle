import Foundation

enum RepairMode: String, Identifiable {
    case title = "Re-extract Title", metadata = "Re-extract Metadata", classification = "Reclassify Material Type"
    case fetch = "Fetch Missing BibTeX", generate = "Generate BibTeX"
    var id: Self { self }
}
struct RepairProposal: Identifiable {
    let item: Material
    let mode: RepairMode
    var proposed: Metadata
    var keys: [String]
    var selected: Set<String>
    var explanation: String?
    var sourceIdentity: (id: String, stamp: String)?
    var id: UUID { item.id }
    static func value(_ key: String, in m: Metadata) -> String {
        key == "authors" ? m.authors.joined(separator: "\n") : m.fields[key] ?? ""
    }

    static func isRepairableField(_ key: String, old: String, in original: Metadata) -> Bool {
        guard original.origins[key] != .manual else { return false }
        if old.isEmpty { return true }
        if original.pendingFields?.contains(key) == true { return true }
        if key == "type" && original.kind == .unclassified { return true }
        return false
    }

    /// Manual classifications stay protected from automatic repairs and default selections,
    /// but explicit user-initiated reclassification allows reconsidering the saved type.
    func isToggleable(_ key: String) -> Bool {
        if Self.isRepairableField(key, old: Self.value(key, in: item.metadata), in: item.metadata) { return true }
        return mode == .classification && (key == "type" || key == "category")
    }

    init(item: Material, mode: RepairMode, proposed: Metadata = Metadata(), explanation: String? = nil) {
        self.item = item; self.mode = mode; self.proposed = proposed; self.explanation = explanation
        let original = item.metadata
        var eligible: [String]
        switch mode {
        case .title: eligible = ["title"]
        case .classification: eligible = ["type", "category", "publicationStatus", "pdfVersion"]
        case .generate: eligible = ["bibtex"]
        case .fetch:
            eligible = ["bibtex", "doi", "arxiv", "inspire", "isbn", "journal", "bookTitle", "volume", "issue", "pages", "year", "publicationDate", "publisher", "edition", "authors", "collaboration", "type", "website"] + proposed.populatedKeys.subtracting(["citationKey", "bibtex", "doi", "arxiv", "inspire", "isbn", "journal", "bookTitle", "volume", "issue", "pages", "year", "publicationDate", "publisher", "edition", "authors", "collaboration", "type", "website", "title"]).sorted()
        case .metadata:
            eligible = ["title", "type", "category", "authors"] + proposed.populatedKeys.subtracting(["title", "type", "category", "authors"]).sorted()
        }
        keys = eligible.filter { key in
            let old = Self.value(key, in: original), new = Self.value(key, in: proposed)
            if new.isEmpty {
                guard original.pendingFields?.contains(key) == true else { return false }
                return (key == "title" && TitleEvidence.rejected(old)) || (key == "type" && original.kind == .preprint && original.origins["type"] == .candidate)
            }
            return old != new || original.pendingFields?.contains(key) == true
        }
        selected = Set(keys.filter { key in
            if key == "bibtex" && (!original[.bibtex].isEmpty || (!original[.citationKey].isEmpty && original[.citationKey] != proposed[.citationKey])) { return false }
            return Self.isRepairableField(key, old: Self.value(key, in: original), in: original)
        })
    }
    func applying() -> Metadata {
        var m = item.metadata
        guard !selected.isEmpty else { return m }
        let wasAnalysis = m.workflow == .analysis || m.kind == .analysis || m.category == .analysis
        for k in keys where selected.contains(k) {
            guard isToggleable(k) else { continue }
            if k == "authors" { m.authors = proposed.authors } else { m.fields[k] = proposed.fields[k] }
            m.origins[k] = proposed.origins[k]
            m.pendingFields?.remove(k)
            if k == "type" {
                let targetType = proposed.typeName
                if !selected.contains("category") {
                    m[.category] = (MaterialType(rawValue: targetType)?.category ?? .other).rawValue
                    m.origins["category"] = proposed.origins["type"] ?? proposed.origins["category"]
                    m.pendingFields?.remove("category")
                }
                if targetType == MaterialType.analysis.rawValue {
                    m.workflowOverride = nil
                    m.publicLookupAllowed = false
                } else {
                    if m.workflowOverride == .analysis { m.workflowOverride = nil }
                    if wasAnalysis { m.publicLookupAllowed = false }
                }
            }
            if k == "bibtex" {
                if let evidence = proposed.providerEvidence { m.providerEvidence = (m.providerEvidence ?? [:]).merging(evidence) { _, new in new } }
                m[.citationKey] = proposed[.citationKey]
                m.origins["citationKey"] = proposed.origins["bibtex"]
                m.pendingFields?.remove("citationKey")
            }
            if k == "title" { m.titleCandidates = proposed.titleCandidates }
        }
        return m
    }
}
extension LibraryStore {
    func previewRepair(_ item: Material, mode: RepairMode) throws -> RepairProposal {
        if mode == .generate {
            guard item.metadata[.bibtex].isEmpty else { throw LibraryError.message("An entry is already saved. Use Edit BibTeX to change it.") }
            let entry = try BibTeX.entry(for: item)
            var m = Metadata()
            m[.bibtex] = entry.source; m[.citationKey] = entry.key; m.origins["bibtex"] = .generated
            return RepairProposal(item: item, mode: mode, proposed: m)
        }
        guard let url = pdfURL(for: item) else { throw LibraryError.message("PDF unavailable. Locate the PDF before repairing this record.") }
        let identity = try PhysicalPath.info(url)
        let hash = try PDFExtraction.hash(url)
        guard hash == (item.location?.hash ?? item.hash) else { throw LibraryError.message("The PDF has changed. Review the file in Library Health.") }
        var result = try PDFExtraction.inspect(url, originalName: item.originalName, slides: item.metadata.workflow == .slides)
        if !item.metadata[.sourceTitle].isEmpty, ScientificText.hasMathMarkup(item.metadata[.sourceTitle]),
           result.metadata[.title] != item.metadata[.sourceTitle] {
            let providerOrigin = item.metadata.origins["sourceTitle"] ?? .inspireCatalog
            var cands = result.metadata.titleCandidates ?? []
            if !cands.contains(where: { $0.text == item.metadata[.sourceTitle] }) {
                cands.insert(TitleCandidate(text: item.metadata[.sourceTitle], page: nil, origin: providerOrigin, score: 95), at: 0)
            }
            result.metadata.titleCandidates = cands
            if mode == .title && item.metadata.origins["title"] != .manual && !item.metadata[.title].contains("$") {
                result.metadata[.title] = item.metadata[.sourceTitle]
                result.metadata.origins["title"] = providerOrigin
            }
        }
        let missing = result.metadata[.title].isEmpty && mode != .classification
        guard try PhysicalPath.info(url) == identity else { throw LibraryError.message("The PDF changed during extraction. Rebuild the preview.") }
        var proposal = RepairProposal(item: item, mode: mode, proposed: result.metadata,
                                      explanation: missing ? "No reliable printed title found. Review the original filename and opening pages." : nil)
        proposal.sourceIdentity = identity
        return proposal
    }

    // A complete preview is read-only. One revision-checked transaction commits the chosen rows.
    func applyRepairs(_ proposals: [RepairProposal]) throws {
        try db.transaction {
            for proposal in proposals where !proposal.selected.isEmpty {
                try Task.checkCancellation()
                if let expected = proposal.sourceIdentity {
                    guard let url = pdfURL(for: proposal.item), let current = try? PhysicalPath.info(url), current == expected else {
                        throw LibraryError.message("A PDF moved or changed during review. Rescan and rebuild the preview.")
                    }
                }
                let updated = proposal.applying()
                try update(proposal.item, metadata: updated, reading: proposal.item.reading, catalogOrigins: updated.origins)
            }
        }
    }
    func checkCitation(_ m: Metadata, excluding id: UUID?) throws {
        guard !m[.bibtex].isEmpty || !m[.citationKey].isEmpty else { return }
        let key = m[.bibtex].isEmpty ? m[.citationKey] : try BibTeX.key(in: m[.bibtex])
        guard m[.citationKey].isEmpty || key == m[.citationKey] else { throw LibraryError.message("The saved citation key differs from the entry.") }
        guard try !records().contains(where: { item in
            guard item.id != id, !item.deleted else { return false }
            let other = item.metadata[.citationKey].isEmpty ? (try? BibTeX.key(in: item.metadata[.bibtex])) : item.metadata[.citationKey]
            return other?.caseInsensitiveCompare(key) == .orderedSame
        }) else { throw LibraryError.message("Duplicate citation key “" + key + "”. Choose a unique key before saving.") }
    }
}

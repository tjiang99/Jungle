import CryptoKit
import Foundation

enum Field: String, CaseIterable, Identifiable {
    case title, collaboration, year, type, journal, volume, issue, pages, doi, arxiv, inspire, website
    case arxivSubmitted, publicationDate, publicationReference, affiliation, institution, degree, editors, publisher, edition, isbn, event
    case bookTitle, reportNumber, pdfVersion, publicationStatus, cdsRecord
    case contributorText
    case category, noteID, revisionLabel, documentDate
    case sourceTitle
    case citationKey, bibtex, abstract, summary, notePath, vault
    var id: Self { self }
    var label: String {
        switch self {
        case .sourceTitle: return "Source bibliographic title"
        case .bookTitle: return "Containing book or proceedings"
        case .reportNumber: return "Report number"
        case .cdsRecord: return "CDS record URL"
        case .pdfVersion: return "PDF version"
        case .publicationStatus: return "Publication status"
        case .contributorText: return "Contributor byline for review"
        case .publicationDate: return "Publication date"
        case .arxivSubmitted: return "arXiv submission date"
        case .publicationReference: return "Publication reference"
        case .isbn: return "ISBN"
        case .noteID: return "Analysis note ID"
        case .revisionLabel: return "Revision"
        case .documentDate: return "Document date"
        case .type: return "Material type"
        case .pages: return "Pages / article"
        case .doi: return "DOI"
        case .arxiv: return "arXiv ID"
        case .inspire: return "INSPIRE ID"
        case .website: return "Original URL"
        case .citationKey: return "Citation key"
        case .bibtex: return "BibTeX"
        case .notePath: return "Note path"
        case .vault: return "Vault identifier"
        default: return rawValue.capitalized
        }
    }
}

enum ReadingState: String, CaseIterable, Identifiable, Codable {
    case unread = "Unread", reading = "Reading", finished = "Finished"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .unread: return "circle"
        case .reading: return "book"
        case .finished: return "checkmark.circle"
        }
    }
}

enum Origin: String, Codable {
    case inspireCatalog = "INSPIRE-HEP"
    case ocr = "On-device OCR"
    case generated = "Locally generated"
    case dataCite = "DataCite"
    case doiResolver = "DOI content negotiation"
    case arxivCatalog = "arXiv"
    case crossrefCatalog = "Crossref"
    case openLibrary = "Open Library"
    case identifierLink = "From document identifier"
    case header = "Document header"
    case layout = "First-page typography"
    case abstractSection = "PDF abstract"
    case summarySection = "PDF summary section"
    case overviewSection = "PDF opening overview"
    case embedded = "PDF attribute"
    case candidate = "First-page suggestion"
    case manual = "User entered"
}

enum Workflow: String, Codable, CaseIterable {
    case analysis = "Analysis notes", reference = "Reference materials", slides = "Slides"
}

struct Metadata: Codable, Equatable {
    var cdsRecordURL: URL? {
        if let record = Self.cdsURL(self[.cdsRecord]) ?? Self.cdsURL(self[.website]) { return record }
        let bib = self[.bibtex]
        guard pendingFields?.contains("bibtex") != true,
              bib.localizedCaseInsensitiveContains("cds.cern.ch/record/") || bib.localizedCaseInsensitiveContains("repository.cern/records/"),
              let entry = try? BibTeX.parseEntry(bib), let url = entry.fields["url"] else { return nil }
        return Self.cdsURL(url)
    }

    static func cdsURL(_ text: String) -> URL? {
        guard !text.isEmpty, let url = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host?.lowercased(), url.user == nil, url.password == nil, url.port == nil else { return nil }
        let pattern: String
        switch host {
        case "cds.cern.ch": pattern = #"^/record/[0-9]+/?$"#
        case "repository.cern": pattern = #"^/records/[a-z0-9]+-[a-z0-9]+/?$"#
        default: return nil
        }
        guard TitleEvidence.matches(url.percentEncodedPath, pattern) else { return nil }
        let path = url.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return URL(string: "https://" + host + "/" + path)
    }
    var identification: DocumentIdentity?
    var workflowOverride: Workflow?
    var publicLookupAllowed: Bool?
    var providerEvidence: [String: String]?
    var workflow: Workflow {
        if kind == .slides { return .slides }
        return workflowOverride ?? (identification?.disposition == .internalNote || category == .analysis || kind == .analysis || !self[.noteID].isEmpty ||
            TitleEvidence.internalID(self[.reportNumber]) != nil ? .analysis : .reference)
    }
    var displayAuthors: [String] {
        if workflow == .slides || self[.collaboration].isEmpty { return authors }
        return [self[.collaboration]] + authors
    }
    var acknowledgedMissing: Set<String>?
    var titleCandidates: [TitleCandidate]?
    var pendingFields: Set<String>?
    var fields: [String: String] = [:]
    var authors: [String] = []
    var collections: [String] = []
    var tags: [String] = []
    var origins: [String: Origin] = [:]

    private struct StoredProvenance: Equatable {
        let base: String?
        let detail: String?

        var interpreted: Origin? {
            detail.flatMap(Origin.init(rawValue:)) ?? base.flatMap(Origin.init(rawValue:))
        }
    }

    private var unrecognizedProvenance: [String: StoredProvenance] = [:]

    subscript(_ field: Field) -> String {
        get { fields[field.rawValue] ?? "" }
        set { fields[field.rawValue] = newValue.isEmpty ? nil : newValue }
    }

    mutating func editAbstract(_ value: String) {
        guard value != self[.abstract] else { return }
        self[.abstract] = value
        pendingFields?.remove(Field.abstract.rawValue)
        if value.isEmpty {
            acknowledgedMissing = (acknowledgedMissing ?? []).union([Field.abstract.rawValue])
        } else {
            acknowledgedMissing?.remove(Field.abstract.rawValue)
        }
    }

    mutating func review(changesFrom before: Metadata) {
        for field in Field.allCases where self[field] != before[field] {
            unrecognizedProvenance.removeValue(forKey: field.rawValue)
            origins[field.rawValue] = self[field].isEmpty ? nil : .manual
        }
        for (key, value, old) in [("authors", authors, before.authors),
                                   ("collections", collections, before.collections),
                                   ("tags", tags, before.tags)] where value != old {
            unrecognizedProvenance.removeValue(forKey: key)
            origins[key] = value.isEmpty ? nil : .manual
        }
    }

}

struct Material: Identifiable, Equatable {
    let id: UUID
    var metadata: Metadata
    var reading: ReadingState
    let imported: Date
    var modified: Date
    var revision: Int
    var verified: Bool
    let pdfPath: String?
    let hash: String?
    let originalName: String?
    var deleted = false
    var location: IndexedLocation?
    var sourceCollections: [String] = []
    // Loaded from this Mac's preferences. Never encode a local review as verified metadata.
    var approvedAsIs = false
    private(set) var storedSlideMetadata: Metadata?
    var collectionPaths: [String] { metadata.collections + sourceCollections }

    var needsSlideCover: Bool {
        if deleted { return false }
        // Legacy imports could mark a still-pending placeholder as user entered.
        let pendingPlaceholder = metadata.kind == .unclassified && metadata.pendingFields?.contains("type") == true
        if metadata.origins["type"] == .manual && !pendingPlaceholder { return metadata.kind == .slides }
        guard metadata.kind != .slides else { return false }
        if let location {
            guard PDFExtraction.isSlideSource(location.rootURL.appendingPathComponent(location.relative)) else { return false }
        } else {
            // Older managed copies retained the collection path, but no Finder location.
            guard pdfPath != nil, metadata.kind == .unclassified,
                  collectionPaths.contains(where: { path in
                      path.split(separator: "/").contains { String($0).caseInsensitiveCompare("Slides") == .orderedSame }
                  }) else { return false }
        }
        return metadata.kind == .unclassified || metadata.kind == .presentation || metadata.pendingFields?.contains("type") == true
    }

    mutating func showSlideCover(_ cover: Metadata?) {
        storedSlideMetadata = metadata
        if metadata.kind != .slides {
            metadata[.type] = MaterialType.slides.rawValue
            metadata[.category] = MaterialType.slides.category.rawValue
            metadata.origins["type"] = .candidate
            metadata.origins["category"] = .candidate
        }
        metadata.publicLookupAllowed = false
        guard let cover else { return }
        for key in ["title", "authors"] {
            let old = RepairProposal.value(key, in: metadata)
            guard RepairProposal.isRepairableField(key, old: old, in: metadata),
                  metadata.acknowledgedMissing?.contains(key) != true else { continue }
            if key == "authors" { metadata.authors = cover.authors }
            else { metadata[.title] = cover[.title] }
            metadata.origins[key] = cover.origins[key]
            if cover.populatedKeys.contains(key) { metadata.pendingFields = (metadata.pendingFields ?? []).union([key]) }
            else { metadata.pendingFields?.remove(key) }
        }
    }

    // Saving a reading state, tag or note link must not commit a derived cover.
    func restoreUneditedSlideFields(in updated: inout Metadata) {
        guard let saved = storedSlideMetadata else { return }
        if updated[.type] == metadata[.type] && updated.origins["type"] != .manual {
            updated.publicLookupAllowed = saved.publicLookupAllowed
        }
        for key in ["title", "authors", "type", "category"] {
            guard RepairProposal.value(key, in: updated) == RepairProposal.value(key, in: metadata),
                  updated.origins[key] == metadata.origins[key] else { continue }
            if key == "authors" { updated.authors = saved.authors }
            else { updated.fields[key] = saved.fields[key] }
            updated.origins[key] = saved.origins[key]
            if saved.pendingFields?.contains(key) == true { updated.pendingFields?.insert(key) }
            else { updated.pendingFields?.remove(key) }
        }
    }

    var displayTitle: String {
        let title = metadata[.title].trimmingCharacters(in: .whitespacesAndNewlines)
        return usesFilename ? (originalName ?? location.map { ($0.relative as NSString).lastPathComponent } ?? "Untitled reference") : title
    }

    var usesFilename: Bool {
        let title = metadata[.title].trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty || (metadata.workflow != .slides && metadata.pendingFields?.contains("title") == true && TitleEvidence.rejected(title))
    }

    var canApproveAsIs: Bool {
        !deleted && metadata.workflow == .reference && BibTeX.assess(self).status != .ready
    }

    var canAutoMatch: Bool {
        !approvedAsIs && !PublicIdentifier.isInternalMetadata(metadata) && canApproveAsIs
    }

    /// Only changes to the document or bibliographic evidence reopen a local approval.
    /// Reading progress, file moves, tags and linked notes are independent.
    func reviewFingerprint() throws -> String {
        struct Evidence: Encodable {
            let pdf: String?
            let fields: [String: String]
            let authors: [String]
            let lookup: [String: String]
        }
        let fields = metadata.fields.filter {
            !["notePath", "vault", "abstract", "summary"].contains($0.key)
        }
        let evidence = Evidence(pdf: location?.hash ?? hash, fields: fields, authors: metadata.authors,
                                lookup: metadata.providerEvidence ?? [:])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return Data(SHA256.hash(data: try encoder.encode(evidence))).base64EncodedString()
    }

    var needsCitationDecision: Bool {
        guard !approvedAsIs else { return false }
        guard metadata.publicLookupAllowed == true || !metadata[.bibtex].isEmpty else { return false }
        guard metadata.workflow == .reference, !PublicIdentifier.isInternalMetadata(metadata) else { return false }
        let assessment = BibTeX.assess(self)
        return assessment.status == .needsReview && assessment.needsUserDecision && assessment.reason != "Awaiting bibliographic match"
    }

    var reviewReasons: [String] {
        let m = metadata
        if m.workflow == .slides || approvedAsIs { return [] }
        var checks: [(String, String, Bool)] = [("title", "Title", usesFilename), ("type", "Material type", m.kind == .unclassified)]
        if m.workflow == .analysis {
            checks = [("title", "Title", usesFilename)]
        } else if [.journal, .preprint, .thesis, .book, .chapter, .lecture, .proceedings].contains(m.kind) {
            checks.append((m.authors.isEmpty && !m[.collaboration].isEmpty ? "collaboration" : "authors",
                           "Authors or collaboration", m.authors.isEmpty && m[.collaboration].isEmpty))
        }
        if m.workflow == .reference && [.journal, .book, .thesis, .chapter, .proceedings].contains(m.kind) { checks.append(("year", "Year", m[.year].isEmpty)) }
        var reasons = checks.compactMap { key, label, missing -> String? in
            if missing { return m.acknowledgedMissing?.contains(key) == true ? nil : label + " missing or unresolved" }
            return m.pendingFields?.contains(key) == true ? label + " awaiting confirmation" : nil
        }
        if m.workflow == .reference {
            let cite = BibTeX.assess(self)
            if cite.needsUserDecision, let citeReason = cite.reason, citeReason != "Awaiting bibliographic match" {
                reasons.append("Citation: " + citeReason)
            }
        }
        return reasons
    }

    func matches(_ query: String) -> Bool {
        let terms = query.split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return true }
        let searchableTitle = ScientificText.searchableText(displayTitle)
        let searchableSource = ScientificText.searchableText(metadata[.sourceTitle])
        let metadataValues = [displayTitle, searchableTitle, searchableSource, originalName ?? ""] + metadata.authors + metadata.tags + metadata.collections
        let text = (metadataValues + [Field.collaboration, .doi, .arxiv, .inspire, .journal, .citationKey, .year, .type, .noteID, .revisionLabel].map { metadata[$0] }).joined(separator: " ")
        return terms.allSatisfy { term in
            let token = String(term)
            if text.localizedStandardContains(token) { return true }
            let expanded = ScientificText.searchableText(token).split(whereSeparator: \.isWhitespace).map(String.init)
            return expanded.contains { !$0.isEmpty && text.localizedStandardContains($0) }
        }
    }
}

enum LibraryError: LocalizedError {
    case message(String)
    case duplicate(UUID)
    case upgradeRequired(String)

    var errorDescription: String? {
        switch self {
        case .message(let message): return message
        case .upgradeRequired(let version): return "This library uses schema v" + version + " and requires an upgrade."
        case .duplicate: return "This exact PDF is already in your library."
        }
    }
}


// v4 readers decode Origin as a closed enum. Store a compatible base origin and
// the more precise v0.4.1 provenance alongside it so a repaired catalog can reopen in v0.4.
extension Metadata {
    private enum Keys: String, CodingKey, CaseIterable {
        case identification, workflowOverride, publicLookupAllowed, providerEvidence
        case fields, authors, collections, tags, origins, preciseOrigins, titleCandidates, pendingFields, acknowledgedMissing
    }
    // Only keys represented by this app are replaced on a catalog update.
    static let knownJSONPathsSQL = Keys.allCases.map { "'$.\($0.rawValue)'" }.joined(separator: ", ")

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        identification = try c.decodeIfPresent(DocumentIdentity.self, forKey: .identification)
        workflowOverride = try c.decodeIfPresent(Workflow.self, forKey: .workflowOverride)
        publicLookupAllowed = try c.decodeIfPresent(Bool.self, forKey: .publicLookupAllowed)
        providerEvidence = try c.decodeIfPresent([String: String].self, forKey: .providerEvidence)
        fields = try c.decode([String: String].self, forKey: .fields)
        authors = try c.decode([String].self, forKey: .authors)
        collections = try c.decode([String].self, forKey: .collections)
        tags = try c.decode([String].self, forKey: .tags)
        let base = try c.decode([String: String].self, forKey: .origins)
        origins = base.compactMapValues(Origin.init(rawValue:))
        let precise = try c.decodeIfPresent([String: String].self, forKey: .preciseOrigins) ?? [:]
        origins.merge(precise.compactMapValues(Origin.init(rawValue:))) { _, new in new }
        let unknownKeys = base.filter { Origin(rawValue: $0.value) == nil }.keys
        let unknownDetails = precise.filter { Origin(rawValue: $0.value) == nil }.keys
        for key in Set(unknownKeys).union(unknownDetails) {
            unrecognizedProvenance[key] = StoredProvenance(base: base[key], detail: precise[key])
        }
        pendingFields = try c.decodeIfPresent(Set<String>.self, forKey: .pendingFields)
        acknowledgedMissing = try c.decodeIfPresent(Set<String>.self, forKey: .acknowledgedMissing)
        titleCandidates = try c.decodeIfPresent([TitleCandidate].self, forKey: .titleCandidates)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encodeIfPresent(identification, forKey: .identification)
        try c.encodeIfPresent(workflowOverride, forKey: .workflowOverride)
        try c.encodeIfPresent(publicLookupAllowed, forKey: .publicLookupAllowed)
        try c.encodeIfPresent(providerEvidence, forKey: .providerEvidence)
        try c.encode(fields, forKey: .fields)
        try c.encode(authors, forKey: .authors)
        try c.encode(collections, forKey: .collections)
        try c.encode(tags, forKey: .tags)
        let compatible = origins.mapValues { value -> Origin in
            switch value {
            case .ocr: return .candidate
            case .generated: return .manual
            case .dataCite, .arxivCatalog, .doiResolver, .openLibrary: return .identifierLink
            default: return value
            }
        }
        var base = compatible.mapValues(\.rawValue)
        var precise = origins.filter { compatible[$0.key] != $0.value }.mapValues(\.rawValue)
        for (key, saved) in unrecognizedProvenance where origins[key] == saved.interpreted {
            base[key] = saved.base
            precise[key] = saved.detail
        }
        try c.encode(base, forKey: .origins)
        if !precise.isEmpty { try c.encode(precise, forKey: .preciseOrigins) }
        try c.encodeIfPresent(pendingFields, forKey: .pendingFields)
        try c.encodeIfPresent(acknowledgedMissing, forKey: .acknowledgedMissing)
        try c.encodeIfPresent(titleCandidates, forKey: .titleCandidates)
    }
}

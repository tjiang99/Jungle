import Foundation

/// Local signals from the opening page. Persist only the reasons and normalized identifier.
struct DocumentIdentity: Codable, Equatable {
    enum Disposition: String, Codable { case internalNote, potentiallyPrivate, publicHeader, undetermined }
    let disposition: Disposition
    let reasons: [String]
    let identifier: String?
    var restrictsLookup: Bool { disposition == .internalNote || disposition == .potentiallyPrivate }

    static func classify(_ opening: [String]) -> Self {
        let front = Array(PDFExtraction.frontMatter(opening.joined(separator: "\n")).prefix(22))
        let titlePage = front.joined(separator: "\n")
        let explicit = TitleEvidence.matches(titlePage, #"(?im)^\s*(?:(?:lhcb|collaboration)\s+)?(?:internal(?:\s+(?:research|technical|analysis))?\s+note|analysis\s+note)(?:\s*[:.\-]|\s+(?:draft|version|revision)\b|\s*$)"#)
        if let id = front.compactMap(TitleEvidence.internalID).first {
            return Self(disposition: .internalNote, reasons: ["Internal identifier on the opening page"], identifier: id)
        }
        if explicit { return Self(disposition: .internalNote, reasons: ["Opening page explicitly identifies an internal or analysis note"], identifier: nil) }
        let restricted = TitleEvidence.matches(titlePage, #"(?i)\b(?:confidential|internal (?:circulation|use|document|review)|do not (?:distribute|circulate)|not for (?:publication|distribution))\b"#)
        let draft = TitleEvidence.matches(titlePage, #"(?im)^\s*(?:(?:lhcb|working|analysis|first|collaboration)\s+)?draft\b|^\s*(?:revision|version)\s*[:.]?\s*v?\d|lhcb[- ](?:paper|conf)[- ][\dX]*X+[\dX]*[- ]"#)
        let collaboration = TitleEvidence.matches(titlePage, #"(?i)\bLHC[B8]\b"#)
        if restricted && collaboration && draft {
            return Self(disposition: .internalNote, reasons: ["Restricted circulation", "Collaboration draft or revision on opening page"], identifier: nil)
        }
        if restricted || (draft && collaboration) {
            return Self(disposition: .potentiallyPrivate, reasons: [restricted ? "Restricted circulation on title page" : "Collaboration draft or revision on title page"], identifier: nil)
        }
        let publicNotes = Set(front.compactMap(TitleEvidence.publicNoteNumber))
        if publicNotes.count == 1, let number = publicNotes.first {
            return Self(disposition: .publicHeader, reasons: ["LHCb public note number on opening page"], identifier: number)
        }
        if front.contains(where: { TitleEvidence.matches($0, #"(?i)^\s*LHCb[- ](?:PAPER|CONF)[- ]\d{4}[- ]\d{2,5}\s*$"#) }) {
            return Self(disposition: .publicHeader, reasons: ["Public paper or conference report identifier on opening page"], identifier: nil)
        }
        return Self(disposition: .undetermined, reasons: [], identifier: nil)
    }
}

enum DisclosureError: LocalizedError {
    case restricted, unavailable
    var errorDescription: String? {
        switch self {
        case .restricted: return "Local cover evidence identifies an internal or potentially private document. Review its identification locally."
        case .unavailable: return "Reconnect the original PDF before checking its identity for public lookup."
        }
    }
}

extension DocumentIdentity {
    /// Check the physical document before disclosure, including records imported with older extractors.
    static func lookupEvidence(for item: Material, pdf: URL?) throws -> Metadata {
        var m = item.metadata
        guard !PublicIdentifier.isInternalMetadata(m) else { throw DisclosureError.restricted }
        guard let pdf else {
            if item.pdfPath != nil || item.location != nil { throw DisclosureError.unavailable }
            return m
        }
        let extracted = try PDFExtraction.inspect(pdf, originalName: item.originalName,
                                                   slides: m.origins["type"] == .manual ? false : nil).metadata
        guard !PublicIdentifier.isInternalMetadata(extracted) else { throw DisclosureError.restricted }
        m.identification = extracted.identification
        for field in [Field.doi, .arxiv, .isbn, .reportNumber, .edition, .collaboration] where m[field].isEmpty {
            m[field] = extracted[field]
        }
        if m.authors.isEmpty { m.authors = extracted.authors }
        if m[.title].isEmpty || (m.pendingFields?.contains("title") == true && TitleEvidence.rejected(m[.title])) {
            m[.title] = extracted[.title]
        }
        return m
    }
}

extension LibraryStore {
    func lookupEvidence(for item: Material) throws -> Metadata {
        guard let latest = try records().first(where:{ $0.id == item.id }), !latest.deleted, latest.revision == item.revision else {
            throw LibraryError.message("The record changed. Reopen the lookup to use its current permissions and evidence.")
        }
        return try DocumentIdentity.lookupEvidence(for:latest,pdf:pdfURL(for:latest))
    }
}

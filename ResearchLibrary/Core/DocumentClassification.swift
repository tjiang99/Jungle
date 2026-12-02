import Foundation

enum DocumentClassification {
    private static let thesis = #"(?i)\b(?:doctoral (?:thesis|dissertation)|(?:ph\.?\s?d\.?|master.s?) (?:thesis|dissertation)|(?:degree|requirements) (?:of|for) (?:the )?(?:doctor|master)|partial fulfi[l]+ment of the requirements|thèse de doctorat|école doctorale|ecole doctorale|docteur|doctorat|doctoral school|dottorato di ricerca|tesis doctoral)\b"#
    private static let edition = #"(?i)\b((?:first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|\d+(?:st|nd|rd|th)) edition)\b"#
    static func longForm(_ text: String) -> Bool {
        TitleEvidence.matches(text, thesis) || TitleEvidence.matches(text, edition) ||
            TitleEvidence.matches(text, #"(?i)\b(?:ISBN|university press|book chapter)\b"#)
    }

    static func apply(to m: inout Metadata, openings: [[String]], pages: [String]) {
        let fronts = openings.map { PDFExtraction.frontMatter($0.joined(separator: "\n")) }
        let lines = fronts.flatMap { $0.prefix(36) }
        let text = lines.joined(separator: "\n")
        func put(_ key: Field, _ value: String?) {
            if let value, !value.isEmpty { m[key] = value; m.origins[key.rawValue] = .header }
        }
        func capture(_ pattern: String, in value: String) -> String? {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let match = re.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
                  let range = Range(match.range(at: 1), in: value) else { return nil }
            return String(value[range])
        }
        put(.edition, capture(edition, in: text))
        put(.isbn, capture(#"(?i)\bISBN(?:-1[03])?\s*:?\s*([\dX](?:[- ]?[\dX]){9,12})(?!\d)"#, in: text))
        let opening = openings.first ?? []
        let headerLines = Array(PDFExtraction.frontMatter(opening.joined(separator: "\n")).prefix(22))
        let identity = DocumentIdentity.classify(opening)
        m.identification = identity
        let ids = Set(headerLines.compactMap(TitleEvidence.internalID))
        if ids.count == 1, let id = ids.first {
            put(.noteID, id)
            let dates = Set(headerLines.compactMap(TitleEvidence.headerDate))
            if dates.count == 1, let date = dates.first { put(.documentDate, date) }
        }
        put(.reportNumber, PDFExtraction.uniqueCapture("^((?-i:" + TitleEvidence.reportPattern + "))$", in: Array((fronts.first ?? []).prefix(12))))
        let arxiv = m[.arxiv]
        if !arxiv.isEmpty {
            put(.pdfVersion, capture(#"(?i)(v\d+)$"#, in: arxiv).map { "arXiv " + $0 })
        }
        let publicationReference = m[.publicationReference]
        let journal = !m[.journal].isEmpty || (!publicationReference.isEmpty &&
            (FrontPageMetadata.parseJournalBanner(publicationReference) != nil ||
             headerLines.contains { TitleEvidence.matches($0, #"(?i)^journal ref(?:erence)?\s*:"#) }))
        if journal { put(.publicationStatus, text.localizedCaseInsensitiveContains("accepted by") ? "Accepted" : "Published") }
        var type: MaterialType?
        if identity.disposition == .internalNote { type = .analysis }
        else if identity.disposition == .publicHeader, let number = identity.identifier {
            type = .publicNote
            put(.reportNumber, number)
            if m[.institution].isEmpty { put(.institution, "CERN") }
        }
        else if TitleEvidence.matches(text, thesis) {
            type = .thesis
            put(.degree, capture(#"(?i)\b(doctor of philosophy|master of (?:science|arts|engineering)|ph\.?d\.?|doctoral thesis|master.s thesis|docteur|doctorat|dottorato|doctorado)\b"#, in: text))
        } else if TitleEvidence.matches(text, #"(?im)^book chapter\b|^chapter\s+(?:\d+|[ivx]+)\b"#) && (!m[.isbn].isEmpty || longForm(text)) { type = .chapter }
        else if !m[.isbn].isEmpty || !m[.edition].isEmpty { type = .book }
        else if TitleEvidence.matches(text, #"(?im)^(?:presented at|proceedings of|conference contribution|contribution to the proceedings)\b"#) { type = .proceedings }
        else if TitleEvidence.matches(text, #"(?im)^(?:technical (?:documentation|manual|note|report)|user(?:'s)? (?:manual|guide)|reference manual|installation guide)\b"#) { type = .report }
        else if TitleEvidence.matches(text, #"(?im)^(?:(?:conference|seminar|workshop) (?:slides|presentation)|slide \d+ of \d+|presentation by)\b"#) { type = .presentation }
        else if lines.contains(where: { $0.caseInsensitiveCompare("Preprint") == .orderedSame }) { type = .preprint }
        else if journal && m.kind != .lecture && m.kind != .proceedings { type = .journal }
        else if m.kind == .unclassified && TitleEvidence.matches(text, #"(?i)\b(?:preprint submitted to|submitted for publication|unpublished (?:preprint|manuscript))\b"#) { type = .preprint }
        if let type { put(.type, type.rawValue); put(.category, type.category.rawValue) }
        else if m[.type].isEmpty && (!arxiv.isEmpty || !m[.doi].isEmpty) { put(.category, Category.publications.rawValue) }
    }
}

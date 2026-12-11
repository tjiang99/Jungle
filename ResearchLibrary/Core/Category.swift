import Foundation

enum Category: String, CaseIterable, Identifiable, Codable {
    case publications = "Publications"
    case analysis = "Analysis notes"
    case slides = "Slides"
    case other = "Other research materials"
    var id: Self { self }
    var types: [String] { MaterialType.allCases.filter { $0.category == self }.map(\.rawValue) }

}

enum MaterialType: String, CaseIterable, Identifiable {
    case journal = "Journal article", preprint = "Preprint", analysis = "Analysis note"
    case thesis = "Thesis", book = "Book", chapter = "Book chapter", proceedings = "Conference proceeding"
    case presentation = "Presentation", lecture = "Lecture note", report = "Technical report"
    case publicNote = "LHCb public note", slides = "Slides"
    case other = "Other", unclassified = "Unclassified"
    var id: Self { self }
    var category: Category {
        switch self {
        case .journal, .preprint, .thesis, .book, .chapter, .proceedings: return .publications
        case .analysis: return .analysis
        case .slides: return .slides
        default: return .other
        }
    }
    static func legacy(_ name: String) -> Self? {
        switch name {
        case "Conference paper": return .proceedings
        case "Conference presentation": return .presentation
        case "Internal note": return .analysis
        case "Technical material": return .other
        default: return Self(rawValue: name)
        }
    }
    var specificFields: [Field] {
        switch self {
        case .slides: return []
        case .analysis: return [.noteID, .revisionLabel, .documentDate, .website]
        case .thesis: return [.institution, .degree, .year, .website]
        case .book: return [.editors, .publisher, .edition, .isbn, .year, .website]
        case .chapter: return [.bookTitle, .editors, .publisher, .edition, .isbn, .year, .website]
        case .presentation, .lecture: return [.event, .institution, .documentDate, .website]
        case .report, .publicNote: return [.institution, .reportNumber, .year, .website]
        case .proceedings: return [.bookTitle, .event, .year, .doi, .arxiv, .website]
        case .journal, .preprint: return [.collaboration, .year, .journal, .doi, .arxiv, .website]
        default: return [.year, .website]
        }
    }
}

extension Metadata {
    var category: Category {
        // Slide records created in 1.0.7 still store the former catch-all category.
        if self[.type] == MaterialType.slides.rawValue { return .slides }
        if let selected = Category(rawValue: self[.category]) { return selected }
        if let type = MaterialType.legacy(self[.type]) { return type.category }
        if [.doi, .arxiv, .journal, .bibtex].contains(where: { !self[$0].isEmpty }) { return .publications }
        return .other
    }

    var typeName: String {
        if let mapped = MaterialType.legacy(self[.type]) { return mapped.rawValue }
        if !self[.type].isEmpty { return self[.type] }
        switch category {
        case .analysis: return MaterialType.analysis.rawValue
        case .slides: return MaterialType.slides.rawValue
        default: return MaterialType.unclassified.rawValue
        }
    }
    var kind: MaterialType { MaterialType(rawValue: typeName) ?? .other }

    /// Apply a user-selected material type (built-in or custom) while preserving
    /// non-classification metadata and enforcing internal-note safety guarantees.
    mutating func setManualMaterialType(_ rawType: String) {
        let trimmed = rawType.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved: String
        if trimmed.isEmpty {
            resolved = MaterialType.unclassified.rawValue
        } else if let mapped = MaterialType.legacy(trimmed) {
            resolved = mapped.rawValue
        } else {
            resolved = trimmed
        }

        let wasAnalysis = workflow == .analysis || kind == .analysis || category == .analysis
        let targetCategory = MaterialType(rawValue: resolved)?.category ?? .other

        self[.type] = resolved
        self[.category] = targetCategory.rawValue
        origins["type"] = .manual
        origins["category"] = .manual
        pendingFields?.remove("type")
        pendingFields?.remove("category")
        acknowledgedMissing?.remove("type")
        acknowledgedMissing?.remove("category")

        if resolved == MaterialType.analysis.rawValue || resolved == MaterialType.slides.rawValue {
            workflowOverride = nil
            // Analysis notes do not use external lookup by default; optional citation fields remain preserved.
            publicLookupAllowed = false
        } else {
            if workflowOverride == .analysis {
                workflowOverride = nil
            }
            // Changing away from Analysis note must never automatically authorize online lookup.
            if wasAnalysis && publicLookupAllowed == true {
                publicLookupAllowed = false
            } else if wasAnalysis && publicLookupAllowed == nil {
                publicLookupAllowed = false
            }
        }
    }

    func identifier(_ field: Field) -> String? {
        var value = self[field].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        switch field {
        case .doi:
            value = value.replacingOccurrences(of: #"(?i)^(?:https?://(?:dx\.)?doi\.org/|doi\s*:\s*)"#, with: "", options: .regularExpression)
            if let q = value.firstIndex(of: "?") { value = String(value[..<q]) }
            if let h = value.firstIndex(of: "#") { value = String(value[..<h]) }
            value = Self.stripTrailingIdentifierPunctuation(value).lowercased()
            return value.isEmpty ? nil : value
        case .arxiv:
            value = value.replacingOccurrences(of: #"(?i)^(?:https?://(?:www\.|export\.)?arxiv\.org/(?:abs|pdf|html)/|arxiv\s*:\s*)"#, with: "", options: .regularExpression)
            value = value.replacingOccurrences(of: #"(?i)\.pdf$"#, with: "", options: .regularExpression)
            value = value.replacingOccurrences(of: #"\s+\[[^\]]+\].*$"#, with: "", options: .regularExpression)
            value = value.replacingOccurrences(of: #"(?i)v[0-9]+$"#, with: "", options: .regularExpression)
            value = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return value.isEmpty ? nil : value
        case .isbn:
            return Self.validISBNs(in: value).first
        default:
            let lowered = value.lowercased()
            return lowered.isEmpty ? nil : lowered
        }
    }

    var normalizedISBNs: [String] { Self.validISBNs(in: self[.isbn]) }

    static func stripTrailingIdentifierPunctuation(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = s.last {
            if ".,;:".contains(last) { s.removeLast(); continue }
            if last == ")" && s.filter({ $0 == ")" }).count > s.filter({ $0 == "(" }).count { s.removeLast(); continue }
            if last == "]" && s.filter({ $0 == "]" }).count > s.filter({ $0 == "[" }).count { s.removeLast(); continue }
            break
        }
        return s
    }

    static func validISBNs(in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"(?i)(?<![0-9A-Za-z])(?:97[89][- ]?)?(?:\d[- ]?){9}[\dX](?![0-9A-Za-z])"#) else { return [] }
        var seen = Set<String>()
        var result: [String] = []
        for match in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            let compact = text[range].replacingOccurrences(of: #"[- ]"#, with: "", options: .regularExpression).uppercased()
            guard Self.isValidISBN(compact), seen.insert(compact).inserted else { continue }
            result.append(compact)
        }
        return result
    }

    static func isValidISBN(_ compact: String) -> Bool {
        guard compact.range(of: #"^(?:\d{9}[\dX]|97[89]\d{10})$"#, options: .regularExpression) != nil else { return false }
        let digits = compact.map { $0 == "X" ? 10 : ($0.wholeNumberValue ?? -1) }
        guard !digits.contains(-1) else { return false }
        if digits.count == 10 {
            let sum = digits.enumerated().reduce(0) { $0 + $1.element * (10 - $1.offset) }
            return sum.isMultiple(of: 11)
        } else {
            let sum = digits.enumerated().reduce(0) { $0 + $1.element * ($1.offset.isMultiple(of: 2) ? 1 : 3) }
            return sum.isMultiple(of: 10)
        }
    }
    var populatedKeys: Set<String> {
        var keys = Set(fields.filter { !$0.value.isEmpty }.keys)
        if !authors.isEmpty { keys.insert("authors") }
        if !tags.isEmpty { keys.insert("tags") }
        if !collections.isEmpty { keys.insert("collections") }
        return keys
    }
}

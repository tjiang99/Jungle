import Foundation

enum Category: String, CaseIterable, Identifiable, Codable {
    case publications = "Publications"
    case analysis = "Analysis notes"
    case other = "Other research materials"
    var id: Self { self }
    var types: [String] { MaterialType.allCases.filter { $0.category == self }.map(\.rawValue) }

}

enum MaterialType: String, CaseIterable, Identifiable {
    case journal = "Journal article", preprint = "Preprint", analysis = "Analysis note"
    case thesis = "Thesis", book = "Book", chapter = "Book chapter", proceedings = "Conference proceeding"
    case presentation = "Presentation", lecture = "Lecture note", report = "Technical report"
    case other = "Other", unclassified = "Unclassified"
    var id: Self { self }
    var category: Category {
        switch self {
        case .journal, .preprint, .thesis, .book, .chapter, .proceedings: return .publications
        case .analysis: return .analysis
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
        case .analysis: return [.noteID, .revisionLabel, .documentDate, .website]
        case .thesis: return [.institution, .degree, .year, .website]
        case .book: return [.editors, .publisher, .edition, .isbn, .year, .website]
        case .chapter: return [.bookTitle, .editors, .publisher, .edition, .isbn, .year, .website]
        case .presentation, .lecture: return [.event, .institution, .documentDate, .website]
        case .report: return [.institution, .publicationReference, .year, .website]
        case .proceedings: return [.bookTitle, .event, .year, .doi, .arxiv, .website]
        case .journal, .preprint: return [.collaboration, .year, .journal, .doi, .arxiv, .website]
        default: return [.year, .website]
        }
    }
}

extension Metadata {
    var category: Category {
        if let selected = Category(rawValue: self[.category]) { return selected }
        if let type = MaterialType.legacy(self[.type]) { return type.category }
        if [.doi, .arxiv, .journal, .bibtex].contains(where: { !self[$0].isEmpty }) { return .publications }
        return .other
    }

    var typeName: String {
        if let mapped = MaterialType.legacy(self[.type]) { return mapped.rawValue }
        if !self[.type].isEmpty { return self[.type] }
        return category == .analysis ? MaterialType.analysis.rawValue : MaterialType.unclassified.rawValue
    }
    var kind: MaterialType { MaterialType(rawValue: typeName) ?? .other }

    func identifier(_ field: Field) -> String? {
        var value = self[field].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let prefix = field == .doi ? #"^(?:https?://(?:dx\.)?doi\.org/|doi:\s*)"# : #"^(?:https?://arxiv\.org/abs/|arxiv:\s*)"#
        value = value.replacingOccurrences(of: prefix, with: "", options: .regularExpression)
        if field == .arxiv { value = value.replacingOccurrences(of: #"v[0-9]+$"#, with: "", options: .regularExpression) }
        return value.isEmpty ? nil : value
    }
    var populatedKeys: Set<String> {
        var keys = Set(fields.filter { !$0.value.isEmpty }.keys)
        if !authors.isEmpty { keys.insert("authors") }
        if !tags.isEmpty { keys.insert("tags") }
        if !collections.isEmpty { keys.insert("collections") }
        return keys
    }
}

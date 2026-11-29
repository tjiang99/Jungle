import Foundation

enum Category: String, CaseIterable, Identifiable, Codable {
    case publications = "Publications"
    case analysis = "Analysis notes"
    case other = "Other research materials"
    var id: Self { self }
    var types: [String] {
        switch self {
        case .publications: return ["Journal article", "Preprint", "Thesis", "Book", "Conference paper"]
        case .analysis: return ["Analysis note", "Internal note"]
        case .other: return ["Conference presentation", "Technical report", "Technical material", "Other"]
        }
    }
}

extension Metadata {
    var category: Category {
        if let selected = Category(rawValue: self[.category]) { return selected }
        if let byType = Category.allCases.first(where: { $0.types.contains(self[.type]) }) { return byType }
        if [.doi, .arxiv, .journal, .bibtex].contains(where: { !self[$0].isEmpty }) { return .publications }
        return .other
    }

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

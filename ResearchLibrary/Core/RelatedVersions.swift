import Foundation

struct RelatedVersion: Identifiable {
    let item: Material
    let reason: String
    var id: UUID { item.id }

    static func find(for selected: Material, among records: [Material]) -> [Self] {
        let evidence = WorkEvidence(selected)
        return records.compactMap { row in
            guard row.id != selected.id, !row.deleted, let reason = evidence.relationship(to:WorkEvidence(row)) else { return nil }
            return Self(item:row,reason:reason)
        }.sorted { $0.item.displayTitle.localizedStandardCompare($1.item.displayTitle) == .orderedAscending }
    }

    private struct WorkEvidence {
        let hash: String?
        let identifiers: Set<PublicIdentifier>
        let noteID: String?
        let book: Bool
        let title: String
        let authors: Set<String>

        init(_ item: Material) {
            let m = item.metadata
            hash = item.location?.hash ?? item.hash
            identifiers = Set(PublicIdentifier.options(m,includePending:true).filter { [.arxiv,.doi,.isbn].contains($0.field) })
            let note = TitleEvidence.internalID(m[.noteID]) ?? TitleEvidence.internalID(m[.reportNumber])
            noteID = note.flatMap { TitleEvidence.matches($0,#"(?i)(?:ANA|INT)-[0-9]{4}-[0-9]+$"#) ? $0.lowercased() : nil }
            book = m.kind == .book
            title = Self.normalized(m[.title])
            authors = Set(m.authors.map(Self.normalized).filter { !$0.isEmpty })
        }
        static func normalized(_ value: String) -> String {
            value.folding(options:[.caseInsensitive,.diacriticInsensitive],locale:Locale(identifier:"en_US_POSIX"))
                .split { !$0.isLetter && !$0.isNumber }.joined(separator:" ")
        }
        func relationship(to other: Self) -> String? {
            if let hash, hash == other.hash { return "Identical PDF bytes at separate locations" }
            if let noteID, noteID == other.noteID { return "Same numbered internal note" }
            let shared = identifiers.intersection(other.identifiers)
            for field in [Field.doi,.arxiv,.isbn] {
                if let match = shared.sorted(by:{ $0.value < $1.value }).first(where:{ $0.field == field }) {
                    return "Shared " + field.label + " · " + match.value
                }
            }
            if book, other.book, !title.isEmpty, title == other.title, !authors.isDisjoint(with:other.authors) {
                return "Possible book edition · same title and author"
            }
            return nil
        }
    }
}

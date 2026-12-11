import Foundation

struct LibraryReviewRow: Codable {
    let uuid: UUID
    let previousTitle: String?
    let currentTitle, proposedTitle, titleProvenance, confirmation, workflow, secondaryType: String
    let citationStatus, citationReason, noteStatus, destination: String
    let appliedChanges: [String]
}

extension LibraryStore {
    func reviewLibrary(before: [UUID:Material] = [:]) throws -> [LibraryReviewRow] {
        let config = try obsidianConnection()
        return try records().filter { !$0.deleted && $0.metadata.workflow != .slides }.map { item in
            try Task.checkCancellation()
            let m = item.metadata, prior = before[item.id]?.metadata
            var changes: [String] = []
            if let prior {
                changes = Field.allCases.compactMap { prior[$0] == m[$0] ? nil : $0.label }
                if prior.authors != m.authors { changes.append("Authors") }
                if prior.workflow != m.workflow { changes.append("Workflow") }
                if prior.pendingFields != m.pendingFields { changes.append("Field confirmation") }
            }
            let preview = try? previewRepair(item,mode:.title)
            let proposal = preview?.proposed[.title] ?? ""
            let status = BibTeX.status(item)
            let linked = !m[.notePath].isEmpty
            let path: String
            if linked, m[.vault].hasPrefix("/") { path = URL(fileURLWithPath:m[.vault]).appendingPathComponent(m[.notePath]).path }
            else { path = (try? config?.target(item).path) ?? m[.notePath] }
            let note = linked ? (FileManager.default.fileExists(atPath:path) ? "Linked" : "Check linked path") : "No associated note"
            return LibraryReviewRow(uuid:item.id,previousTitle:before[item.id].map { $0.metadata[.title].isEmpty ? $0.displayTitle : $0.metadata[.title] },currentTitle:item.displayTitle,proposedTitle:proposal,
                titleProvenance:(m.origins["title"]?.rawValue ?? "Filename") + (preview?.proposed.titleCandidates?.first.map { " · candidate: " + $0.provenance } ?? ""),
                confirmation:m[.title].isEmpty ? "Unresolved" : m.pendingFields?.contains("title") == true ? "Awaiting confirmation" : "Confirmed",
                workflow:m.workflow.rawValue,secondaryType:m.typeName,citationStatus:status,
                citationReason:m[.bibtex].isEmpty ? (m.workflow == .analysis ? "Optional for analysis notes" : "No saved citation. Choose Find Reference Online or Generate BibTeX.") : (BibTeX.fieldWarning(in:m[.bibtex]) ?? ""),
                noteStatus:note,destination:path.isEmpty ? "Connect Obsidian to set a destination" : path,appliedChanges:changes)
        }
    }
}

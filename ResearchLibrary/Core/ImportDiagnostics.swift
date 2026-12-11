import Foundation

/// Aggregate-only serialization. URLs, filenames, titles, notes and PDF text never enter this value.
struct ImportDiagnostics: Codable {
    var discovered: Int
    var successful = 0
    var failed = 0
    var exactDuplicates = 0
    var potentialDuplicates = 0
    var unreadableLocations: Int
    var skippedSymbolicLinks: Int
    var unprocessed: Int
    var cancelled: Bool
    var processingSeconds: Double
    var byCategory: [String: Int] = [:]
    var byMaterialType: [String: Int] = [:]
    var fieldsPresent: [String: Int]
    var requiringReview = 0
    var missingWebsite = 0
    var missingObsidianLink = 0
    var withStoredBibTeX = 0

    init(discovery: Discovery, outcomes: [ImportOutcome], records: [Material], elapsed: TimeInterval, cancelled: Bool) {
        discovered = discovery.files.count
        unprocessed = max(0, discovered - outcomes.count)
        unreadableLocations = discovery.unreadable.count
        skippedSymbolicLinks = discovery.skippedLinks
        processingSeconds = elapsed
        self.cancelled = cancelled
        let keys = Field.allCases.map(\.rawValue) + ["authors", "collections", "tags"]
        fieldsPresent = Dictionary(uniqueKeysWithValues: keys.map { ($0, 0) })
        let index = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        for entry in outcomes {
            switch entry.status {
            case .exact: exactDuplicates += 1
            case .failed: failed += 1
            case .imported:
                successful += 1
                if !entry.potential.isEmpty { potentialDuplicates += 1 }
                guard let id = entry.record, let item = index[id] else { continue }
                let m = item.metadata
                byCategory[m.category.rawValue, default: 0] += 1
                let knownTypes = Category.allCases.flatMap(\.types)
                let type = knownTypes.contains(m[.type]) ? m[.type] : "Unspecified"
                byMaterialType[type, default: 0] += 1
                for key in m.populatedKeys where fieldsPresent[key] != nil { fieldsPresent[key, default: 0] += 1 }
                if m.workflow == .slides { continue }
                if !item.reviewReasons.isEmpty { requiringReview += 1 }
                if m[.website].isEmpty || m.origins["website"] == .identifierLink { missingWebsite += 1 }
                if m[.notePath].isEmpty || m[.vault].isEmpty { missingObsidianLink += 1 }
                if !m[.bibtex].isEmpty { withStoredBibTeX += 1 }
            }
        }
    }
    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}

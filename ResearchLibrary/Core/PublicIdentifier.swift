import Foundation

struct PublicIdentifier: Hashable {
    let field: Field
    let value: String
    var author = ""
    var label: String { field == .title ? value + " · " + author : field.label + " " + value }

    init?(_ m: Metadata) {
        guard let first = Self.options(m, includePending: false).first else { return nil }
        self = first
    }
    init(_ field: Field, _ value: String, author: String = "") {
        self.field = field; self.value = value; self.author = author
    }
    static func options(_ m: Metadata, includePending: Bool) -> [Self] {
        guard m.category != .analysis, m.kind != .analysis, m[.noteID].isEmpty,
              !TitleEvidence.matches([m[.title], m[.reportNumber], m[.type]].joined(separator: " "),
                 #"(?i)\b(?:internal (?:analysis |research )?note|analysis note|LHCb-(?:ANA|INT)-)"#),
              [.journal, .preprint, .proceedings, .lecture, .book, .chapter, .thesis, .report, .unclassified].contains(m.kind) else { return [] }
        var result: [Self] = []
        for field in [Field.arxiv, .doi, .inspire, .reportNumber] {
            guard includePending || m.pendingFields?.contains(field.rawValue) != true else { continue }
            let v = [.doi, .arxiv].contains(field) ? m.identifier(field) ?? "" : m[field].trimmingCharacters(in: .whitespacesAndNewlines)
            let pattern: String
            switch field {
            case .arxiv: pattern = #"^(?:\d{4}\.\d{4,5}|[a-z][a-z.-]+/\d{7})$"#
            case .doi: pattern = #"^10\.\d{4,9}/[a-z0-9._();:/-]+$"#
            case .inspire: pattern = #"^[1-9]\d{0,9}$"#
            default: pattern = "^" + TitleEvidence.reportPattern + "$"
            }
            guard v.count <= 180, TitleEvidence.matches(v, pattern), !v.components(separatedBy: "/").contains(where: { ["", ".", ".."].contains($0) }) else { continue }
            result.append(Self(field, v))
        }
        let title = m[.title]
        if let author = m.authors.first, m.pendingFields?.isDisjoint(with: ["authors", "title"]) != false,
           !TitleEvidence.rejected(title), title.count <= 300, (2...150).contains(author.count),
           ![title, author].contains(where: { $0.contains("\"") || $0.contains("\\") || $0.contains(where: \.isNewline) }) {
            result.append(Self(.title, title, author: author))
        }
        return result
    }
    static func forBatch(_ m: Metadata) -> Self? {
        if m.publicLookupAllowed == true {
            for field in [Field.arxiv, .doi, .inspire] where !m[field].isEmpty {
                let query = field == .inspire ? "INSPIRE " + m[field] : m[field]
                if case .exact(let id)? = try? DiscoveryQuery.parse(query,authors:""), id.field == field { return id }
            }
        }
        return Self(m)
    }
    static func words(_ text: String) -> [String] {
        // INSPIRE indexes many older formulae as spelled-out Greek and ASCII arrows.
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        let tokens = folded.map { c -> String in
            if c.unicodeScalars.allSatisfy({ (0x370...0x3ff).contains($0.value) }),
               let name = String(c).applyingTransform(.toLatin, reverse: false),
               let scalarName = c.unicodeScalars.first?.properties.name?.components(separatedBy: " LETTER ").last {
                return " " + (scalarName.count < 9 ? scalarName.lowercased() : name) + " "
            }
            return String(c)
        }.joined()
        return tokens.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    var searchAuthor: String {
        let parts = author.split(whereSeparator: \.isWhitespace)
        guard !author.contains(","), parts.count > 1, let last = parts.last else { return author }
        return String(last) + ", " + parts.dropLast().joined(separator: " ")
    }
    static func sameAuthor(_ a: String, _ b: String) -> Bool { words(a).sorted() == words(b).sorted() }
}

enum CatalogFailure: LocalizedError {
    case missing, ambiguous, invalid, http(Int)
    var errorDescription: String? {
        switch self {
        case .missing: return "No provider record. Check the identifier or try another confirmed public identifier."
        case .ambiguous: return "Ambiguous bibliographic match. Use an exact DOI, arXiv ID or INSPIRE record ID."
        case .invalid: return "API response could not be validated against the requested public record."
        case .http(let code): return "Network or API failure (HTTP " + String(code) + "). Try again later."
        }
    }
}

actor CatalogCache {
    static let shared = CatalogCache()
    private var responses: [PublicIdentifier: (Date, CatalogProposal)] = [:]
    private var next: [String: Date] = [:]
    func cached(_ key: PublicIdentifier) -> CatalogProposal? {
        guard let entry = responses[key], Date().timeIntervalSince(entry.0) < 3600 else { return nil }
        return entry.1
    }
    func save(_ proposal: CatalogProposal, for id: PublicIdentifier) {
        if responses.count >= 256 { responses = responses.filter { Date().timeIntervalSince($0.value.0) < 3600 }
            if let first = responses.min(by: { $0.value.0 < $1.value.0 })?.key, responses.count >= 256 { responses.removeValue(forKey: first) }
        }
        responses[id] = (Date(), proposal)
    }
    func wait(for host: String) async throws {
        while let date = next[host], date > Date() { try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow))) }
        try Task.checkCancellation()
        next[host] = Date().addingTimeInterval(host.contains("arxiv.org") ? 3.1 : 0.55)
    }
    func backoff(_ host: String, seconds: Double) { next[host] = Date().addingTimeInterval(max(1, seconds)) }
}

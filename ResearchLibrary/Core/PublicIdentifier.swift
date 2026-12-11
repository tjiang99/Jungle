import Foundation

struct PublicIdentifier: Hashable {
    let field: Field
    let value: String
    var author = ""
    var label: String {
        if field == .title { return author.isEmpty ? value : value + " · " + author }
        return field.label + " " + value
    }

    init?(_ m: Metadata) {
        guard let first = Self.options(m, includePending: false).first else { return nil }
        self = first
    }
    init(_ field: Field, _ value: String, author: String = "") {
        self.field = field; self.value = value; self.author = author
    }

    static func isInternalMetadata(_ m: Metadata) -> Bool {
        if m.identification?.restrictsLookup == true || m.workflow != .reference || m.category == .analysis || m.kind == .analysis || !m[.noteID].isEmpty { return true }
        if TitleEvidence.internalID(m[.reportNumber]) != nil { return true }
        return TitleEvidence.matches([m[.title], m[.reportNumber], m[.type]].joined(separator: " "),
                                     #"(?i)\b(?:internal (?:analysis |research )?note|analysis note|LHCb-(?:ANA|INT)-)"#)
    }

    static func options(_ m: Metadata, includePending: Bool) -> [Self] {
        guard !isInternalMetadata(m) else { return [] }
        var result: [Self] = []
        for field in [Field.arxiv, .doi, .inspire, .isbn, .reportNumber] {
            guard includePending || m.pendingFields?.contains(field.rawValue) != true else { continue }
            let raw = m[field].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { continue }
            if field == .doi && (raw.contains("?") || raw.contains("#")) { continue }
            if field == .isbn {
                for isbn in Metadata.validISBNs(in: raw) {
                    result.append(Self(.isbn, isbn))
                }
                continue
            }
            let v = [.doi, .arxiv].contains(field) ? m.identifier(field) ?? "" : raw
            let pattern: String
            switch field {
            case .arxiv: pattern = #"^(?:\d{4}\.\d{4,5}|[a-z][a-z.-]+/\d{7})$"#
            case .doi: pattern = #"^10\.\d{4,9}/[a-z0-9._();:/+<>-]+$"#
            case .inspire: pattern = #"^[1-9]\d{0,9}$"#
            default: pattern = "^" + TitleEvidence.reportPattern + "$"
            }
            guard v.count <= 180, TitleEvidence.matches(v, pattern),
                  !v.components(separatedBy: "/").contains(where: { ["", ".", ".."].contains($0) }) else { continue }
            result.append(Self(field, v))
        }
        let title = m[.title].trimmingCharacters(in: .whitespacesAndNewlines)
        let titleOK = includePending || m.pendingFields?.contains("title") != true
        let authorOK = includePending || m.pendingFields?.contains("authors") != true
        let collabOK = includePending || m.pendingFields?.contains("collaboration") != true
        let creator = (authorOK ? m.authors.first : nil) ?? (collabOK && !m[.collaboration].isEmpty ? m[.collaboration] : nil) ?? ""
        if !creator.isEmpty, titleOK,
           !TitleEvidence.rejected(title), title.count <= 320, (2...150).contains(creator.count),
           ![title, creator].contains(where: { $0.contains("\"") || $0.contains(where: \.isNewline) }) {
            result.append(Self(.title, title, author: creator))
        }
        return result
    }

    static func forBatch(_ m: Metadata) -> Self? {
        guard !isInternalMetadata(m) else { return nil }
        if m.publicLookupAllowed == true {
            for field in [Field.arxiv, .doi, .inspire, .isbn, .reportNumber] where !m[field].isEmpty {
                if field == .isbn, let isbn = m.normalizedISBNs.first {
                    return Self(.isbn, isbn)
                }
                let query = field == .inspire ? "INSPIRE " + m[field] : m[field]
                if case .exact(let id)? = try? DiscoveryQuery.parse(query, authors: ""), id.field == field { return id }
            }
            if !isInternalMetadata(m) {
                let title = m[.title].trimmingCharacters(in: .whitespacesAndNewlines)
                let creator = m.authors.first ?? (!m[.collaboration].isEmpty ? m[.collaboration] : "")
                if !TitleEvidence.rejected(title), !title.isEmpty, !creator.isEmpty {
                    return Self(.title, title, author: creator)
                }
            }
        }
        return Self(m)
    }

    /// Convert HTML / MathML / JATS tags into clean canonical inline TeX and collapse whitespace.
    static func cleanMarkup(_ text: String) -> String {
        ScientificText.markupToTeX(text)
    }

    /// Normalized tokens for title comparison across Unicode, LaTeX, MathML, and INSPIRE ASCII spellings.
    static func words(_ text: String) -> [String] {
        var s = ScientificText.markupToTeX(text)
        // Normalize LaTeX spacing/formatting commands while preserving content inside braces
        for pat in [#"\\!"#, #"\\,"#, #"\\;"#, #"\\:"#, #"\\quad\b"#, #"\\qquad\b"#, #"\\mathrm\b"#, #"\\mathcal\b"#, #"\\text\b"#, #"\\textrm\b"#, #"\\mathbf\b"#, #"\\mathit\b"#, #"\\bar\b"#, #"\\overline\b"#, #"\\tilde\b"#, #"\\hat\b"#, #"\\vec\b"#, #"\\frac\b"#, #"\\sqrt\b"#, #"\\ensuremath\b"#, #"\\left\b"#, #"\\right\b"#, #"\\it\b"#, #"\\rm\b"#] {
            s = s.replacingOccurrences(of: pat, with: " ", options: .regularExpression)
        }
        s = s.replacingOccurrences(of: #"\\to\b|\\rightarrow\b|\\longrightarrow\b|--->|-->|->|→"#, with: " to ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\\ell\b|ℓ"#, with: " l ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\\(?:pm|mp|times|cdot|ast|prime)\b"#, with: " ", options: .regularExpression)
        // Separate TeX Greek commands from subscripts/superscripts so \Lambda_b^0 and Λ_b^0 tokenize consistently
        s = s.replacingOccurrences(of: #"\\([A-Za-z]+)"#, with: " $1 ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[\$\{\}\^_]"#, with: "", options: .regularExpression)
        // Expand Unicode superscripts/subscripts to plain characters before tokenizing
        let up = Dictionary(uniqueKeysWithValues: zip(ScientificText.supers, "0123456789+-=()"))
        let down = Dictionary(uniqueKeysWithValues: zip(ScientificText.subs, "0123456789+-=()aehijklmnoprstuvx"))
        s = s.map { c -> String in
            if c == "\u{0304}" || c == "\u{0303}" || c == "\u{0302}" { return "" }
            if let u = up[c] { return String(u) }
            if let d = down[c] { return String(d) }
            if c == "−" { return "-" }
            return String(c)
        }.joined()
        // INSPIRE indexes many older formulae as spelled-out Greek and ASCII arrows.
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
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

    /// Significant content words (drops very short math/noise tokens for robust fuzzy similarity).
    static func contentWords(_ text: String) -> Set<String> {
        let stop: Set<String> = ["a", "an", "the", "of", "in", "on", "for", "and", "to", "with", "at", "by", "from", "as", "is", "are", "into", "using", "via"]
        return Set(words(text).filter { $0.count >= 2 && !stop.contains($0) })
    }

    var searchAuthor: String {
        let parts = author.split(whereSeparator: \.isWhitespace)
        guard !author.contains(","), parts.count > 1, let last = parts.last else { return author }
        return String(last) + ", " + parts.dropLast().joined(separator: " ")
    }

    static func surnameToken(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw: String
        if let comma = trimmed.firstIndex(of: ",") {
            raw = String(trimmed[..<comma])
        } else {
            let parts = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
            if parts.count >= 2 && ["de", "del", "della", "van", "von", "di", "da", "le", "la", "dos", "das"].contains(parts[parts.count - 2].lowercased()) {
                raw = parts.suffix(2).joined(separator: " ")
            } else {
                raw = parts.last ?? trimmed
            }
        }
        return raw.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: #"[^a-z0-9]"#, with: "", options: .regularExpression)
            .lowercased()
    }

    /// Strict legacy compatibility helper (exact word-bag equality) plus smarter `authorMatches`.
    static func sameAuthor(_ a: String, _ b: String) -> Bool { words(a).sorted() == words(b).sorted() }

    /// Evidence-based author/collaboration name comparison:
    /// Handles "Y. Nir" <-> "Nir, Yosef", "H. J. Lipkin" <-> "Lipkin, Harry J.",
    /// "Philippe d'Argent" <-> "d'Argent, Philippe", "Joaquim Matías" <-> "Matias, Joaquim",
    /// and "LHCb Collaboration" <-> "LHCb".
    static func authorMatches(_ a: String, _ b: String) -> Bool {
        if sameAuthor(a, b) { return true }
        let ca = a.replacingOccurrences(of: #"(?i)\b(?:the|collaboration)\b"#, with: "", options: .regularExpression)
        let cb = b.replacingOccurrences(of: #"(?i)\b(?:the|collaboration)\b"#, with: "", options: .regularExpression)
        let wa = words(ca), wb = words(cb)
        guard !wa.isEmpty, !wb.isEmpty else { return false }
        // Collaboration single-token match (e.g. "LHCb" == "LHCb")
        if wa.count == 1 && wb.count == 1 && wa[0] == wb[0] { return true }
        let sa = surnameToken(a), sb = surnameToken(b)
        guard !sa.isEmpty, !sb.isEmpty else { return false }
        let surnameAgrees = sa == sb || (sa.count >= 4 && sb.count >= 4 && (sa.hasSuffix(sb) || sb.hasSuffix(sa)))
        guard surnameAgrees else { return false }
        // Check first-name / initial compatibility if both have given names
        func givenTokens(_ name: String) -> [String] {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if let comma = trimmed.firstIndex(of: ",") {
                return words(String(trimmed[trimmed.index(after: comma)...]))
            }
            let parts = trimmed.split(whereSeparator: \.isWhitespace).dropLast()
            return words(parts.joined(separator: " "))
        }
        let ga = givenTokens(a), gb = givenTokens(b)
        if ga.isEmpty || gb.isEmpty { return true }
        // At least one given name or initial agrees (first letter match)
        return ga.contains { ta in gb.contains { tb in ta.first == tb.first } }
    }
}

enum CatalogFailure: LocalizedError {
    case missing, ambiguous, invalid, http(Int)
    var errorDescription: String? {
        switch self {
        case .missing: return "No provider record. Check the identifier or search by title and authors."
        case .ambiguous: return "Multiple bibliographic matches found. Compare candidates to select the exact work."
        case .invalid: return "API response could not be validated against the requested public record."
        case .http(let code): return "Network or API failure (HTTP " + String(code) + "). Try again later."
        }
    }
}

actor CatalogCache {
    static let shared = CatalogCache()
    private var responses: [PublicIdentifier: (Date, CatalogProposal)] = [:]
    private var searches: [String: (Date, DiscoveryResult)] = [:]
    private var next: [String: Date] = [:]

    func cached(_ key: PublicIdentifier) -> CatalogProposal? {
        guard let entry = responses[key], Date().timeIntervalSince(entry.0) < 3600 else { return nil }
        return entry.1
    }
    func save(_ proposal: CatalogProposal, for id: PublicIdentifier) {
        if responses.count >= 256 {
            responses = responses.filter { Date().timeIntervalSince($0.value.0) < 3600 }
            if let first = responses.min(by: { $0.value.0 < $1.value.0 })?.key, responses.count >= 256 {
                responses.removeValue(forKey: first)
            }
        }
        responses[id] = (Date(), proposal)
    }

    func cachedSearch(_ key: String) -> DiscoveryResult? {
        guard let entry = searches[key], Date().timeIntervalSince(entry.0) < 1800 else { return nil }
        return entry.1
    }
    func saveSearch(_ result: DiscoveryResult, for key: String) {
        if searches.count >= 128 {
            searches = searches.filter { Date().timeIntervalSince($0.value.0) < 1800 }
            if let first = searches.min(by: { $0.value.0 < $1.value.0 })?.key, searches.count >= 128 {
                searches.removeValue(forKey: first)
            }
        }
        searches[key] = (Date(), result)
    }

    func wait(for host: String) async throws {
        while let date = next[host], date > Date() {
            try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
        }
        try Task.checkCancellation()
        let interval: TimeInterval
        if host.contains("arxiv.org") { interval = 3.1 }
        else if host.contains("inspirehep.net") { interval = 0.38 }
        else if host.contains("openlibrary.org") { interval = 0.5 }
        else if host.contains("crossref.org") { interval = 0.25 }
        else { interval = 0.4 }
        next[host] = Date().addingTimeInterval(interval)
    }
    func backoff(_ host: String, seconds: Double) { next[host] = Date().addingTimeInterval(max(1, seconds)) }
}

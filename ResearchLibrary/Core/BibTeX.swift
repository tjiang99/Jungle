import Foundation

enum CitationStatus: String, CaseIterable, Equatable {
    case ready = "Verified / Ready"
    case matching = "Matching"
    case needsReview = "Needs review"
    case lookupFailed = "Lookup failed"
    case notAuthorized = "Public lookup not authorized"
    case notRequired = "Not required"
    case approvedAsIs = "Approved as is"

    var symbol: String {
        switch self {
        case .ready: return "checkmark.seal.fill"
        case .matching: return "arrow.triangle.2.circlepath.circle"
        case .needsReview: return "exclamationmark.circle.fill"
        case .lookupFailed: return "wifi.exclamationmark"
        case .notAuthorized: return "lock.circle"
        case .notRequired: return "minus.circle"
        case .approvedAsIs: return "checkmark.circle"
        }
    }
}

struct CitationAssessment: Equatable {
    let status: CitationStatus
    let reason: String?
    let summary: String
    let detail: String
    let nextAction: String
    let provenance: String?
    let warnings: [String]
    let isExportable: Bool
    let needsUserDecision: Bool
    let pendingCandidates: [PendingMatchCandidate]
}

struct BibTeXExportResult {
    let bibtex: String
    let exportedCount: Int
    let skipped: [(item: Material, reason: String)]
    let renamedKeys: [(original: String, resolved: String, title: String)]
}

enum BibTeX {
    struct ParsedEntry {
        let type: String
        let key: String
        let fields: [String: String]
        let unescapedField: String?
        let hasUndefinedMonthMacro: Bool
        let duplicateFields: [String]
    }

    /// Parse exactly one entry (skipping leading @comment/@string/@preamble). Keep source intact for copying/export.
    static func key(in source: String) throws -> String {
        var parser = Parser(source)
        return try parser.parse()
    }

    static func parseEntry(_ source: String) throws -> ParsedEntry {
        var parser = Parser(source, tolerateDuplicateFields: true)
        let key = try parser.parse()
        return ParsedEntry(
            type: parser.entryType,
            key: key,
            fields: parser.parsedFields,
            unescapedField: parser.unescapedField,
            hasUndefinedMonthMacro: parser.undefinedMonthMacro != nil,
            duplicateFields: parser.duplicateFields
        )
    }

    static func fieldWarning(in source: String) -> String? {
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var parser = Parser(source, tolerateDuplicateFields: true)
        guard (try? parser.parse()) != nil else { return nil }
        if let field = parser.unescapedField {
            return "Check LaTeX special characters in the " + field + " field before typesetting."
        }
        if let month = parser.undefinedMonthMacro {
            return "Replace bare month macro “" + month + "” with a standard three-letter macro (e.g. " + String(month.prefix(3).lowercased()) + ") before typesetting."
        }
        return nil
    }

    static func preservingKey(_ key: String, in source: String) throws -> String {
        var parser = Parser(source, tolerateDuplicateFields: true)
        _ = try parser.parse()
        var letters = parser.input
        letters.replaceSubrange(parser.keyRange, with: key)
        let changed = String(letters)
        guard try self.key(in: changed) == key else { throw LibraryError.message("Review the existing citation key in Edit BibTeX.") }
        return changed
    }

    /// Clean human-readable citation key such as Gronau:2005, Grupen:2023, LHCb:2022.
    static func suggestedKey(for m: Metadata, fallbackID: UUID? = nil) -> String {
        let rawCreator: String
        if !m[.collaboration].isEmpty && (m.authors.isEmpty || m.authors.count > 10) {
            rawCreator = m[.collaboration]
                .replacingOccurrences(of: #"(?i)\b(?:the\s+|collaboration)\b"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let first = m.authors.first {
            rawCreator = surname(of: first)
        } else if !m[.collaboration].isEmpty {
            rawCreator = m[.collaboration]
                .replacingOccurrences(of: #"(?i)\b(?:the\s+|collaboration)\b"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else if !m[.editors].isEmpty {
            rawCreator = surname(of: m[.editors].components(separatedBy: CharacterSet(charactersIn: ";\n")).first ?? m[.editors])
        } else {
            rawCreator = m[.title].split(whereSeparator: { !$0.isLetter }).first.map(String.init) ?? ""
        }
        let cleanCreator = sanitizeKeyToken(rawCreator)
        let year = m[.year].range(of: #"(?:18|19|20)\d{2}"#, options: .regularExpression).map { String(m[.year][$0]) } ?? ""
        if !cleanCreator.isEmpty {
            return year.isEmpty ? cleanCreator : cleanCreator + ":" + year
        }
        let suffix = fallbackID.map { String($0.uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased() } ?? "entry"
        return "ref" + suffix
    }

    static func uniqueKey(base: String, avoiding existing: Set<String>) -> String {
        let lowered = Set(existing.map { $0.lowercased() })
        if !lowered.contains(base.lowercased()) { return base }
        for scalar in UnicodeScalar("a").value...UnicodeScalar("z").value {
            let candidate = base + String(UnicodeScalar(scalar)!)
            if !lowered.contains(candidate.lowercased()) { return candidate }
        }
        var n = 2
        while lowered.contains((base + "_" + String(n)).lowercased()) { n += 1 }
        return base + "_" + String(n)
    }

    static func isCleanKey(_ key: String) -> Bool {
        guard !key.isEmpty, key.count <= 80, !key.contains("://") else { return false }
        return key.unicodeScalars.allSatisfy { s in
            s.isASCII && (CharacterSet.alphanumerics.contains(s) || ":._-/".unicodeScalars.contains(s))
        }
    }

    private static func surname(of name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let comma = trimmed.firstIndex(of: ",") {
            return String(trimmed[..<comma]).trimmingCharacters(in: .whitespaces)
        }
        return trimmed.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? trimmed
    }

    private static func sanitizeKeyToken(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let cleaned = text.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .unicodeScalars.filter { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") }
        let out = String(String.UnicodeScalarView(cleaned)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return out.isEmpty ? folded.filter { $0.isASCII && $0.isLetter } : out
    }

    // Provider responses sometimes spell out a bare month macro, omit verified book editions,
    // use a URL as the citation key, or leak raw HTML entities. Normalize while retaining the raw entry.
    static func publisherBook(_ source: String, edition: String) throws -> (source: String, changes: [String]) {
        var meta = Metadata()
        meta[.type] = MaterialType.book.rawValue
        meta[.edition] = edition
        let normalized = try normalizeProvider(source, metadata: meta, provider: .crossrefCatalog)
        return (normalized.source, normalized.changes)
    }

    static func normalizeProvider(_ rawSource: String, metadata: Metadata, provider: Origin, evidence: [String:String] = [:]) throws -> (source: String, key: String, changes: [String]) {
        var working = rawSource.trimmingCharacters(in: .whitespacesAndNewlines)
        var changes: [String] = []

        // Strip leading @comment/@string/@preamble or stray prose before the actual entry
        var parser = Parser(working, tolerateDuplicateFields: true)
        var parsedKey = try parser.parse()
        if parser.entryStart > 0 {
            working = String(parser.input[parser.entryStart...]).trimmingCharacters(in: .whitespacesAndNewlines)
            parser = Parser(working, tolerateDuplicateFields: true)
            parsedKey = try parser.parse()
        }

        // Remove duplicate fields if provider emitted repeated keys (keep first occurrence)
        if !parser.duplicateFieldRanges.isEmpty {
            var chars = parser.input
            for range in parser.duplicateFieldRanges.sorted(by: { $0.lowerBound > $1.lowerBound }) {
                chars.removeSubrange(range)
            }
            working = String(chars)
            changes.append("Removed duplicate provider field(s): " + parser.duplicateFields.joined(separator: ", "))
            parser = Parser(working, tolerateDuplicateFields: true)
            parsedKey = try parser.parse()
        }

        // Fix URL-as-key or non-ASCII/dirty keys (e.g. DataCite emits https://doi.org/... as the key)
        if !isCleanKey(parsedKey) {
            let clean = suggestedKey(for: metadata)
            if !clean.isEmpty, clean != parsedKey {
                working = try preservingKey(clean, in: working)
                changes.append("Replaced non-standard key “" + parsedKey + "” with “" + clean + "”")
                parser = Parser(working, tolerateDuplicateFields: true)
                parsedKey = try parser.parse()
            }
        }

        // Apply structural edits from right to left so character indices remain valid
        var chars = parser.input
        var edits: [(Range<Int>, String, String)] = []

        if provider == .inspireCatalog, let primary = evidence["Primary publication DOI"],
           primary.lowercased() == metadata.identifier(.doi), let supplied = parser.parsedFields["doi"]?.lowercased(),
           let supplements = evidence["Supplement DOIs"]?.components(separatedBy:"\n"),
           supplied != primary.lowercased(), supplements.contains(supplied), let range = parser.valueRanges["doi"] {
            edits.append((range,"{" + primary + "}","Used the deposited primary publication DOI instead of the supplement DOI " + supplied))
        }

        // 1. Bare full month name -> standard 3-letter BibTeX macro
        if let range = parser.valueRanges["month"] {
            let token = String(chars[range]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let names = ["january","february","march","april","may","june","july","august","september","october","november","december"]
            if token.count > 3, names.contains(token) {
                let macro = String(token.prefix(3))
                edits.append((range, macro, "Standard BibTeX month macro " + macro))
            }
        }

        // 2. Clean raw HTML / MathML entities leaked into text fields (e.g. Crossref MathML or DataCite &gt; / &amp;)
        for fieldName in ["title", "booktitle", "journal", "publisher", "keywords", "abstract"] {
            if let range = parser.valueRanges[fieldName] {
                let rawVal = String(chars[range])
                if rawVal.contains("&gt;") || rawVal.contains("&lt;") || rawVal.contains("&amp;") || rawVal.range(of: #"</?(?:mml:math|math|i|b|em|strong|sub|sup|scp|mi|mo|mn|mrow)\b[^>]*>"#, options: [.regularExpression, .caseInsensitive]) != nil {
                    var cleaned = rawVal
                    if cleaned.localizedCaseInsensitiveContains("<mml:math") || cleaned.localizedCaseInsensitiveContains("<math") {
                        // Read the field content without its BibTeX delimiter. XML decoding can
                        // introduce TeX-special characters in prose, including an ampersand.
                        let inner = parser.parsedFields[fieldName] ?? rawVal
                        let converted = try texValue(ScientificText.markupToTeX(inner))
                        let value = fieldName == "title" ? "{" + converted + "}" : converted
                        cleaned = "{" + value + "}"
                    } else {
                        cleaned = cleaned.replacingOccurrences(of: "&amp;", with: "\\&")
                        cleaned = cleaned.replacingOccurrences(of: "&gt;", with: "$>$")
                        cleaned = cleaned.replacingOccurrences(of: "&lt;", with: "$<$")
                        cleaned = cleaned.replacingOccurrences(of: #"</?(?:i|b|em|strong|scp|math|mi|mo|mn|mrow)\b[^>]*>"#, with: "", options: .regularExpression)
                        cleaned = cleaned.replacingOccurrences(of: #"<sub>([^<]{1,12})</sub>"#, with: "\\ensuremath{_{\\mathrm{$1}}}", options: .regularExpression)
                        cleaned = cleaned.replacingOccurrences(of: #"<sup>([^<]{1,12})</sup>"#, with: "\\ensuremath{^{\\mathrm{$1}}}", options: .regularExpression)
                    }
                    if cleaned != rawVal {
                        edits.append((range, cleaned, "Cleaned HTML/MathML markup in " + fieldName))
                    }
                }
            }
        }

        // Apply range replacements from end to start
        for (range, replacement, note) in edits.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
            chars.replaceSubrange(range, with: replacement)
            changes.append(note)
        }

        // 3. Inject verified book edition if missing
        let edition = metadata[.edition].trimmingCharacters(in: .whitespacesAndNewlines)
        if !edition.isEmpty {
            var reparse = Parser(String(chars), tolerateDuplicateFields: true)
            _ = try reparse.parse()
            if reparse.valueRanges["edition"] == nil {
                let ordinal = formatEditionOrdinal(edition)
                if !ordinal.isEmpty {
                    var updatedChars = reparse.input
                    let comma = updatedChars[..<reparse.close].last(where: { !$0.isWhitespace }) == "," ? "" : ","
                    updatedChars.insert(contentsOf: comma + " edition={" + ordinal + "}", at: reparse.close)
                    chars = updatedChars
                    changes.append("Edition " + ordinal + " from the publisher’s " + provider.rawValue + " deposit")
                }
            }
        }

        // Classic BibTeX reads school for a thesis and omits eprint for an article without a journal.
        // Complete only the normalized copy, using the provider metadata already associated with this entry.
        var normalized = Parser(String(chars))
        _ = try normalized.parse()
        var addition: (String,String)?
        if ["phdthesis","mastersthesis"].contains(normalized.entryType), normalized.valueRanges["school"] == nil, !metadata[.institution].isEmpty {
            addition = ("school", try texValue(metadata[.institution]))
        } else if normalized.entryType == "article", normalized.valueRanges["journal"] == nil,
                  let id = metadata.identifier(.arxiv), normalized.valueRanges["eprint"] != nil {
            if normalized.valueRanges["howpublished"] == nil { addition = ("howpublished","arXiv:" + id) }
            if let type = normalized.input.firstIndex(of: "@") {
                let start = type + 1
                // Apply the header replacement after inserting fields at the original closing delimiter.
                if let (key,value) = addition {
                    let comma = chars[..<normalized.close].last(where: { !$0.isWhitespace }) == "," ? "" : ","
                    chars.insert(contentsOf:comma + " " + key + "={" + value + "}", at:normalized.close)
                    addition = nil
                }
                if let end = chars[start...].firstIndex(where: { !$0.isLetter }) {
                    chars.replaceSubrange(start..<end,with:"misc")
                    changes.append("Use a preprint entry for this provider record without a journal")
                }
            }
        }
        if let (key,value) = addition {
            let comma = chars[..<normalized.close].last(where: { !$0.isWhitespace }) == "," ? "" : ","
            chars.insert(contentsOf:comma + " " + key + "={" + value + "}", at:normalized.close)
            changes.append("Added " + key + " from the deposited metadata")
        }

        let result = String(chars)
        let verifiedKey = try self.key(in: result)
        guard verifiedKey == parsedKey else { throw LibraryError.message("The provider citation could not be verified.") }
        return (result, verifiedKey, changes)
    }

    private static func formatEditionOrdinal(_ edition: String) -> String {
        if let number = Int(edition), number > 0 {
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: "en_US")
            formatter.numberStyle = .ordinal
            return formatter.string(from: NSNumber(value: number)) ?? String(number)
        }
        let cleaned = edition.replacingOccurrences(of: #"(?i)\s*edition\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned
    }

    /// Compare exact work identifiers only when the local field has been confirmed.
    static func identityConflict(_ entry: ParsedEntry, metadata: Metadata) -> String? {
        if metadata.pendingFields?.contains("reportNumber") != true,
           let local = TitleEvidence.publicNoteNumber(metadata[.reportNumber]),
           entry.type.lowercased() == "techreport" {
            for key in ["number", "reportnumber"] {
                if let raw = entry.fields[key], let other = TitleEvidence.publicNoteNumber(raw), other != local {
                    return "The selected report is " + local + " and this entry cites " + other + "."
                }
            }
        }
        for (field,bibField) in [(Field.doi,"doi"),(.arxiv,"eprint")] {
            guard metadata.pendingFields?.contains(field.rawValue) != true,
                  let local = metadata.identifier(field), let raw = entry.fields[bibField] else { continue }
            var candidate = Metadata(); candidate[field] = raw
            guard let cited = candidate.identifier(field), cited != local else { continue }
            let syntax = field == .doi ? #"^10\.\d{4,9}/\S+$"# : #"^(?:\d{4}\.\d{4,5}|[a-z][a-z.-]+/\d{7})$"#
            if TitleEvidence.matches(local,syntax), TitleEvidence.matches(cited,syntax) {
                return "The saved " + field.label + " (" + local + ") differs from the BibTeX entry (" + cited + ")."
            }
        }
        return nil
    }

    static func entry(for item: Material) throws -> (key: String, source: String) {
        try entry(for: item, allowPending: false)
    }

    static func entry(for item: Material, allowPending: Bool) throws -> (key: String, source: String) {
        let m = item.metadata
        func value(_ field: Field) -> String {
            (!allowPending && m.pendingFields?.contains(field.rawValue) == true) ? "" : m[field]
        }
        let supplied = value(.citationKey)
        if !m[.bibtex].isEmpty {
            guard allowPending || m.pendingFields?.contains("bibtex") != true else {
                throw LibraryError.message("Review the supplied BibTeX entry before exporting it.")
            }
            let parsed = try key(in: m[.bibtex])
            if let conflict = identityConflict(try parseEntry(m[.bibtex]),metadata:m) { throw LibraryError.message(conflict) }
            guard supplied.isEmpty || supplied == parsed else {
                throw LibraryError.message("The citation key differs from the key in the supplied entry.")
            }
            return (parsed, m[.bibtex])
        }
        return try generateEntry(from: m, fallbackID: item.id, allowPending: allowPending)
    }

    static func generateEntry(from m: Metadata, fallbackID: UUID? = nil, allowPending: Bool = false) throws -> (key: String, source: String) {
        guard m.workflow != .slides else { throw LibraryError.message("Slides are excluded from bibliography generation.") }
        func value(_ field: Field) -> String {
            (!allowPending && m.pendingFields?.contains(field.rawValue) == true) ? "" : m[field]
        }
        let supplied = value(.citationKey)
        let citationKey = supplied.isEmpty ? suggestedKey(for: m, fallbackID: fallbackID) : supplied
        var fields: [(String, String)] = []
        func field(_ name: String, _ text: String) { if !text.isEmpty { fields.append((name, text)) } }
        let title = value(.title)
        if !title.isEmpty { field("title", "{" + title + "}") }
        let authors = (!allowPending && m.pendingFields?.contains("authors") == true) ? [] : m.authors
        let collaboration = value(.collaboration)
        let editors = value(.editors)
        if !authors.isEmpty {
            field("author", authors.joined(separator: " and "))
        } else if !collaboration.isEmpty {
            field("author", "{" + collaboration + "}")
        }
        let effectiveKind = (!allowPending && m.pendingFields?.contains("type") == true) ? MaterialType.unclassified : m.kind
        let isReport = effectiveKind == .report || effectiveKind == .publicNote
        field("number", isReport ? value(.reportNumber) : value(.issue))
        let originalURL = value(.website)
        let repositoryURL = Metadata.cdsURL(value(.cdsRecord))?.absoluteString ?? ""
        let useRepositoryURL = originalURL.isEmpty || (isReport && !repositoryURL.isEmpty)
        field("url", useRepositoryURL ? repositoryURL : originalURL)
        for (name, key) in [("collaboration", Field.collaboration), ("year", .year), ("journal", .journal),
                            ("volume", .volume), ("pages", .pages), ("doi", .doi),
                            ("eprint", .arxiv), ("reportnumber", .reportNumber),
                            ("editor", .editors), ("publisher", .publisher), ("edition", .edition), ("isbn", .isbn)] {
            field(name, value(key))
        }
        if m.kind == .analysis && value(.reportNumber).isEmpty { field("reportnumber", value(.noteID)) }
        field(m.kind == .thesis ? "school" : "institution", value(.institution))
        field("booktitle", value(.bookTitle))
        if !value(.arxiv).isEmpty { field("archivePrefix", "arXiv") }
        guard !fields.isEmpty else { throw LibraryError.message("Confirm at least one bibliographic field before generating BibTeX.") }
        let type: String
        switch effectiveKind {
        case .journal: type = "article"
        case .book: type = "book"
        case .chapter: type = "incollection"
        case .thesis:
            let degree = value(.degree).lowercased()
            if degree.contains("master") { type = "mastersthesis" }
            else if degree.contains("doct") || degree.contains("dottor") || degree.replacingOccurrences(of: ".", with: "").contains("phd") { type = "phdthesis" }
            else if !value(.institution).isEmpty { type = "phdthesis" }
            else { type = "misc"; field("howpublished", "Thesis") }
        case .proceedings: type = "inproceedings"
        case .analysis, .report, .publicNote: type = "techreport"
        default: type = !value(.journal).isEmpty ? "article" : (!editors.isEmpty && !value(.publisher).isEmpty ? "book" : "misc")
        }
        let body = try fields.map { "  \($0.0) = {\(try texValue($0.1))}" }.joined(separator: ",\n")
        let result = "@\(type){\(citationKey),\n\(body)\n}"
        guard try key(in: result) == citationKey else { throw LibraryError.message("Invalid citation key.") }
        return (citationKey, result)
    }

    /// Local approval affects reminders only. Validation and export always use the underlying assessment.
    static func displayAssessment(_ item: Material, isMatching: Bool = false) -> CitationAssessment {
        let assessment = assess(item, isMatching: isMatching)
        guard item.approvedAsIs, !isMatching else { return assessment }
        return CitationAssessment(status: .approvedAsIs, reason: nil, summary: "Review complete on this Mac",
            detail: "Jungle kept the original metadata and paused automatic matching. The citation remains unverified.",
            nextAction: "", provenance: assessment.provenance, warnings: assessment.warnings,
            isExportable: assessment.isExportable, needsUserDecision: false, pendingCandidates: [])
    }

    static func assess(_ item: Material, isMatching: Bool = false) -> CitationAssessment {
        let m = item.metadata
        if m.workflow == .slides {
            return CitationAssessment(status: .notRequired, reason: nil, summary: "Not required for slides",
                detail: "Jungle keeps the title and speakers for slides.", nextAction: "", provenance: nil,
                warnings: [], isExportable: false, needsUserDecision: false, pendingCandidates: [])
        }
        if m.workflow == .analysis && m[.bibtex].isEmpty {
            return CitationAssessment(
                status: .notRequired,
                reason: nil,
                summary: "Not required · citation optional for analysis notes",
                detail: "Analysis notes require only a title, PDF and Obsidian note.",
                nextAction: "No citation action required.",
                provenance: nil,
                warnings: [],
                isExportable: false,
                needsUserDecision: false,
                pendingCandidates: []
            )
        }

        if isMatching {
            return CitationAssessment(
                status: .matching,
                reason: nil,
                summary: "Matching online bibliographic records…",
                detail: "Querying public providers and comparing candidates against local PDF evidence.",
                nextAction: "Wait for matching to finish or cancel in the progress bar.",
                provenance: nil,
                warnings: [],
                isExportable: !m[.bibtex].isEmpty && (try? key(in: m[.bibtex])) != nil,
                needsUserDecision: false,
                pendingCandidates: []
            )
        }

        let storedCandidates: [PendingMatchCandidate] = {
            guard let raw = m.providerEvidence?["Pending candidates JSON"],
                  let data = raw.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([PendingMatchCandidate].self, from: data) else { return [] }
            return decoded
        }()

        if !m[.bibtex].isEmpty {
            let parsed: ParsedEntry
            do {
                parsed = try parseEntry(m[.bibtex])
            } catch {
                return CitationAssessment(
                    status: .needsReview,
                    reason: "Invalid BibTeX",
                    summary: "Needs review · Invalid BibTeX syntax",
                    detail: error.localizedDescription,
                    nextAction: "Open Edit BibTeX to fix syntax, or use Find Reference Online to fetch a clean entry.",
                    provenance: m.origins["bibtex"]?.rawValue,
                    warnings: [error.localizedDescription],
                    isExportable: false,
                    needsUserDecision: true,
                    pendingCandidates: storedCandidates
                )
            }
            if !m[.citationKey].isEmpty && m[.citationKey] != parsed.key {
                let detail = "Saved citation key “\(m[.citationKey])” differs from entry key “\(parsed.key)”."
                return CitationAssessment(
                    status: .needsReview,
                    reason: "Citation key mismatch",
                    summary: "Needs review · citation key mismatch",
                    detail: detail,
                    nextAction: "Open Edit BibTeX to align the citation key with the entry.",
                    provenance: m.origins["bibtex"]?.rawValue,
                    warnings: [detail],
                    isExportable: false,
                    needsUserDecision: true,
                    pendingCandidates: storedCandidates
                )
            }
            if let conflict = identityConflict(parsed,metadata:m) {
                return CitationAssessment(status:.needsReview,reason:"Conflicting identifier",summary:"Needs review · different bibliographic identifier",
                                          detail:conflict,nextAction:"Compare the PDF with the saved reference and correct the conflicting field.",
                                          provenance:m.origins["bibtex"]?.rawValue,warnings:[conflict],isExportable:false,
                                          needsUserDecision:true,pendingCandidates:storedCandidates)
            }
            if m.pendingFields?.contains("bibtex") == true {
                return CitationAssessment(
                    status: .needsReview,
                    reason: "BibTeX awaiting confirmation",
                    summary: "Needs review · BibTeX awaiting confirmation",
                    detail: "Confirm the saved BibTeX entry before exporting.",
                    nextAction: "Open Edit BibTeX and save to confirm.",
                    provenance: m.origins["bibtex"]?.rawValue,
                    warnings: [],
                    isExportable: false,
                    needsUserDecision: true,
                    pendingCandidates: storedCandidates
                )
            }

            var warnings: [String] = []
            if let warn = fieldWarning(in: m[.bibtex]) { warnings.append(warn) }
            if !isCleanKey(parsed.key) { warnings.append("Citation key “\(parsed.key)” contains non-standard characters.") }

            let origin = m.origins["bibtex"]
            let isProvider: Bool = {
                switch origin {
                case .inspireCatalog, .crossrefCatalog, .dataCite, .arxivCatalog, .doiResolver, .openLibrary: return true
                default: return false
                }
            }()
            let provenance: String
            if isProvider {
                let base = m.providerEvidence?["Citation formatting"] == nil ? "Authoritative provider entry" : "Provider entry with reviewed formatting"
                provenance = base + " · " + (origin?.rawValue ?? "")
            } else if origin == .generated {
                provenance = "Locally generated entry"
            } else {
                provenance = "Saved BibTeX entry"
            }

            // Completeness check against parsed BibTeX + metadata
            let hasTitle = !(parsed.fields["title"] ?? "").isEmpty || !m[.title].isEmpty
            let hasCreator = !(parsed.fields["author"] ?? "").isEmpty || !(parsed.fields["editor"] ?? "").isEmpty || !(parsed.fields["collaboration"] ?? "").isEmpty || !m.authors.isEmpty || !m[.collaboration].isEmpty || !m[.editors].isEmpty
            let hasYear = !(parsed.fields["year"] ?? "").isEmpty || !m[.year].isEmpty
            var missingFields: [String] = []
            if !hasTitle { missingFields.append("title") }
            if !hasCreator { missingFields.append("author or collaboration") }
            if !hasYear { missingFields.append("year") }
            switch parsed.type.lowercased() {
            case "techreport" where m.kind == .publicNote:
                if (parsed.fields["institution"] ?? "").isEmpty && m[.institution].isEmpty { missingFields.append("institution") }
            case "article":
                let hasJournal = !(parsed.fields["journal"] ?? "").isEmpty || !m[.journal].isEmpty
                let hasEprint = !(parsed.fields["eprint"] ?? "").isEmpty || !m[.arxiv].isEmpty
                if !hasJournal && !hasEprint { missingFields.append("journal or eprint") }
            case "book":
                if (parsed.fields["publisher"] ?? "").isEmpty && m[.publisher].isEmpty { missingFields.append("publisher") }
            case "incollection", "inproceedings":
                if (parsed.fields["booktitle"] ?? "").isEmpty && m[.bookTitle].isEmpty { missingFields.append("booktitle") }
            case "phdthesis", "mastersthesis":
                if (parsed.fields["school"] ?? "").isEmpty && m[.institution].isEmpty { missingFields.append("school") }
            default: break
            }

            if !missingFields.isEmpty {
                return CitationAssessment(
                    status: .needsReview,
                    reason: "Incomplete metadata",
                    summary: provenance + " · incomplete citation",
                    detail: "Missing " + missingFields.joined(separator: ", ") + ".",
                    nextAction: "Use Find Reference Online to fetch complete metadata, or complete missing fields in Edit BibTeX.",
                    provenance: provenance,
                    warnings: warnings,
                    isExportable: true,
                    needsUserDecision: true,
                    pendingCandidates: storedCandidates
                )
            }

            if !warnings.isEmpty && !isCleanKey(parsed.key) {
                return CitationAssessment(
                    status: .needsReview,
                    reason: "Invalid BibTeX key",
                    summary: "Needs review · check citation key and LaTeX formatting",
                    detail: warnings.joined(separator: " "),
                    nextAction: "Open Edit BibTeX to clean the key or formatting.",
                    provenance: provenance,
                    warnings: warnings,
                    isExportable: true,
                    needsUserDecision: true,
                    pendingCandidates: storedCandidates
                )
            }

            let autoNote = m.providerEvidence?["Auto-match decision"]
            return CitationAssessment(
                status: .ready,
                reason: nil,
                summary: provenance,
                detail: autoNote ?? ("Verified entry ready to copy and export (" + parsed.key + ")."),
                nextAction: "Copy BibTeX or export to a .bib file.",
                provenance: provenance,
                warnings: warnings,
                isExportable: true,
                needsUserDecision: false,
                pendingCandidates: []
            )
        }

        // No saved BibTeX on a Reference material — check recorded automatic-matching / lookup state
        if let lastState = m.providerEvidence?["Last lookup status"] {
            let reason = m.providerEvidence?["Last lookup reason"] ?? lastState
            let detail = m.providerEvidence?["Last lookup detail"] ?? ""
            switch lastState {
            case CitationStatus.needsReview.rawValue, "Multiple matches":
                return CitationAssessment(
                    status: .needsReview,
                    reason: reason,
                    summary: "Needs review · " + reason,
                    detail: detail.isEmpty ? "Review the local PDF evidence alongside proposed candidates." : detail,
                    nextAction: storedCandidates.isEmpty
                        ? "Open Find Reference Online to locate or enter the citation."
                        : "Accept, choose an alternative, reject, or enter BibTeX manually.",
                    provenance: nil,
                    warnings: [],
                    isExportable: false,
                    needsUserDecision: true,
                    pendingCandidates: storedCandidates
                )
            case CitationStatus.lookupFailed.rawValue, "No provider record", "Network or provider failure":
                return CitationAssessment(
                    status: .lookupFailed,
                    reason: reason,
                    summary: "Lookup failed · " + reason,
                    detail: detail.isEmpty ? "No reliable online bibliographic record could be retrieved." : detail,
                    nextAction: "Retry automatic lookup, search manually in Find Reference Online, or enter BibTeX manually.",
                    provenance: nil,
                    warnings: [],
                    isExportable: false,
                    needsUserDecision: true,
                    pendingCandidates: []
                )
            default: break
            }
        }

        if m.publicLookupAllowed != true {
            return CitationAssessment(
                status: .notAuthorized,
                reason: "Public lookup not authorized",
                summary: "Public lookup not authorized",
                detail: "Confirm this material is public to enable automatic bibliographic matching, or enter BibTeX manually.",
                nextAction: "Authorize public lookup and auto-match, or open Find Reference Online.",
                provenance: nil,
                warnings: [],
                isExportable: false,
                needsUserDecision: false,
                pendingCandidates: []
            )
        }

        return CitationAssessment(
            status: .needsReview,
            reason: "Awaiting bibliographic match",
            summary: "Authorized · ready for automatic matching",
            detail: "Public lookup is authorized; run Auto-Match or Find Reference Online to retrieve metadata and BibTeX.",
            nextAction: "Run Auto-Match or open Find Reference Online.",
            provenance: nil,
            warnings: [],
            isExportable: false,
            needsUserDecision: false,
            pendingCandidates: []
        )
    }

    static func status(_ item: Material) -> String {
        assess(item).summary
    }

    private static func texValue(_ value: String) throws -> String {
        let greek: [Character: String] = [
            "α":"alpha","β":"beta","γ":"gamma","δ":"delta","ε":"epsilon","η":"eta","θ":"theta","κ":"kappa",
            "λ":"lambda","μ":"mu","ν":"nu","ξ":"xi","π":"pi","ρ":"rho","σ":"sigma","τ":"tau","φ":"phi",
            "χ":"chi","ψ":"psi","ω":"omega","Γ":"Gamma","Δ":"Delta","Θ":"Theta","Λ":"Lambda","Ξ":"Xi",
            "Π":"Pi","Σ":"Sigma","Φ":"Phi","Ψ":"Psi","Ω":"Omega",
            "→":"to","↔":"leftrightarrow","±":"pm","∓":"mp","×":"times","≤":"leq","≥":"geq",
            "≈":"approx","∼":"sim","≠":"neq","∞":"infty","·":"cdot","ℓ":"ell",
            "ℬ":"mathcal{B}","ℒ":"mathcal{L}","ℋ":"mathcal{H}","ℳ":"mathcal{M}","√":"surd"
        ]
        let textSymbols: [Character: String] = [
            "−":"-", "–":"--", "—":"---", "′":"'", "‘":"`", "’":"'", "“":"``", "”":"''"
        ]
        let up = Dictionary(uniqueKeysWithValues: zip(ScientificText.supers, "0123456789+-=()"))
        let down = Dictionary(uniqueKeysWithValues: zip(ScientificText.subs, "0123456789+-=()aehijklmnoprstuvx"))
        // Normalize combining overline (e.g. B̄ -> \bar{B}) before scalar loop
        var normalizedInput = ""
        for ch in value {
            if ch.unicodeScalars.count == 2, ch.unicodeScalars.last == "\u{0304}", let base = ch.unicodeScalars.first {
                normalizedInput += "\\ensuremath{\\bar{" + String(base) + "}}"
            } else {
                normalizedInput.append(ch)
            }
        }
        var escaped = false, math = false, depth = 0, result = ""
        var mathCloser: Character?
        var index = normalizedInput.startIndex
        func formula(_ text: String) -> String { math ? text : "\\ensuremath{" + text + "}" }
        while index < normalizedInput.endIndex {
            let c = normalizedInput[index]
            index = normalizedInput.index(after: index)
            if !escaped {
                if c == "\\", let delimiter = normalizedInput[index...].first, "()[]".contains(delimiter) {
                    if delimiter == "(" || delimiter == "[" {
                        guard !math else { throw LibraryError.message("Nested math delimiters in a bibliographic field.") }
                        math = true
                        mathCloser = delimiter == "(" ? ")" : "]"
                    } else {
                        guard delimiter == mathCloser else { throw LibraryError.message("Unbalanced math delimiters in a bibliographic field.") }
                        math = false
                        mathCloser = nil
                    }
                    result += "\\" + String(delimiter)
                    index = normalizedInput.index(after:index)
                    continue
                }
                if c == "√", let atom = normalizedInput[index...].first, atom.isLetter {
                    let end = normalizedInput.index(after:index)
                    if normalizedInput[end...].first?.isLetter != true {
                        let radicand = greek[atom].map { "\\" + $0 } ?? String(atom)
                        result += formula("\\sqrt{" + radicand + "}")
                        index = end
                        continue
                    }
                }
                if (c == "^" || c == "_"), !math, normalizedInput[index...].first == "{",
                   let close = normalizedInput[index...].firstIndex(of: "}") {
                    let content = normalizedInput[normalizedInput.index(after: index)..<close]
                    if !content.isEmpty && content.count <= 8 && content.allSatisfy({ $0.isLetter || $0.isNumber || "±∓+-".contains($0) }) {
                        result += formula(String(c) + "{" + content.map { greek[$0].map { "\\" + $0 } ?? String($0) }.joined() + "}")
                        index = normalizedInput.index(after: close)
                        continue
                    }
                }
                if let symbol = greek[c] {
                    let needsSeparator = math && normalizedInput[index...].first.map { $0.isASCII && $0.isLetter } == true && symbol.last?.isLetter == true
                    result += formula("\\" + symbol + (needsSeparator ? "{}" : ""))
                    continue
                }
                if let mapped = up[c] { result += formula("^{" + String(mapped) + "}"); continue }
                if let mapped = down[c] { result += formula("_{" + String(mapped) + "}"); continue }
                if let textRep = textSymbols[c] { result += math && c == "−" ? "-" : textRep; continue }
                if c == "{" { depth += 1 }
                if c == "}" { depth -= 1 }
                guard depth >= 0 else { throw LibraryError.message("Unbalanced braces in a bibliographic field.") }
                if c == "$" {
                    guard mathCloser == nil else { throw LibraryError.message("Mixed math delimiters in a bibliographic field.") }
                    math.toggle()
                }
                if !math && c == "^" { result += "\\textasciicircum{}"; continue }
                if !math && "&%#_".contains(c) { result.append("\\") }
            }
            result.append(c)
            escaped = c == "\\" && !escaped
        }
        guard !math else { throw LibraryError.message("Unbalanced math delimiters in a bibliographic field.") }
        guard depth == 0 && !escaped else { throw LibraryError.message("Unbalanced braces or trailing escape in a bibliographic field.") }
        return result
    }

    /// Strict export (preserves compatibility with existing tests; library/collection exports include all Reference workflow records).
    static func export(_ records: [Material], explicitSelection: Bool) throws -> String {
        let items = records.filter { $0.metadata.workflow != .slides && (explicitSelection || ($0.metadata.workflow == .reference && !$0.deleted)) }
        guard !items.isEmpty else { throw LibraryError.message("There are no eligible references to export.") }
        var keys = Set<String>()
        let sources: [String] = try items.map { item in
            do {
                let result = try entry(for: item)
                guard keys.insert(result.key.lowercased()).inserted else {
                    throw LibraryError.message("Duplicate citation key “\(result.key)”.")
                }
                return result.source
            } catch { throw LibraryError.message("\(item.displayTitle) — \(error.localizedDescription)") }
        }
        return sources.joined(separator: "\n\n") + "\n"
    }

    /// Resilient library/collection/selection export: exports all ready citations, resolves key collisions cleanly,
    /// and reports any skipped/incomplete records instead of aborting the whole export on one unreviewed paper.
    static func exportBatch(_ records: [Material], explicitSelection: Bool, resolveCollisions: Bool = true) throws -> BibTeXExportResult {
        let eligible = records.filter { $0.metadata.workflow != .slides && (explicitSelection || ($0.metadata.workflow == .reference && !$0.deleted)) }
        guard !eligible.isEmpty else { throw LibraryError.message("There are no eligible references to export.") }
        var usedKeys = Set<String>()
        var sources: [String] = []
        var skipped: [(item: Material, reason: String)] = []
        var renamed: [(original: String, resolved: String, title: String)] = []

        for item in eligible {
            // For library/collection exports, export saved BibTeX or explicitly confirmed references; skip unreviewed records cleanly.
            if !explicitSelection && item.metadata[.bibtex].isEmpty {
                let isConfirmed = item.verified && (item.metadata.pendingFields?.isEmpty ?? true)
                let a = assess(item)
                if !isConfirmed || a.status == .needsReview || a.status == .lookupFailed {
                    skipped.append((item, a.summary))
                    continue
                }
            }
            do {
                let result = try entry(for: item)
                var finalKey = result.key
                var finalSource = result.source
                if !usedKeys.insert(finalKey.lowercased()).inserted {
                    if resolveCollisions {
                        let resolved = uniqueKey(base: finalKey, avoiding: usedKeys)
                        finalSource = try preservingKey(resolved, in: finalSource)
                        usedKeys.insert(resolved.lowercased())
                        renamed.append((finalKey, resolved, item.displayTitle))
                        finalKey = resolved
                    } else {
                        throw LibraryError.message("Duplicate citation key “\(finalKey)”.")
                    }
                }
                sources.append(finalSource)
            } catch {
                if explicitSelection && eligible.count == 1 {
                    throw LibraryError.message("\(item.displayTitle) — \(error.localizedDescription)")
                }
                skipped.append((item, error.localizedDescription))
            }
        }
        guard !sources.isEmpty else {
            let reason = skipped.first.map { "\($0.item.displayTitle) — \($0.reason)" } ?? "No exportable BibTeX entries found."
            throw LibraryError.message("No ready citations to export. " + reason)
        }
        return BibTeXExportResult(bibtex: sources.joined(separator: "\n\n") + "\n", exportedCount: sources.count, skipped: skipped, renamedKeys: renamed)
    }

    private struct Parser {
        let input: [Character]
        let tolerateDuplicateFields: Bool
        var i = 0
        var entryStart = 0
        var entryType = ""
        var unescapedField: String?
        var undefinedMonthMacro: String?
        var valueRanges: [String: Range<Int>] = [:]
        var parsedFields: [String: String] = [:]
        var duplicateFields: [String] = []
        var duplicateFieldRanges: [Range<Int>] = []
        var close = 0
        var keyRange = 0..<0

        init(_ string: String, tolerateDuplicateFields: Bool = false) {
            self.input = Array(string)
            self.tolerateDuplicateFields = tolerateDuplicateFields
        }

        var current: Character? { i < input.count ? input[i] : nil }
        var invalid: LibraryError { .message("Invalid BibTeX near character \(i + 1). Check the entry type, key, field values and delimiters.") }

        mutating func space() {
            while let c = current {
                if c.isWhitespace { i += 1 }
                else if c == "%" { while let next = current, !next.isNewline { i += 1 } }
                else { break }
            }
        }
        mutating func take(_ c: Character) -> Bool {
            guard current == c else { return false }
            i += 1
            return true
        }
        mutating func token(_ allowed: (Character) -> Bool) -> String {
            let start = i
            while let c = current, allowed(c) { i += 1 }
            return String(input[start..<i])
        }

        mutating func skipIgnoredBlock() throws {
            space()
            let end: Character
            if take("{") { end = "}" } else if take("(") { end = ")" } else { throw invalid }
            var depth = 0
            while let c = current {
                i += 1
                if c == "\\" { if current != nil { i += 1 }; continue }
                if c == "{" || (end == ")" && c == "(") { depth += 1 }
                else if c == end {
                    if depth == 0 { return }
                    depth -= 1
                } else if c == "}" && depth > 0 {
                    depth -= 1
                }
            }
            throw invalid
        }

        mutating func parse() throws -> String {
            while true {
                space()
                entryStart = i
                guard take("@") else { throw invalid }
                let type = token { $0.isLetter }
                guard !type.isEmpty else { throw invalid }
                if ["comment", "string", "preamble"].contains(type.lowercased()) {
                    guard tolerateDuplicateFields else { throw invalid }
                    try skipIgnoredBlock()
                    continue
                }
                entryType = type.lowercased()
                break
            }
            space()
            let end: Character
            if take("{") { end = "}" } else if take("(") { end = ")" } else { throw invalid }
            space()
            let keyStart = i
            let key = token { !$0.isWhitespace && !",{}()#\"%=\\@".contains($0) }
            space()
            keyRange = keyStart..<(keyStart + key.count)
            guard !key.isEmpty, take(",") else { throw invalid }
            var fields = Set<String>()
            space()
            while current != end {
                let fieldStart = i
                let name = token { $0.isLetter || $0.isNumber || "_-:".contains($0) }.lowercased()
                guard name.first?.isLetter == true else { throw invalid }
                let isDuplicate = !fields.insert(name).inserted
                if isDuplicate && !tolerateDuplicateFields { throw invalid }
                space()
                guard take("=") else { throw invalid }
                space()
                let start = i
                repeat {
                    space()
                    let partStart = i
                    let isBare = try value()
                    let partStr = String(input[partStart..<i])
                    if name == "month" && isBare {
                        let low = partStr.lowercased()
                        let longMonths = ["january","february","march","april","may","june","july","august","september","october","november","december"]
                        if longMonths.contains(low) && low.count > 3 { undefinedMonthMacro = partStr }
                    }
                    space()
                } while take("#")
                var valEnd = i
                while valEnd > start && input[valEnd - 1].isWhitespace { valEnd -= 1 }
                let hasComma = take(",")
                space()
                if isDuplicate {
                    duplicateFields.append(name)
                    duplicateFieldRanges.append(fieldStart..<i)
                } else {
                    valueRanges[name] = start..<valEnd
                    let rawJoined = String(input[start..<valEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
                    parsedFields[name] = unwrapValue(rawJoined)
                    if ["title", "booktitle", "author", "publisher", "journal"].contains(name), unescapedField == nil {
                        checkLaTeXHazards(in: start..<valEnd, fieldName: name)
                    }
                }
                if !hasComma { break }
            }
            close = i
            guard !fields.isEmpty, take(end) else { throw invalid }
            space()
            guard current == nil else { throw invalid }
            return key
        }

        private mutating func checkLaTeXHazards(in range: Range<Int>, fieldName: String) {
            var math = false, escape = false, inString = false, braceDepth = 0
            for c in input[range] {
                if !escape {
                    if !inString && braceDepth == 0 {
                        if c == "{" { braceDepth = 1; continue }
                        if c == "\"" { inString = true; continue }
                        // Outside quotes/braces, # is valid BibTeX concatenation
                        continue
                    }
                    if inString && braceDepth == 0 && c == "\"" { inString = false; continue }
                    if c == "{" { braceDepth += 1; continue }
                    if c == "}" { braceDepth = max(0, braceDepth - 1); continue }
                    if c == "$" { math.toggle(); continue }
                    if !math && "&%#_".contains(c) { unescapedField = fieldName; return }
                }
                escape = c == "\\" && !escape
            }
            if math { unescapedField = fieldName }
        }

        private func unwrapValue(_ raw: String) -> String {
            var s = raw
            if (s.hasPrefix("{") && s.hasSuffix("}")) || (s.hasPrefix("\"") && s.hasSuffix("\"")) {
                s = String(s.dropFirst().dropLast())
            }
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        @discardableResult
        mutating func value() throws -> Bool {
            let quoted: Bool
            if take("{") { quoted = false }
            else if take("\"") { quoted = true }
            else {
                guard !token({ $0.isLetter || $0.isNumber || "_:-.".contains($0) }).isEmpty else { throw invalid }
                return true
            }
            var depth = 0
            while let c = current {
                i += 1
                if c == "\\" { if current != nil { i += 1 }; continue }
                if c == "{" { depth += 1 }
                if c == "}" {
                    if depth == 0 { if !quoted { return false }; throw invalid }
                    depth -= 1
                }
                if quoted && depth == 0 && c == "\"" { return false }
            }
            throw invalid
        }
    }
}

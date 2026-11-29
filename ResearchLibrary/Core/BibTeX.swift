import Foundation

enum BibTeX {
    /// Parse exactly one entry. Keep the source string itself intact for copying and export.
    static func key(in source: String) throws -> String {
        var parser = Parser(source)
        return try parser.parse()
    }

    static func fieldWarning(in source: String) -> String? {
        var parser = Parser(source)
        guard (try? parser.parse()) != nil, let field = parser.unescapedField else { return nil }
        return "Check LaTeX special characters in the " + field + " field before typesetting."
    }

    static func preservingKey(_ key: String, in source: String) throws -> String {
        var parser = Parser(source)
        _ = try parser.parse()
        var letters = parser.input
        letters.replaceSubrange(parser.keyRange,with:key)
        let changed = String(letters)
        guard try self.key(in:changed) == key else { throw LibraryError.message("Review the existing citation key in Edit BibTeX.") }
        return changed
    }

    // Provider responses sometimes spell out a bare month macro that classic BibTeX does not define.
    static func publisherBook(_ source: String, edition: String) throws -> (source: String, changes: [String]) {
        var parser = Parser(source)
        let key = try parser.parse()
        var chars = parser.input, changes: [String] = []
        if let number = Int(edition), number > 0, parser.valueRanges["edition"] == nil {
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: "en_US"); formatter.numberStyle = .ordinal
            let ordinal = formatter.string(from: NSNumber(value: number)) ?? String(number)
            let comma = chars[..<parser.close].last(where: { !$0.isWhitespace }) == "," ? "" : ","
            chars.insert(contentsOf: comma + " edition={" + ordinal + "}", at: parser.close)
            changes.append("Edition " + ordinal + " from the publisher’s Crossref deposit")
        }
        if let range = parser.valueRanges["month"] {
            let token = String(chars[range]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let names = ["january","february","march","april","may","june","july","august","september","october","november","december"]
            if token.count > 3, names.contains(token) {
                chars.replaceSubrange(range, with: token.prefix(3))
                changes.append("Standard BibTeX month macro " + String(token.prefix(3)))
            }
        }
        let result = String(chars)
        guard try self.key(in: result) == key else { throw LibraryError.message("The provider citation could not be verified.") }
        return (result, changes)
    }

    static func entry(for item: Material) throws -> (key: String, source: String) {
        let m = item.metadata
        func confirmed(_ field: Field) -> String {
            m.pendingFields?.contains(field.rawValue) == true ? "" : m[field]
        }
        let supplied = confirmed(.citationKey)
        if !m[.bibtex].isEmpty {
            guard !confirmed(.bibtex).isEmpty else { throw LibraryError.message("Review the supplied BibTeX entry before exporting it.") }
            let parsed = try key(in: m[.bibtex])
            guard supplied.isEmpty || supplied == parsed else { throw LibraryError.message("The citation key differs from the key in the supplied entry.") }
            return (parsed, m[.bibtex])
        }
        let citationKey = supplied.isEmpty ? "ref" + item.id.uuidString.replacingOccurrences(of: "-", with: "").lowercased() : supplied
        var fields: [(String, String)] = []
        func field(_ name: String, _ value: String) { if !value.isEmpty { fields.append((name, value)) } }
        if !confirmed(.title).isEmpty { field("title", "{" + confirmed(.title) + "}") }
        let authors = m.pendingFields?.contains("authors") == true ? [] : m.authors
        let collaboration = confirmed(.collaboration)
        field("author", authors.isEmpty && !collaboration.isEmpty ? "{" + collaboration + "}" : authors.joined(separator: " and "))
        for (name, key) in [("collaboration", Field.collaboration), ("year", .year), ("journal", .journal),
                            ("volume", .volume), ("number", .issue), ("pages", .pages), ("doi", .doi),
                            ("eprint", .arxiv), ("url", .website), ("reportnumber", .reportNumber),
                            ("editor", .editors), ("publisher", .publisher), ("edition", .edition), ("isbn", .isbn)] {
            field(name, confirmed(key))
        }
        if m.kind == .analysis && confirmed(.reportNumber).isEmpty { field("reportnumber", confirmed(.noteID)) }
        field(m.kind == .thesis ? "school" : "institution", confirmed(.institution))
        field("booktitle", confirmed(.bookTitle))
        if !confirmed(.arxiv).isEmpty { field("archivePrefix", "arXiv") }
        guard !fields.isEmpty else { throw LibraryError.message("Confirm at least one bibliographic field before generating BibTeX.") }
        let type: String
        switch (m.pendingFields?.contains("type") == true ? MaterialType.unclassified : m.kind) {
        case .journal: type = "article"
        case .book: type = "book"
        case .chapter: type = "incollection"
        case .thesis:
            let degree = confirmed(.degree).lowercased()
            if degree.contains("master") { type = "mastersthesis" }
            else if degree.contains("doct") || degree.contains("dottor") || degree.replacingOccurrences(of: ".", with: "").contains("phd") { type = "phdthesis" }
            else { type = "misc"; field("howpublished", "Thesis") }
        case .proceedings: type = "inproceedings"
        case .analysis, .report: type = "techreport"
        default: type = !confirmed(.journal).isEmpty ? "article" : "misc"
        }
        let body = try fields.map { "  \($0.0) = {\(try texValue($0.1))}" }.joined(separator: ",\n")
        let result = "@\(type){\(citationKey),\n\(body)\n}"
        guard try key(in: result) == citationKey else { throw LibraryError.message("Invalid citation key.") }
        return (citationKey, result)
    }

    static func status(_ item: Material) -> String {
        let m = item.metadata
        if !m[.bibtex].isEmpty {
            if (try? entry(for: item)) == nil { return "Incomplete citation · check entry and key" }
            switch m.origins["bibtex"] {
            case .inspireCatalog, .crossrefCatalog, .dataCite, .arxivCatalog, .doiResolver:
                let label = m.providerEvidence?["Citation formatting"] == nil ? "Authoritative provider entry" : "Provider entry with reviewed formatting"
                return label + " · " + (m.origins["bibtex"]?.rawValue ?? "")
            case .generated:
                let required: [Field]
                switch m.kind {
                case .journal: required = [.title, .year, .journal]
                case .book: required = [.title, .year, .publisher]
                case .chapter, .proceedings: required = [.title, .year, .bookTitle]
                case .thesis: required = [.title, .year, .degree, .institution]
                case .analysis, .report: required = [.title, .year, .institution]
                default: required = [.title]
                }
                let incomplete = required.contains { m[$0].isEmpty || m.pendingFields?.contains($0.rawValue) == true } ||
                    (m.authors.isEmpty && m[.collaboration].isEmpty && m[.editors].isEmpty)
                return incomplete ? "Locally generated entry · incomplete citation" : "Locally generated entry"
            default: return "Saved BibTeX entry"
            }
        }
        if m.workflow == .analysis { return "Not applicable · citation optional for analysis notes" }
        if PublicIdentifier(m) != nil { return "Ready to fetch from a public provider" }
        return "Incomplete citation · search by public title and authors or generate from confirmed fields"
    }

    private static func texValue(_ value: String) throws -> String {
        let greek: [Character: String] = ["α":"alpha","β":"beta","γ":"gamma","δ":"delta","ε":"epsilon","η":"eta","θ":"theta","κ":"kappa","λ":"lambda","μ":"mu","ν":"nu","ξ":"xi","π":"pi","ρ":"rho","σ":"sigma","τ":"tau","φ":"phi","χ":"chi","ψ":"psi","ω":"omega","Γ":"Gamma","Δ":"Delta","Θ":"Theta","Λ":"Lambda","Ξ":"Xi","Π":"Pi","Σ":"Sigma","Φ":"Phi","Ψ":"Psi","Ω":"Omega","→":"to","↔":"leftrightarrow","±":"pm","∓":"mp","×":"times","≤":"leq","≥":"geq"]
        let up = Dictionary(uniqueKeysWithValues: zip(ScientificText.supers, "0123456789+-=()"))
        let down = Dictionary(uniqueKeysWithValues: zip(ScientificText.subs, "0123456789+-=()aehijklmnoprstuvx"))
        var escaped = false, math = false, depth = 0, result = ""
        var index = value.startIndex
        func formula(_ text: String) -> String { math ? text : "\\ensuremath{" + text + "}" }
        while index < value.endIndex {
            let c = value[index]
            index = value.index(after: index)
            if !escaped {
                if (c == "^" || c == "_"), !math, value[index...].first == "{",
                   let close = value[index...].firstIndex(of: "}") {
                    let content = value[value.index(after: index)..<close]
                    if !content.isEmpty && content.count <= 8 && content.allSatisfy({ $0.isLetter || $0.isNumber || "±∓+-".contains($0) }) {
                        result += formula(String(c) + "{" + content.map { greek[$0].map { "\\" + $0 } ?? String($0) }.joined() + "}")
                        index = value.index(after: close)
                        continue
                    }
                }
                if let symbol = greek[c] { result += formula("\\" + symbol); continue }
                if let mapped = up[c] { result += formula("^{" + String(mapped) + "}"); continue }
                if let mapped = down[c] { result += formula("_{" + String(mapped) + "}"); continue }
                if c == "{" { depth += 1 }
                if c == "}" { depth -= 1 }
                guard depth >= 0 else { throw LibraryError.message("Unbalanced braces in a bibliographic field.") }
                if c == "$" { math.toggle() }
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

    static func export(_ records: [Material], explicitSelection: Bool) throws -> String {
        let items = records.filter { explicitSelection || $0.metadata.category == .publications }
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

    private struct Parser {
        let input: [Character]
        var i = 0
        var unescapedField: String?
        var valueRanges: [String: Range<Int>] = [:]
        var close = 0
        var keyRange = 0..<0
        init(_ string: String) { input = Array(string) }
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
        mutating func parse() throws -> String {
            space()
            guard take("@") else { throw invalid }
            let type = token { $0.isLetter }
            guard !type.isEmpty, !["comment","string","preamble"].contains(type.lowercased()) else { throw invalid }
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
                let name = token { $0.isLetter || $0.isNumber || "_-:".contains($0) }.lowercased()
                guard name.first?.isLetter == true, fields.insert(name).inserted else { throw invalid }
                space()
                guard take("=") else { throw invalid }
                let start = i
                repeat { space(); try value(); space() } while take("#")
                valueRanges[name] = start..<i
                if ["title", "booktitle", "author", "publisher", "journal"].contains(name), unescapedField == nil {
                    var math = false, escape = false
                    for c in input[start..<i] {
                        if !escape && c == "$" { math.toggle() }
                        if !math && !escape && "&%#".contains(c) { unescapedField = name; break }
                        escape = c == "\\" && !escape
                    }
                    if math { unescapedField = name }
                }
                if !take(",") { break }
                space()
            }
            close = i
            guard !fields.isEmpty, take(end) else { throw invalid }
            space()
            guard current == nil else { throw invalid }
            return key
        }
        mutating func value() throws {
            let quoted: Bool
            if take("{") { quoted = false }
            else if take("\"") { quoted = true }
            else {
                guard !token({ $0.isLetter || $0.isNumber || "_:-.".contains($0) }).isEmpty else { throw invalid }
                return
            }
            var depth = 0
            while let c = current {
                i += 1
                if c == "\\" { if current != nil { i += 1 }; continue }
                if c == "{" { depth += 1 }
                if c == "}" {
                    if depth == 0 { if !quoted { return }; throw invalid }
                    depth -= 1
                }
                if quoted && depth == 0 && c == "\"" { return }
            }
            throw invalid
        }
    }
}

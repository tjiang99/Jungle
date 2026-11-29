import Foundation

enum BibTeX {
    /// Parse exactly one entry. Keep the source string itself intact for copying and export.
    static func key(in source: String) throws -> String {
        var parser = Parser(source)
        return try parser.parse()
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
        field("title", confirmed(.title))
        let authors = m.pendingFields?.contains("authors") == true ? [] : m.authors
        field("author", authors.joined(separator: " and "))
        for (name, key) in [("collaboration", Field.collaboration), ("year", .year), ("journal", .journal),
                            ("volume", .volume), ("number", .issue), ("pages", .pages), ("doi", .doi),
                            ("eprint", .arxiv), ("url", .website), ("reportnumber", .noteID), ("school", .institution),
                            ("editor", .editors), ("publisher", .publisher), ("edition", .edition), ("isbn", .isbn)] {
            field(name, confirmed(key))
        }
        if !confirmed(.arxiv).isEmpty { field("archivePrefix", "arXiv") }
        guard !fields.isEmpty else { throw LibraryError.message("Confirm at least one bibliographic field before generating BibTeX.") }
        let article = !authors.isEmpty && [Field.title, .journal, .year].allSatisfy { !confirmed($0).isEmpty }
        let body = try fields.map { "  \($0.0) = {\(try texValue($0.1))}" }.joined(separator: ",\n")
        let result = "@\(article ? "article" : "misc"){\(citationKey),\n\(body)\n}"
        guard try key(in: result) == citationKey else { throw LibraryError.message("Invalid citation key.") }
        return (citationKey, result)
    }

    private static func texValue(_ value: String) throws -> String {
        var escaped = false
        var math = false
        var depth = 0
        var result = ""
        for c in value {
            if !escaped {
                if c == "{" { depth += 1 }
                if c == "}" { depth -= 1 }
                guard depth >= 0 else { throw LibraryError.message("Unbalanced braces in a bibliographic field.") }
                if c == "$" { math.toggle() }
                if !math && "&%#_".contains(c) { result.append("\\") }
            }
            result.append(c)
            escaped = c == "\\" && !escaped
        }
        guard depth == 0 else { throw LibraryError.message("Unbalanced braces in a bibliographic field.") }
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
            let key = token { !$0.isWhitespace && !",{}()#\"%=\\@".contains($0) }
            space()
            guard !key.isEmpty, take(",") else { throw invalid }
            var fields = Set<String>()
            space()
            while current != end {
                let name = token { $0.isLetter || $0.isNumber || "_-:".contains($0) }.lowercased()
                guard name.first?.isLetter == true, fields.insert(name).inserted else { throw invalid }
                space()
                guard take("=") else { throw invalid }
                repeat { space(); try value(); space() } while take("#")
                if !take(",") { break }
                space()
            }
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

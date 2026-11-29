import AppKit
import PDFKit

/// Works only on local front matter. Displayed text and proposed values remain separate.
enum FrontPageMetadata {
    static func apply(to data: inout Metadata, page: PDFPage?, lines: [String], pages: [String]) {
        func capture(_ pattern: String) -> String? {
            PDFExtraction.uniqueCapture(pattern, in: lines)
        }
        func propose(_ key: Field, _ value: String?, _ origin: Origin = .header) {
            guard let value, !value.isEmpty else { return }
            data[key] = value
            data.origins[key.rawValue] = origin
        }

        let embedded = data[.title]
        if data.origins["title"] == .embedded && (isHeader(embedded) || embedded.lowercased().hasSuffix(".pdf")
            || embedded.lowercased().hasSuffix(".docx") || ["untitled", "microsoft word", "powerpoint presentation", "slides"].contains(embedded.lowercased())) {
            data[.title] = ""
            data.origins.removeValue(forKey: "title")
        }
        if let labelled = capture(#"^(?:document\s+)?title\s*:\s*(.+)$"#), !isHeader(labelled) {
            propose(.title, labelled)
        } else if data.origins["title"] != .embedded {
            if let page, let title = layoutTitle(page, lines: lines) {
                propose(.title, title, .layout)
            } else if data[.title].isEmpty || isHeader(data[.title]) {
                data[.title] = ""
                data.origins.removeValue(forKey: "title")
                propose(.title, lines.first { !isHeader($0) && (8...240).contains($0.count) && $0.contains(where: \.isLetter) }, .candidate)
            }
        }
        let collaboration = capture(#"^collaboration\s*:\s*(.+)$"#)
            ?? capture(#"^(?:the\s+)?([\p{L}][\p{L}\d-]*(?:\s+[\p{L}\d-]+){0,2}\s+collaboration)(?:\s*:.*)?$"#)
        propose(.collaboration, collaboration)
        if let collaboration, data.authors.isEmpty,
           let start = lines.firstIndex(where: { $0.localizedCaseInsensitiveContains(collaboration + ":") }),
           let colon = lines[start].firstIndex(of: ":") {
            let tail = lines.dropFirst(start + 1).prefix { line in
                let normalized = line.precomposedStringWithCompatibilityMapping.lowercased()
                return !normalized.contains("affiliations") && !normalized.hasPrefix("arxiv:") && !normalized.hasPrefix("abstract")
            }
            let text = ([String(lines[start][lines[start].index(after: colon)...])] + tail).joined(separator: "\n")
            if text.count > 30 { propose(.contributorText, String(text.prefix(12000)), .header) }
        }
        if data.authors.isEmpty, let titleEnd = lines.lastIndex(where: { data[.title].hasSuffix($0) }) {
            let following = Array(lines.dropFirst(titleEnd + 1))
            if let author = following.first, following.count > 1,
               author.range(of: #"^(?:[\p{Lu}][\p{L}'’.-]*\s+){1,4}[\p{Lu}][\p{L}'’-]+$"#, options: .regularExpression) != nil,
               isAffiliation(following[1]), !isAffiliation(author) {
                data.authors = [author]
                data.origins["authors"] = .layout
                propose(.affiliation, following.dropFirst().prefix(while: isAffiliation).joined(separator: "\n"), .layout)
            }
        }
        if !data[.arxiv].isEmpty {
            propose(.arxivSubmitted, capture(#"^arxiv\s*:\s*\S+\s+(?:\[[^\]]+\]\s+)?(\d{1,2}\s+[a-z]{3,9}\s+\d{4})$"#))
        }
        propose(.journal, capture(#"^(?:accepted by|journal)\s*:\s*(.+)$"#))
        propose(.publicationReference, capture(#"^(?:journal ref(?:erence)?|publication ref(?:erence)?)\s*:\s*(.+)$"#))
        propose(.noteID, capture(#"^(?:(?:analysis note|note|document)(?:\s+ID)?\s*:\s*)?(LHCb-(?:ANA|INT)-\d{4}-\d{2,5})(?:[\s,;/]+.*|-v\d+(?:\.\d+)*)?$"#))
        propose(.revisionLabel, capture(#"^(?:revision|version)\s*[: ]\s*(\S.{0,35})$"#)
                ?? capture(#"^LHCb-(?:ANA|INT)-\d{4}-\d{2,5}[\s,;/-]+(?:rev(?:ision)?\.?\s*|version\s*)?(v?\d+(?:\.\d+)*)$"#))
        propose(.documentDate, capture(#"^(?:document date|date|revised)\s*:\s*(\d{4}-\d{2}-\d{2}|\d{1,2}\s+[A-Za-z]+\s+\d{4})$"#))
        propose(.year, capture(#"^(?:publication year|published|year)\s*:\s*((?:18|19|20)\d{2})(?:-\d{2}-\d{2})?$"#))
        if let date = capture(#"^(?:published|publication date)\s*:\s*(\d{4}-\d{2}-\d{2}|\d{1,2}\s+[a-z]{3,9}\s+\d{4})$"#) {
            propose(.publicationDate, date)
            if data[.year].isEmpty {
                propose(.year, PDFExtraction.uniqueCapture(#"^(?:.*\s)?((?:18|19|20)\d{2})(?:-\d{2}-\d{2})?$"#, in: [date]))
            }
        }
        let site = capture(#"^(?:document (?:URL|website)|original (?:URL|website)|record URL)\s*:\s*(https?://\S+)$"#)
            ?? capture(#"^(https?://(?:cds\.cern\.ch/record/\d+|arxiv\.org/abs/[\w./-]+|doi\.org/\S+))/?$"#)
        if let site, let url = URL(string: site), url.host != nil { propose(.website, site) }

        if data[.website].isEmpty && data[.noteID].isEmpty {
            if !data[.arxiv].isEmpty { propose(.website, "https://arxiv.org/abs/" + data[.arxiv], .identifierLink) }
            else if !data[.doi].isEmpty { propose(.website, "https://doi.org/" + data[.doi], .identifierLink) }
        }

        let types: [(String, String)] = [
            ("Analysis note", #"(?:LHCb\s+)?analysis note"#), ("Internal note", #"internal note"#),
            ("Thesis", #"(?:(?:Ph\.?D\.?|doctoral|master'?s?)\s+)?thesis"#),
            ("Presentation", #"(?:conference\s+)?presentation"#), ("Technical report", #"technical report"#),
            ("Book chapter", #"book chapter"#), ("Lecture note", #"lecture notes?"#),
            ("Conference proceeding", #"conference (?:contribution|proceedings?|paper)"#), ("Book", #"book"#), ("Journal article", #"journal article"#), ("Preprint", #"preprint"#)
        ]
        if !data[.noteID].isEmpty { propose(.type, "Analysis note") }
        else if let match = types.first(where: { capture("^(?:(?:document|material) type\\s*:\\s*)?(" + $0.1 + ")$") != nil }) {
            propose(.type, match.0)
        }
        if data[.type].isEmpty {
            let body = pages.prefix(2).joined(separator: "\n")
            if body.range(of: #"\b(?:in these lectures|these lecture notes|lectures delivered at)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
                propose(.type, "Lecture note", .candidate)
            } else if !data[.journal].isEmpty { propose(.type, "Journal article", .candidate) }
            else if !data[.arxiv].isEmpty { propose(.type, "Preprint", .candidate) }
        }
        if !data[.type].isEmpty || !data[.doi].isEmpty || !data[.arxiv].isEmpty { propose(.category, data.category.rawValue) }
        if let section = overview(pages) { propose(.abstract, section.1, section.0) }
    }

    private static func isAffiliation(_ line: String) -> Bool {
        line.range(of: #"\b(depart(?:ment|amento)|university|universit[éà]|institute|institut|laborator[yie]|faculty|school of)\b"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isHeader(_ line: String) -> Bool {
        if line.range(of: #"^(?:©|copyright|.* manuscript no\.|(?:physics letters [ab]|physical review (?:letters|[a-e])|journal of high energy physics|astronomy (?:&|and) astrophysics)$|(?:department|faculty|university|institute) of |(?:the )?[\w -]+ collaboration$|(?:ph\.?d\.?|doctoral|master.?s) thesis$)"#, options: [.regularExpression,.caseInsensitive]) != nil { return true }
        return line.range(of: #"^(?:LHCb-(?:ANA|PUB|INT)|(?:(?:LHCb\s+)?analysis note|internal note|technical report|preprint|thesis|book(?: chapter)?|presentation|lecture notes?|conference proceedings?|journal article|journal|abstract|title page)$|(?:authors?|by|doi|arxiv|https?|version|revision|abstract|collaboration|date|year|published|document|material type|publication year|original url)\b|the LHCb collaboration$|\d+(?:[./-]\d+)*\s*$)"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func layoutTitle(_ page: PDFPage, lines: [String]) -> String? {
        guard let selection = page.selection(for: page.bounds(for: .cropBox)) else { return nil }
        let candidates: [(String, CGFloat)] = selection.selectionsByLine().prefix(40).compactMap { line in
            guard let text = line.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  lines.contains(text), let attributed = line.attributedString, attributed.length > 0,
                  let font = attributed.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else { return nil }
            return (text, font.pointSize)
        }
        let sizes = candidates.map(\.1).sorted()
        guard sizes.count >= 2 else { return nil }
        let median = sizes[(sizes.count - 1) / 2]
        let prominent = candidates.filter { !isHeader($0.0) && (8...240).contains($0.0.count) && $0.1 >= median * 1.18 }
        guard let largest = prominent.max(by: { $0.1 < $1.1 }),
              let start = candidates.firstIndex(where: { $0.0 == largest.0 }) else { return nil }
        let title = candidates[start...].prefix(3).prefix {
            abs($0.1 - largest.1) < 0.15 && !isHeader($0.0) && !$0.0.localizedCaseInsensitiveContains("collaboration")
        }.map(\.0).joined(separator: " ")
        return title.isEmpty ? nil : title
    }

    private static func overview(_ pages: [String]) -> (Origin, String)? {
        let heading = #"^(?:(?:\d+\.?|[IVX]+\.)\s+)?(abstract|summary|overview|introduction)(?:\s*[:.—–-]\s*(.*))?$"#
        guard let regex = try? NSRegularExpression(pattern: heading, options: .caseInsensitive) else { return nil }
        var origin: Origin?
        var body: [String] = []
        for raw in pages.joined(separator: "\n").components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.range(of: #"^(?:(?:\d+\.?|[IVX]+\.)\s+)?(?:references|bibliography|works cited|literature cited)\b|^\[\d+\]"#, options: [.regularExpression, .caseInsensitive]) != nil { break }
            if let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)), let range = Range(match.range(at: 1), in: line) {
                if origin != nil { break }
                switch line[range].lowercased() {
                case "abstract": origin = .abstractSection
                case "summary": origin = .summarySection
                default: origin = .overviewSection
                }
                if let rest = Range(match.range(at: 2), in: line), !line[rest].isEmpty { body.append(String(line[rest])) }
            } else if origin != nil {
                let sectionNumber = line.range(of: #"^\d{1,2}(?:\.\d{1,2})*[.)]?\s+\p{Lu}"#, options: .regularExpression) != nil
                if sectionNumber || line.range(of: #"^(?:key\s?words?\b|contents$|methods?$|results?$|acknowledg|conclusions?$)"#, options: [.regularExpression, .caseInsensitive]) != nil { break }
                body.append(line)
                if body.count >= 60 { break }
            }
        }
        guard let origin, !body.isEmpty else { return nil }
        return (origin, String(body.joined(separator: "\n").prefix(4000)))
    }
}

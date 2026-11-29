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

        if data.origins["title"] != .embedded {
            if let title = capture(#"^(?:document\s+)?title\s*:\s*(.+)$"#) {
                propose(.title, title)
            } else if let page, let title = layoutTitle(page, lines: lines) {
                propose(.title, title, .layout)
            } else if isHeader(data[.title]) {
                data[.title] = ""
                data.origins.removeValue(forKey: "title")
                propose(.title, lines.first { !isHeader($0) && (8...240).contains($0.count) && $0.contains(where: \.isLetter) }, .candidate)
            }
        }
        propose(.collaboration, capture(#"^collaboration\s*:\s*(.+)$"#) ?? capture(#"^(?:the\s+)?(LHCb collaboration)$"#))
        propose(.noteID, capture(#"^(?:(?:analysis note|note|document)(?:\s+ID)?\s*:\s*)?(LHCb-ANA-\d{4}-\d{2,5})(?:\s+.*)?$"#))
        propose(.revisionLabel, capture(#"^(?:revision|version)\s*[: ]\s*(\S.{0,35})$"#)
                ?? capture(#"^LHCb-ANA-\d{4}-\d{2,5}\s+(v\d+(?:\.\d+)*)$"#))
        propose(.documentDate, capture(#"^(?:document date|date|revised)\s*:\s*(\d{4}-\d{2}-\d{2}|\d{1,2}\s+[A-Za-z]+\s+\d{4})$"#))
        propose(.year, capture(#"^(?:publication year|published|year)\s*:\s*((?:18|19|20)\d{2})(?:-\d{2}-\d{2})?$"#))
        let site = capture(#"^(?:document (?:URL|website)|original (?:URL|website)|record URL)\s*:\s*(https?://\S+)$"#)
            ?? capture(#"^(https?://(?:cds\.cern\.ch/record/\d+|arxiv\.org/abs/[\w./-]+|doi\.org/\S+))/?$"#)
        if let site, let url = URL(string: site), url.host != nil { propose(.website, site) }

        let types: [(String, String)] = [
            ("Analysis note", #"(?:LHCb\s+)?analysis note"#), ("Internal note", #"internal note"#),
            ("Thesis", #"(?:(?:Ph\.?D\.?|doctoral|master'?s?)\s+)?thesis"#),
            ("Conference presentation", #"(?:conference\s+)?presentation"#), ("Technical report", #"technical report"#),
            ("Book", #"book"#), ("Journal article", #"journal article"#), ("Preprint", #"preprint"#)
        ]
        if !data[.noteID].isEmpty { propose(.type, "Analysis note") }
        else if let match = types.first(where: { capture("^(?:(?:document|material) type\\s*:\\s*)?(" + $0.1 + ")$") != nil }) {
            propose(.type, match.0)
        }
        if !data[.type].isEmpty || !data[.doi].isEmpty || !data[.arxiv].isEmpty { propose(.category, data.category.rawValue) }
        if let section = overview(pages) { propose(.abstract, section.1, section.0) }
    }

    private static func isHeader(_ line: String) -> Bool {
        line.range(of: #"^(?:LHCb-(?:ANA|PUB|INT)|(?:(?:LHCb\s+)?analysis note|internal note|technical report|preprint|thesis|book|presentation)$|(?:authors?|by|doi|arxiv|https?|version|revision|abstract|collaboration|date|year|published|document|material type|publication year|original url)\b|the LHCb collaboration$|\d)"#, options: [.regularExpression, .caseInsensitive]) != nil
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
        return candidates.filter { !isHeader($0.0) && (8...240).contains($0.0.count) && $0.1 >= median * 1.18 }
            .max(by: { $0.1 < $1.1 })?.0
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
                if line.range(of: #"^(?:\d+(?:\.\d+)*[.)]?\s+\p{L}|keywords?\b|contents$|methods?$|results?$|acknowledg|conclusions?$)"#, options: [.regularExpression, .caseInsensitive]) != nil { break }
                body.append(line)
                if body.count >= 20 { break }
            }
        }
        guard let origin, !body.isEmpty else { return nil }
        return (origin, String(body.joined(separator: "\n").prefix(4000)))
    }
}

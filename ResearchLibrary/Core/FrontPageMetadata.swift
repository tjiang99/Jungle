import AppKit
import PDFKit

/// Works only on local front matter. Displayed text and proposed values remain separate.
enum FrontPageMetadata {
    static func apply(to data: inout Metadata, lines: [String], pages: [String]) {
        func capture(_ pattern: String) -> String? {
            PDFExtraction.uniqueCapture(pattern, in: lines)
        }
        func propose(_ key: Field, _ value: String?, _ origin: Origin = .header) {
            guard let value, !value.isEmpty else { return }
            data[key] = value
            data.origins[key.rawValue] = origin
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
        if data[.journal].isEmpty {
            let pageOneFooter = PDFExtraction.linesBeforeReferences(Array(pages.prefix(1))).suffix(10)
            let bannerPool = Array(lines.prefix(14)) + Array(pageOneFooter)
            if let banner = bannerPool.compactMap(parseJournalBanner).first {
                propose(.journal, banner.journal, .header)
                if data[.volume].isEmpty { propose(.volume, banner.volume, .header) }
                if data[.pages].isEmpty { propose(.pages, banner.pages, .header) }
                if data[.year].isEmpty { propose(.year, banner.year, .header) }
                if data[.publicationReference].isEmpty { propose(.publicationReference, banner.reference, .header) }
                if data[.publicationStatus].isEmpty { propose(.publicationStatus, "Published", .header) }
            }
        }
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
        let cdsLinks = Set(lines.compactMap { line in
            Metadata.cdsURL(line.replacingOccurrences(of: #"(?i)^(?:CDS(?: record)?(?: URL)?|record URL|document URL|original URL)\s*:\s*"#, with: "", options: .regularExpression))
        })
        if cdsLinks.count == 1 { propose(.cdsRecord, cdsLinks.first?.absoluteString) }
        let site = capture(#"^(?:document (?:URL|website)|original (?:URL|website)|record URL)\s*:\s*(https?://\S+)$"#)
            ?? capture(#"^(https?://(?:cds\.cern\.ch/record/\d+|arxiv\.org/abs/[\w./-]+|doi\.org/\S+))/?$"#)
        if let site, let url = URL(string: site), url.host != nil { propose(.website, site) }

        if data[.website].isEmpty, !data[.cdsRecord].isEmpty { propose(.website, data[.cdsRecord]) }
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

        }
        if !data[.type].isEmpty || !data[.doi].isEmpty || !data[.arxiv].isEmpty { propose(.category, data.category.rawValue) }
        if let section = overview(pages) { propose(.abstract, section.1, section.0) }
    }

    private static func isAffiliation(_ line: String) -> Bool {
        line.range(of: #"\b(depart(?:ment|amento)|university|universit[éà]|institute|institut|laborator[yie]|faculty|school of)\b"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    struct JournalBanner {
        let journal: String
        let volume: String
        let pages: String
        let year: String
        let reference: String
    }

    /// Recognizes published journal citation banners such as:
    /// "PHYSICAL REVIEW D 102, 112012 (2020)", "Phys. Rev. Lett. 115, 072001 (2015)",
    /// "Physics Letters B 810 (2020) 135800", "JHEP 06 (2016) 092", "Eur. Phys. J. C (2021) 81:450".
    static func parseJournalBanner(_ raw: String) -> JournalBanner? {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"(?i)^(?:published\s+in|appeared\s+in|reprinted\s+from)\s+"#, with: "", options: .regularExpression)
        guard (6...160).contains(line.count) else { return nil }
        let journalNames = #"(?:Physical\s+Review\s+(?:Letters|X|[A-E])|Phys\.?\s*Rev\.?\s*(?:Lett\.?|X|[A-E])|Rev\.?\s*Mod\.?\s*Phys\.?|Reviews?\s+of\s+Modern\s+Physics|Physics\s+Letters\s+[AB]|Phys\.?\s*Lett\.?\s*[AB]|Nuclear\s+Physics\s+[AB]|Nucl\.?\s*Phys\.?\s*[AB]|Journal\s+of\s+High\s+Energy\s+Physics|JHEP|European\s+Physical\s+Journal\s+[A-E]|Eur\.?\s*Phys\.?\s*J\.?\s*[A-E]|Chinese\s+Physics\s+C|Chin\.?\s*Phys\.?\s*C|JINST|Journal\s+of\s+Instrumentation|Class\.?\s*Quantum\s+Grav\.?|Comput\.?\s*Phys\.?\s*Commun\.?|PTEP|Prog\.?\s*Theor\.?\s*(?:Exp\.?\s*)?Phys\.?|Int\.?\s*J\.?\s*Mod\.?\s*Phys\.?\s*[A-E]|Mod\.?\s*Phys\.?\s*Lett\.?\s*[A-E]|Ann\.?\s*Rev\.?\s*Nucl\.?\s*Part\.?\s*Sci\.?|Astronomy\s+(?:&|and)\s+Astrophysics|Astron\.?\s*Astrophys\.?|Astrophys\.?\s*J\.?(?:\s*Lett\.?|\s*Suppl\.?)?|Nature\s+Physics|Nature\s+Communications|Nature\s+Astronomy|EPJ\s+Web\s+of\s+Conferences)"#

        // Pattern A: JOURNAL VOL, PAGE/ARTID (YEAR)  e.g. "PHYSICAL REVIEW D 102, 112012 (2020)"
        let patA = #"(?i)^("# + journalNames + #")\s*([A-Z]?\d{1,4})\s*,\s*([A-Z]?\d{1,7}(?:[-–]\d{1,7})?)\s*\(((?:19|20)\d{2})\)\s*$"#
        // Pattern B: JOURNAL VOL (YEAR) PAGE/ARTID  e.g. "Physics Letters B 810 (2020) 135800", "Phys. Rev. D102 (2020) 112012", "JHEP 06 (2016) 092"
        let patB = #"(?i)^("# + journalNames + #")\s*([A-Z]?\d{1,4})\s*\(((?:19|20)\d{2})\)\s*([A-Z]?\d{1,7}(?:[-–]\d{1,7})?)\s*$"#
        // Pattern C: JOURNAL (YEAR) VOL:PAGE  e.g. "Eur. Phys. J. C (2021) 81:450"
        let patC = #"(?i)^("# + journalNames + #")\s*\(((?:19|20)\d{2})\)\s*([A-Z]?\d{1,4})\s*[: ,]\s*([A-Z]?\d{1,7}(?:[-–]\d{1,7})?)\s*$"#
        // Pattern D: JOURNAL, VOL, PAGE (YEAR) or JOURNAL VOL (YEAR)
        let patD = #"(?i)^("# + journalNames + #")(?:\s*[,.]?\s*(?:Vol\.?\s*)?(\d{1,4}))?(?:\s*[,:]\s*(?:pp?\.?\s*)?([A-Z]?\d{1,7}(?:[-–]\d{1,7})?))?\s*\(((?:19|20)\d{2})\)\s*$"#

        func match(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let hit = re.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
            return (1..<hit.numberOfRanges).map { idx in
                Range(hit.range(at: idx), in: line).map { String(line[$0]) } ?? ""
            }
        }
        func formatJournal(_ raw: String) -> String {
            let trimmed = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if trimmed == trimmed.uppercased() && trimmed.count > 5 {
                let small: Set<String> = ["of", "and", "in", "for", "the"]
                return trimmed.lowercased().split(separator: " ").enumerated().map { idx, word in
                    let w = String(word)
                    if idx > 0 && small.contains(w) { return w }
                    if w.count == 1 { return w.uppercased() }
                    return w.prefix(1).uppercased() + w.dropFirst()
                }.joined(separator: " ")
            }
            return trimmed
        }

        if let g = match(patA) {
            return JournalBanner(journal: formatJournal(g[0]), volume: g[1], pages: g[2], year: g[3], reference: line)
        }
        if let g = match(patB) {
            return JournalBanner(journal: formatJournal(g[0]), volume: g[1], pages: g[3], year: g[2], reference: line)
        }
        if let g = match(patC) {
            return JournalBanner(journal: formatJournal(g[0]), volume: g[2], pages: g[3], year: g[1], reference: line)
        }
        if let g = match(patD), !g[3].isEmpty {
            return JournalBanner(journal: formatJournal(g[0]), volume: g[1], pages: g[2], year: g[3], reference: line)
        }
        return nil
    }

    static func isHeader(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if parseJournalBanner(trimmed) != nil { return true }
        if trimmed.range(of: #"^(?:©|copyright|.* manuscript no\.|(?:physics letters [ab]|physical review (?:letters|x|[a-e])|phys\.?\s*rev\.?\s*(?:lett\.?|x|[a-e])|journal of high energy physics|jhep|eur\.?\s*phys\.?\s*j\.?\s*[a-e]|european physical journal [a-e]|nucl\.?\s*phys\.?\s*[ab]|nuclear physics [ab]|chin\.?\s*phys\.?\s*c|jinst|astronomy (?:&|and) astrophysics|nature physics|rev\.?\s*mod\.?\s*phys\.?)(?:\s|$)|(?:department|faculty|university|institute) of |(?:the )?[\w -]+ collaboration$|(?:ph\.?d\.?|doctoral|master.?s) thesis$)"#, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        if trimmed.range(of: #"^(?:published\s+(?:for|by)\b|available\s+online\s+at\b|contents\s+lists\s+available\b|journal\s+homepage\s*:|\(?\s*received\s+\d|open\s+access$|regular\s+article\b|brief\s+report$|rapid\s+communications?$|letters?$|articles?$|communications?$|short\s+note$|erratum\b|corrigendum\b|pos\s*\([^)]+\))"#, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        return trimmed.range(of: #"^(?:LHCb-(?:ANA|PUB|INT)|(?:(?:LHCb\s+)?analysis note|internal note|technical report|preprint|thesis|book(?: chapter)?|presentation|lecture notes?|conference proceedings?|journal article|journal|abstract|title page)$|(?:authors?|by|doi|arxiv|https?|version|revision|abstract|collaboration|date|year|published|document|material type|publication year|original url)\b|the LHCb collaboration$|\d+(?:[./-]\d+)*\s*$)"#, options: [.regularExpression, .caseInsensitive]) != nil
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
                if origin == .abstractSection {
                    let isPublication = line.lowercased().hasPrefix("published in ") && parseJournalBanner(line) != nil
                    let isFooter = line.range(of: #"^(?:©\s*\d{4}\b|copyright\s*(?:©|\(c\))?\s*\d{4}\b|[†‡*]\s*full author list\b|pacs(?:\s+(?:numbers?|codes?))?\s*:)"#,
                                              options: [.regularExpression, .caseInsensitive]) != nil
                    if isPublication || isFooter { break }
                }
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

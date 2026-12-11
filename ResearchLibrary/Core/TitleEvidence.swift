import AppKit
import PDFKit
import Vision

struct TitleCandidate: Codable, Equatable, Identifiable {
    let text: String
    let page: Int?
    let origin: Origin
    let score: Int
    var id: String { text }
    var provenance: String {
        let name = origin == .layout ? "Page typography" : origin.rawValue
        return name + (page.map { " · page " + String($0) } ?? "")
    }
}

struct TitleEvidence {
    struct Line {
        let text: String
        let box: CGRect
        let size: CGFloat
        let bold: Bool
        let ocr: Bool
    }
    var candidates: [TitleCandidate] = []
    var openings: [[String]] = []
    var ocrText: [Int: String] = [:]
    var winner: TitleCandidate? { candidates.first.flatMap { $0.score >= 49 ? $0 : nil } }

    static let reportPattern = #"(?=[A-Za-z0-9]*[A-Z][A-Za-z0-9]*[A-Z])[A-Z][A-Za-z0-9]{1,11}(?:[- /][A-Z][A-Za-z0-9]{0,8})*[- /](?:[0-9]{2,5}[-/])*[0-9]{2,7}"#
    static let month = #"(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)"#
    static func headerDate(_ text: String) -> String? {
        let value = text.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"(?i)^(?:(?:date|revised)\s*:\s*)?((?:0?[1-9]|[12]\d|3[01])(?:st|nd|rd|th)?\s+"# + month + #"\.?[, ]+\s*(?:19|20)\d{2}|"# + month + #"\.?\s+\d{1,2}(?:st|nd|rd|th)?,?\s+(?:19|20)\d{2}|(?:19|20)\d{2}[-/]\d{1,2}[-/]\d{1,2})[.]?$"#
        return PDFExtraction.uniqueCapture(pattern, in: [value])?.replacingOccurrences(of: #"(?i)(\d)(?:st|nd|rd|th)\b"#, with: "$1", options: .regularExpression)
    }
    static func publicNoteNumber(_ line: String) -> String? {
        guard line.localizedCaseInsensitiveContains("LHCb"), line.localizedCaseInsensitiveContains("PUB") else { return nil }
        let normalized = line.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"[‐‑‒–—−]"#, with: "-", options: .regularExpression)
        guard let suffix = PDFExtraction.uniqueCapture(#"^(?:CERN-)?LHCb-PUB-([0-9]{4}-[0-9]{3})$"#, in: [normalized]) else { return nil }
        return "LHCb-PUB-" + suffix
    }

    static func internalID(_ line: String) -> String? {
        guard line.range(of:"LHC",options:.caseInsensitive) != nil else { return nil }
        let normalized = line.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"[\s‐‑‒–—−_/:\-]+"#, with: "-", options: .regularExpression)
            .uppercased()
        let pattern = #"^(?:NOTE-ID-|DOCUMENT-ID-)?LHC[B8]-(?:(ANA|INT)-)?((?:[12][9O0][0-9OX]{2})|(?:[789][0-9]))-([0-9OXY]{2,5})(?:-V[0-9.]+)?$"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let hit = expression.firstMatch(in: normalized, range: NSRange(normalized.startIndex..., in: normalized)) else { return nil }
        func part(_ index: Int) -> String? {
            Range(hit.range(at: index), in: normalized).map { String(normalized[$0]).replacingOccurrences(of: "O", with: "0") }
        }
        let kind = part(1)
        guard let year = part(2), let number = part(3),
              kind != nil || (Int(year) != nil && Int(number) != nil) else { return nil }
        return "LHCb" + (kind.map { "-" + $0 + "-" } ?? " ") + year + "-" + number
    }
    static func formulaLine(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (2...110).contains(t.count) && t.contains(where: \.isLetter)
            && matches(t, #"[→↔⇌±∓√ℬ⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻₀-₉]|\u0304|[α-ωΑ-Ω].*[+−-]|[\^_]\{[^{}]+\}|\$[^$]+\$|\b\d+(?:\.\d+)?\s*(?:TeV|GeV|MeV|keV)\b"#)
            && !matches(t, #"(?i)^(?:fig|table|eq|doi|arxiv|reference)\b"#)
    }
    static func rejected(_ value: String) -> Bool {
        let s = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (3...380).contains(s.count), s.filter(\.isLetter).count >= 3,
              !ScientificText.hasCorruptedGlyphs(s) else { return true }
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        if matches(folded, #"(?i)^(?:universit(?:y|e|a|at)\b|ecole (?:doctorale|superieure)|doctoral school|docteur\b|doctorat\b|th[èe]se$|present[ée]e? (?:par|pour)|pour obtenir|specialit[ée]\b|institut(?:e)? (?:de|des|of)\b|facult[ée] (?:de|des)\b|soutenue?\b)"#) { return true }
        if headerDate(s) != nil || internalID(s) != nil || FrontPageMetadata.isHeader(s) || matches(s, #"^(?:"# + reportPattern + #")$"#) { return true }
        return matches(s, #"(?i)^(?:untitled(?: document)?|title(?: of (?:the )?(?:paper|document))?|document(?: title)?|untitled presentation|slides|microsoft (?:word|powerpoint).{0,20}|contents|table of contents|front matter|copyright.*|(?:first|second|third|fourth|\d+(?:st|nd|rd|th)) edition|(?:19|20)\d{2}|[a-z]+ \d{4}|[a-z]+ \d+, \d{4}|(?:journal\s+)?(?:paper|manuscript|article|draft)\s+(?:final\s*)?(?:v\d+|draft)|draft[\s_-]*v?\d+)$|(?:\.(?:dvi|tex|pdf|docx?|pptx?|ps)$)|^(?:template\b|.*\b(?:paper|thesis|article|manuscript) template\b|10\.\d{4,9}/|[a-z.-]+/\d{7}|\d{4}\.\d{4,5}|ISBN\b|accepted by\b|submitted (?:to|for|in)\b|a (?:doctoral |master.s )?(?:thesis|dissertation) (?:submitted|presented)|in partial fulfi[l]+ment|(?:doctor|master|bachelor) of\b|research (?:note|report)$|(?:abstract|summary|overview|references|bibliography|keywords|figure|table|chapter \d+|introduction|edition)\s*(?:[:.]|$)|(?:prepared|written|edited|presented) by\b)|\b(?:university press|universit[yéà] (?:of|press)|department of|faculty of|institute of|laboratory for|organisation for nuclear research|accelerator cent(?:er|re)|collaboration:\s|degree of|all rights reserved)\b"#)
    }

    static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    static func inspect(_ doc: PDFDocument, embedded: String?, filename: String) throws -> Self {
        var result = Self()
        var ranked: [TitleCandidate] = []
        let attribute = embedded?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !rejected(attribute), attribute.caseInsensitiveCompare((filename as NSString).deletingPathExtension) != .orderedSame {
            let embeddedScore = ScientificText.isDegradedASCIIFormula(attribute) ? 45 : 61
            ranked.append(TitleCandidate(text: attribute, page: nil, origin: .embedded, score: embeddedScore))
        }
        var ocrPages = 0
        var longFrontMatter = false
        for index in 0..<min(doc.pageCount, 6) {
            try Task.checkCancellation()
            guard let page = doc.page(at: index) else { continue }
            let bounds = page.bounds(for: .cropBox)
            let raw = String((page.string ?? "").prefix(12000))
            let first = raw.components(separatedBy: .newlines).prefix(8).joined(separator: " ")
            if index > 0 && matches(first, #"(?i)^\s*(?:\d+\s+)?(?:references|bibliography|table of contents|introduction)\b"#) { break }
            var lines = textLines(page)
            let topCorrupted = lines.prefix(18).contains { ScientificText.hasCorruptedGlyphs($0.text) }
            let weakLayer = raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || lines.isEmpty ||
                raw.contains("\u{FFFD}") || topCorrupted ||
                raw.unicodeScalars.filter { $0.properties.generalCategory == .privateUse }.count > 2
            var pageRanks = rank(lines, bounds: bounds, page: index + 1, longForm: longFrontMatter || DocumentClassification.longForm(raw))
            if ocrPages < 3 && (weakLayer || pageRanks.isEmpty && hasArt(page) && index < 3),
               let recognized = try recognize(page) {
                ocrPages += 1
                if !recognized.isEmpty {
                    let read = recognized.map(\.text).joined(separator: "\n")
                    let extra = rank(recognized, bounds: bounds, page: index + 1, longForm: DocumentClassification.longForm(read) || longFrontMatter)
                    pageRanks += extra
                    if weakLayer || lines.isEmpty {
                        if topCorrupted && !lines.isEmpty {
                            let cleanPDF = lines.filter { !ScientificText.hasCorruptedGlyphs($0.text) }
                            lines = recognized + cleanPDF.filter { line in
                                !recognized.contains(where: { $0.text.caseInsensitiveCompare(line.text) == .orderedSame })
                            }
                        } else {
                            lines = recognized
                        }
                        result.ocrText[index] = read
                    }
                }
            }
            let evidence = lines.map(\.text)
            result.openings.append(evidence)
            longFrontMatter = longFrontMatter || DocumentClassification.longForm(evidence.joined(separator: "\n"))
            ranked += pageRanks
            // Once a conventional article front page is identified, body headings cannot compete.
            if !longFrontMatter && !pageRanks.isEmpty && (evidence.contains(where: { $0.lowercased().hasPrefix("abstract") }) ||
                pageRanks.contains(where: { $0.origin == .header || $0.score >= 72 })) { break }
            if longFrontMatter, pageRanks.contains(where: { $0.score >= 83 }), evidence.contains(where: { DocumentClassification.longForm($0) }) { break }
            if index >= 2 && !longFrontMatter && ranked.contains(where: { $0.score >= 49 }) { break }
        }
        let grouped = Dictionary(grouping: ranked, by: { $0.text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") })
        result.candidates = grouped.values.compactMap { group in
            guard let best = group.max(by: { $0.score < $1.score }) else { return nil }
            let bonus = Set(group.map(\.page)).count > 1 ? 10 : 0
            return TitleCandidate(text: best.text, page: best.page, origin: best.origin, score: best.score + bonus)
        }.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.page != rhs.page { return (lhs.page ?? 0) < (rhs.page ?? 0) }
            return lhs.text < rhs.text
        }.prefix(6).map { $0 }
        return result
    }

    static func person(_ s: String) -> Bool {
        !rejected(s) && matches(s, #"^(?:[\p{Lu}][\p{L}’'.-]*\s+){1,3}[\p{Lu}][\p{L}’'-]+$"#)
    }
    func byline(after title: TitleCandidate, book: Bool = false) -> [String] {
        guard let p = title.page, openings.indices.contains(p - 1) else { return [] }
        let lines = openings[p - 1]
        guard let i = lines.firstIndex(where: { title.text.hasSuffix($0) || $0.hasPrefix(title.text) }) else { return [] }
        if book {
            // Cover credits can follow an edition line, with the conjunction on a line of its own.
            let after = Array(lines.dropFirst(i + 1).prefix(6))
            let before = Array(lines.prefix(i).suffix(5))
            for credit in [after, before] {
                for (j, line) in credit.enumerated() {
                    var names = line.replacingOccurrences(of: #"(?i)\s+(?:and|&)\s+"#, with: "\n",
                                                          options: .regularExpression).components(separatedBy: "\n")
                    if line.trimmingCharacters(in: .whitespaces).lowercased() == "and" || line == "&" {
                        guard j > 0, j + 1 < credit.count else { continue }
                        names = [credit[j - 1], credit[j + 1]]
                    }
                    if names.count > 1, names.allSatisfy(Self.person) {
                        return names.map { name in
                            name == name.uppercased() ? name.capitalized(with: Locale(identifier: "en_US_POSIX")) : name
                        }
                    }
                }
            }
        }
        if let byline = lines.prefix(i).last {
            let names = byline.components(separatedBy: " and ")
            if names.count > 1 && names.allSatisfy(Self.person) { return names }
        }
        let tail = lines.dropFirst(i + 1)
        guard let line = tail.first else { return [] }
        let names = line.components(separatedBy: " and ")
        guard names.allSatisfy(Self.person) else { return [] }
        let context = tail.dropFirst().prefix(3).joined(separator: " ")
        return names.count > 1 || Self.matches(context, #"(?i)\b(universit|department|institute|cent[er]{2}|edition|faculty|laboratory|affiliation)"#) ? names : []
    }

    private static func textLines(_ page: PDFPage) -> [Line] {
        let box = page.bounds(for: .cropBox)
        let selections = page.selection(for: box)?.selectionsByLine() ?? []
        guard !selections.isEmpty else { return [] }
        let glyphMap = ScientificText.PageGlyphMap(page: page)

        struct RawFragment {
            let attributed: NSAttributedString
            let range: NSRange
            let rect: CGRect
            let size: CGFloat
            let bold: Bool
        }

        var fragments: [RawFragment] = []
        for selection in selections.prefix(72) {
            let rect = selection.bounds(for: page)
            guard rect.width > rect.height * 0.8 || (selection.string?.count ?? 0) <= 3,
                  let attr = selection.attributedString, attr.length > 0 else { continue }

            // Check whether PDFKit combined two vertically distinct lines (e.g. a header and the title below it)
            // using exact glyph geometry via PageGlyphMap rather than raw characterBounds indices.
            if selection.numberOfTextRanges(on: page) == 1 {
                let start = selection.range(at: 0, on: page).location
                var splitRuns: [(NSAttributedString, NSRange, CGRect, CGFloat, Bool)] = []
                var sawNonLetterRun = false
                attr.enumerateAttribute(.font, in: NSRange(location: 0, length: attr.length)) { value, span, _ in
                    guard let font = value as? NSFont else { return }
                    let subAttr = attr.attributedSubstring(from: span)
                    let text = subAttr.string
                    if text.filter(\.isLetter).count < 3 {
                        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { sawNonLetterRun = true }
                        return
                    }
                    let boxes = (span.location..<NSMaxRange(span)).compactMap { offset -> CGRect? in
                        glyphMap.glyphBox(atPageOffset: start + offset, lineRect: rect, fontSize: font.pointSize)
                    }
                    guard let first = boxes.first else { return }
                    let runBox = boxes.dropFirst().reduce(first) { $0.union($1) }
                    splitRuns.append((subAttr, NSRange(location: start + span.location, length: span.length), runBox, font.pointSize,
                                      font.fontDescriptor.symbolicTraits.contains(.bold)))
                }
                if !sawNonLetterRun, splitRuns.count >= 2,
                   zip(splitRuns, splitRuns.dropFirst()).allSatisfy({ abs($0.2.midY - $1.2.midY) > min($0.3, $1.3) * 0.65 }) {
                    for r in splitRuns {
                        fragments.append(RawFragment(attributed: r.0, range: r.1, rect: r.2, size: r.3, bold: r.4))
                    }
                    continue
                }
            }

            var sizes: [CGFloat: Int] = [:]
            var boldCount = 0
            attr.enumerateAttribute(.font, in: NSRange(location: 0, length: attr.length)) { value, range, _ in
                guard let font = value as? NSFont else { return }
                sizes[font.pointSize, default: 0] += range.length
                if font.fontDescriptor.symbolicTraits.contains(.bold) { boldCount += range.length }
            }
            let size = sizes.max { $0.value < $1.value }?.key ?? rect.height
            let range = selection.numberOfTextRanges(on: page) > 0 ? selection.range(at: 0, on: page) : NSRange(location: NSNotFound, length: 0)
            fragments.append(RawFragment(attributed: attr, range: range, rect: rect, size: size, bold: boldCount > attr.length / 2))
        }

        // Order top-to-bottom so baseline-aligned fragments (including stacked super/subscripts such as
        // "Λ0" + "b→ηc(1S)pK−" or "Measurements of X" + "0" + "s" + " in matter") merge into ONE visual
        // line BEFORE restoring scripts against a shared baseline.
        fragments.sort { lhs, rhs in
            if abs(lhs.rect.midY - rhs.rect.midY) > 1 { return lhs.rect.midY > rhs.rect.midY }
            return lhs.rect.minX < rhs.rect.minX
        }

        struct VisualLine {
            var fragments: [RawFragment]
            var box: CGRect
            var mainSize: CGFloat
            var boldChars: Int
            var totalChars: Int
        }

        var visualLines: [VisualLine] = []
        for frag in fragments {
            let trimmed = frag.attributed.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let matchIdx = visualLines.indices.first { idx in
                let group = visualLines[idx]
                let isSmallScript = frag.size < group.mainSize * 0.85 && trimmed.count <= 4
                let dy = abs(group.box.midY - frag.rect.midY)
                let yLimit = isSmallScript ? group.mainSize * 0.72 : max(group.mainSize, frag.size) * 0.42
                guard dy < yLimit else { return false }
                let horizGap = max(frag.rect.minX - group.box.maxX, group.box.minX - frag.rect.maxX)
                let xLimit = isSmallScript ? group.mainSize * 0.55 : max(group.mainSize, frag.size) * 1.15
                return horizGap < xLimit
            }
            if let idx = matchIdx {
                visualLines[idx].fragments.append(frag)
                if frag.size >= visualLines[idx].mainSize * 0.85 {
                    visualLines[idx].box = visualLines[idx].box.union(frag.rect)
                    visualLines[idx].mainSize = max(visualLines[idx].mainSize, frag.size)
                } else {
                    // Extend horizontal span without distorting the main line's vertical midY
                    let b = visualLines[idx].box
                    visualLines[idx].box = CGRect(x: min(b.minX, frag.rect.minX), y: b.minY,
                                                  width: max(b.maxX, frag.rect.maxX) - min(b.minX, frag.rect.minX), height: b.height)
                }
                if frag.bold { visualLines[idx].boldChars += frag.attributed.length }
                visualLines[idx].totalChars += frag.attributed.length
            } else {
                visualLines.append(VisualLine(fragments: [frag], box: frag.rect, mainSize: frag.size,
                                              boldChars: frag.bold ? frag.attributed.length : 0,
                                              totalChars: frag.attributed.length))
            }
        }

        // Order visual lines top-to-bottom, and left-to-right for side-by-side columns on the same baseline
        visualLines.sort { $0.box.midY > $1.box.midY }
        var start = 0
        while start < visualLines.count {
            let top = visualLines[start]
            var end = start + 1
            while end < visualLines.count, top.box.midY - visualLines[end].box.midY < min(top.mainSize, visualLines[end].mainSize) * 0.26 { end += 1 }
            visualLines[start..<end].sort { $0.box.minX < $1.box.minX }
            start = end
        }

        var result: [Line] = []
        for group in visualLines {
            let ordered = group.fragments.sorted { lhs, rhs in
                if abs(lhs.rect.minX - rhs.rect.minX) > 2.2 { return lhs.rect.minX < rhs.rect.minX }
                return lhs.range.location < rhs.range.location
            }
            var scriptFrags: [ScientificText.ScriptFragment] = []
            for (i, frag) in ordered.enumerated() {
                if i > 0 {
                    let prev = ordered[i - 1]
                    let gap = frag.rect.minX - prev.rect.maxX
                    let needsSpace = gap > group.mainSize * 0.18 &&
                        !(prev.attributed.string.last?.isWhitespace ?? false) &&
                        !(frag.attributed.string.first?.isWhitespace ?? false)
                    if needsSpace {
                        let spacer = NSAttributedString(string: " ", attributes: [.font: NSFont.systemFont(ofSize: group.mainSize)])
                        scriptFrags.append(ScientificText.ScriptFragment(attributed: spacer, range: NSRange(location: NSNotFound, length: 0), rect: .zero))
                    }
                }
                scriptFrags.append(ScientificText.ScriptFragment(attributed: frag.attributed, range: frag.range, rect: frag.rect))
            }
            var text = ScientificText.restoringScripts(fragments: scriptFrags, page: page, mainSize: group.mainSize, map: glyphMap)
            // Script restoration can turn an isolated footnote digit into its Unicode superscript.
            if let lastFrag = ordered.last,
               let mark = text.range(of: #"(?<=\p{Ll}\p{Ll})\s+[1-9¹²³⁴⁵⁶⁷⁸⁹]$"#, options: .regularExpression),
               lastFrag.attributed.length > 0,
               let font = lastFrag.attributed.attribute(.font, at: lastFrag.attributed.length - 1, effectiveRange: nil) as? NSFont,
               font.pointSize < group.mainSize * 0.9 {
                text.removeSubrange(mark)
            }
            text = ScientificText.normalizedSpacing(text).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            result.append(Line(text: text, box: group.box, size: group.mainSize, bold: group.boldChars > group.totalChars / 2, ocr: false))
        }
        return result
    }

    private static func rank(_ lines: [Line], bounds: CGRect, page: Int, longForm: Bool) -> [TitleCandidate] {
        let sizes = lines.map(\.size).sorted()
        guard !sizes.isEmpty else { return [] }
        let median = max(1, sizes[(sizes.count - 1) / 2])
        var ranked: [TitleCandidate] = []
        var plausible = 0
        for (i, line) in lines.prefix(26).enumerated() {
            let s = line.text
            if matches(s, #"(?i)^(?:\d+[.)]?\s+)?(?:abstract|references|bibliography|contents|table of contents|introduction|summary)\b"#) { break }
            let label = PDFExtraction.uniqueCapture(#"^(?:document\s+)?title\s*:\s*(.+)$"#, in: [s])
            guard !rejected(label ?? s), line.box.midY > bounds.minY + bounds.height * 0.18 else { continue }
            let ratio = line.size / median
            var score = 48 + min(24, Int((ratio - 1) * 32)) + (line.bold ? 11 : 0)
            score += max(-14, 8 - plausible * 5)
            // Dated internal covers place the identifier and date above the main title block.
            if page == 1, lines.prefix(i).suffix(6).contains(where: { internalID($0.text) != nil }),
               line.size >= median, s.split(whereSeparator: \.isWhitespace).count >= 3 { score += 9 }
            if page > 1 { score -= longForm ? 1 : 21 }
            if s.count > 165 || s.hasSuffix(",") { score -= 20 }
            if abs(line.box.midX - bounds.midX) < bounds.width * 0.13 { score += 5 }
            if Self.person(s) && i + 1 < lines.count && rejected(lines[i + 1].text) { score -= 8 }
            plausible += 1
            var text = label ?? s
            let prominent = ratio >= 1.12 || line.bold || (line.ocr && ratio >= 1.07)
            if prominent || label != nil {
                var previous = line
                for next in lines.dropFirst(i + 1).prefix(6) {
                    let gap = previous.box.midY - next.box.midY
                    guard gap > 0, gap < max(1, previous.size) * (formulaLine(next.text) ? 2.35 : 1.95),
                          abs(next.size - line.size) < max(0.6, line.size * (formulaLine(next.text) ? 0.32 : 0.13)), next.bold == line.bold || formulaLine(next.text),
                          abs(next.box.midX - line.box.midX) < bounds.width * 0.18 || abs(next.box.minX - line.box.minX) < 12,
                          (!rejected(next.text) || formulaLine(next.text)), !person(next.text) || next.bold || formulaLine(next.text),
                          !next.text.lowercased().contains(" and ") || !next.text.components(separatedBy: " and ").allSatisfy(person)
                    else { break }
                    text += " " + next.text
                    previous = next
                    score += 4
                }
            }
            let origin: Origin = line.ocr ? .ocr : label != nil ? .header : prominent ? .layout : .candidate
            if label != nil { score = 113 }
            if longForm && prominent {
                score += 8
                if line.size >= (sizes.last ?? line.size) * 0.96 { score += 7 }
                if text != (label ?? s) && text.split(whereSeparator: \.isWhitespace).count >= 5 { score += 8 }
            }
            if text.count < 7 && !prominent && label == nil { score -= 18 }
            if page > 1 && !longForm && label == nil && !prominent { continue }
            ranked.append(TitleCandidate(text: ScientificText.normalizedSpacing(text), page: page, origin: origin, score: score))
        }
        return ranked
    }

    private static func hasArt(_ page: PDFPage) -> Bool {
        guard let dictionary = page.pageRef?.dictionary else { return false }
        var resources: CGPDFDictionaryRef?, objects: CGPDFDictionaryRef?
        return CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources) && resources.map {
            CGPDFDictionaryGetDictionary($0, "XObject", &objects)
        } == true
    }
    // Empty pages do not consume one of the three Vision requests.
    private static func recognize(_ page: PDFPage) throws -> [Line]? {
        try Task.checkCancellation()
        let rect = page.bounds(for: .cropBox)
        guard rect.width > 0, rect.height > 0, let ref = page.pageRef else { return nil }
        let scale = 1600 / max(rect.width, rect.height)
        let w = max(1, Int(rect.width * scale)), h = max(1, Int(rect.height * scale))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let pixels = CGRect(x: 0, y: 0, width: w, height: h)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(pixels)
        context.concatenate(ref.getDrawingTransform(.cropBox, rect: pixels, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(ref)
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self),
              stride(from: 0, to: context.bytesPerRow * h, by: 11).contains(where: { pixels[$0] < 205 }),
              let image = context.makeImage() else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        do { try VNImageRequestHandler(cgImage: image).perform([request]) }
        catch { try Task.checkCancellation(); return [] }
        try Task.checkCancellation()
        return (request.results ?? []).prefix(75).compactMap { observation in
            guard let best = observation.topCandidates(1).first, best.confidence >= 0.5 else { return nil }
            let n = observation.boundingBox
            let box = CGRect(x: rect.minX + n.minX * rect.width, y: rect.minY + n.minY * rect.height,
                             width: n.width * rect.width, height: n.height * rect.height)
            return Line(text: best.string, box: box, size: box.height, bold: false, ocr: true)
        }.sorted { $0.box.midY > $1.box.midY }
    }
}

extension TitleEvidence {
    private static let speakerPrefix = #"(?i)^(?:presented by|given by|speakers?|presenters?|authors?|by)\b\s*[:–-]?\s*"#
    private static let slideDecoration = #"(?i)^(?:lhcb|cern|atlas|cms|slides?|outline|agenda|contents?|backup|introduction|thank you|untitled(?: presentation)?|microsoft powerpoint.*|powerpoint presentation|beamer(?: presentation)?)$|(?:https?://|@)|\b(?:universit\w*|institute|laboratory|faculty|department|school of|conference|workshop|seminar|meeting|indico|working group|collaboration|on behalf of|supervisors?|advisors?)\b|^(?:\d{1,2}\s+)?(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b.*\d{4}"#

    private static func speakerNames(_ raw: String) -> [String] {
        let line = raw.replacingOccurrences(of: speakerPrefix, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\s*[,–-]?\s*(?:on behalf of\b.*|for the \w+ collaboration.*)$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*(?:\([^)]*\)|\[[^\]]*\])"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i),\s*(?:cern|[^,]*university|university of .*)$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)^(?:dr|prof)\.?\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(\p{Lu}\.)(?=\p{Lu}\p{Ll})"#, with: "$1 ", options: .regularExpression)
            .replacingOccurrences(of: #"[0-9¹²³⁴⁵⁶⁷⁸⁹⁰*†‡]+(?=\s*(?:[,;&]|$))"#, with: "", options: .regularExpression)
        guard !matches(line, slideDecoration),
              !matches(line, #"(?i)\b(?:lhcb|cern|project|group|update|progress|analysis|results?|status|overview|physics|week|workshop|session|sensitivity|measurements?|simulation)\b"#) else { return [] }
        func isName(_ name: String) -> Bool {
            matches(name, #"^(?:(?:\p{Lu}[\p{L}\p{M}’'.-]*|de|van|von|da|di|del|la)\s+){1,4}\p{Lu}[\p{L}\p{M}’'.-]+$|^[\p{Han}]{2,5}$"#)
        }
        let groups = line.replacingOccurrences(of: #"(?i)\s*(?:;|&|,\s*and\s+|\s+and\s+)\s*"#, with: "\n", options: .regularExpression)
            .components(separatedBy: .newlines)
        var names: [String] = []
        for group in groups {
            let parts = group.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.allSatisfy(isName) { names.append(contentsOf: parts) }
            else if parts.count == 2, isName(parts.joined(separator: " ")) { names.append(group) }
            else { return [] }
        }
        return names
    }

    /// A later slide's heading or reference list must never outrank the cover.
    static func slideCover(_ document: PDFDocument, filename: String) throws -> Extraction {
        guard let page = document.page(at: 0) else { throw LibraryError.message("The first slide is unreadable.") }
        try Task.checkCancellation()
        let bounds = page.bounds(for: .cropBox)
        var lines = textLines(page)
        if lines.isEmpty || lines.contains(where: { ScientificText.hasCorruptedGlyphs($0.text) }),
           let recognized = try recognize(page), !recognized.isEmpty {
            lines = recognized
        }
        let attributes = document.documentAttributes ?? [:]
        let embeddedAuthors = speakerNames(attributes[PDFDocumentAttribute.authorAttribute] as? String ?? "")
        func usableTitle(_ text: String) -> Bool {
            !text.isEmpty && text.count <= 240 && text.contains(where: \.isLetter) &&
                !matches(text, slideDecoration) && !matches(text, speakerPrefix) && headerDate(text) == nil &&
                !matches(text, #"(?i)^(?:doi|arxiv|abstract|references|slide \d+)\b"#) && !embeddedAuthors.contains(text)
        }
        let candidates = lines.indices.filter { index in
            let line = lines[index]
            return line.box.midY > bounds.minY + bounds.height * 0.18 && usableTitle(line.text)
        }
        func weight(_ line: Line) -> CGFloat {
            line.size * (line.bold ? 1.1 : 1) * (line.text.count >= 15 ? 1.08 : 1)
        }
        var m = Metadata()
        m[.type] = MaterialType.slides.rawValue
        m[.category] = MaterialType.slides.category.rawValue
        m.origins["type"] = .candidate
        m.origins["category"] = .candidate
        m.publicLookupAllowed = false
        var titleRange: ClosedRange<Int>?
        if let best = candidates.max(by: { weight(lines[$0]) < weight(lines[$1]) }) {
            let anchor = lines[best]
            func continues(_ a: Int, _ b: Int) -> Bool {
                let line = lines[a]
                let gap = abs(line.box.midY - lines[b].box.midY)
                return candidates.contains(a) && gap < 2.1 * anchor.size &&
                    abs(line.size - anchor.size) <= anchor.size * 0.13 &&
                    (line.bold == anchor.bold || formulaLine(line.text)) &&
                    (abs(line.box.midX - anchor.box.midX) < 0.18 * bounds.width || abs(line.box.minX - anchor.box.minX) < 12)
            }
            var start = best, end = best
            while start > 0 && best - start < 3 && continues(start - 1, start) { start -= 1 }
            while end + 1 < lines.count && end - start < 4 && continues(end + 1, end) { end += 1 }
            titleRange = start...end
            m[.title] = lines[start...end].map(\.text).joined(separator: " ")
                .replacingOccurrences(of: #"(?i)^title\s*:\s*"#, with: "", options: .regularExpression)
            m.origins["title"] = anchor.ocr ? .ocr : .layout
        } else if let title = attributes[PDFDocumentAttribute.titleAttribute] as? String, usableTitle(title),
                  title != (filename as NSString).deletingPathExtension {
            m[.title] = title
            m.origins["title"] = .embedded
        }
        let ordered = lines.indices.filter { titleRange?.contains($0) != true }
        let labelled = ordered.filter { matches(lines[$0].text, speakerPrefix) }
        let after = ordered.filter { $0 > (titleRange?.upperBound ?? -1) }
        let before = ordered.filter { $0 < (titleRange?.lowerBound ?? 0) }.reversed()
        for i in labelled + after + before {
            let names = speakerNames(lines[i].text)
            guard !names.isEmpty else { continue }
            m.authors = names
            m.origins["authors"] = lines[i].ocr ? .ocr : .layout
            for next in lines.indices.dropFirst(i + 1) {
                guard titleRange?.contains(next) != true, abs(lines[i].size - lines[next].size) < 1,
                      abs(lines[next-1].box.midY - lines[next].box.midY) < 2.4 * lines[i].size else { break }
                let more = speakerNames(lines[next].text)
                guard !more.isEmpty else { break }
                for name in more where !m.authors.contains(name) { m.authors.append(name) }
            }
            break
        }
        if m.authors.isEmpty && !embeddedAuthors.isEmpty {
            m.authors = embeddedAuthors
            m.origins["authors"] = .embedded
        }
        m.pendingFields = m.populatedKeys.intersection(["title", "authors"])
        return Extraction(metadata: m, openingText: lines.map(\.text).joined(separator: "\n"), pageCount: document.pageCount,
                          ocrPages: lines.first?.ocr == true ? [1] : [])
    }
}

import CryptoKit
import Foundation
import PDFKit

struct Extraction {
    var metadata: Metadata
    var openingText: String
    var pageCount: Int
    var ocrPages: [Int]
}

enum PDFExtraction {
    static func isSlideSource(_ url: URL) -> Bool {
        url.deletingLastPathComponent().pathComponents.contains { $0.caseInsensitiveCompare("Slides") == .orderedSame }
    }

    static func inspect(_ url: URL, originalName: String? = nil, slides: Bool? = nil) throws -> Extraction {
        guard let document = PDFDocument(url: url) else {
            throw LibraryError.message("PDFKit could not read this file. Choose a valid PDF.")
        }
        guard !document.isLocked else {
            throw LibraryError.message("This PDF requires a password. Import an unlocked copy.")
        }
        guard document.pageCount > 0 else { throw LibraryError.message("This PDF contains no readable pages.") }
        if slides ?? isSlideSource(url) {
            return try TitleEvidence.slideCover(document, filename: originalName ?? url.lastPathComponent)
        }
        var result = Metadata()
        let attributes = document.documentAttributes ?? [:]
        if let author = clean(attributes[PDFDocumentAttribute.authorAttribute] as? String) {
            result.authors = names(author)
            result.origins["authors"] = .embedded
        }
        let pages = try (0..<min(3, document.pageCount)).map { index in
            try Task.checkCancellation()
            return String((document.page(at: index)?.string ?? "").prefix(24_000))
        }
        let lines = frontMatter(pages.first ?? "")
        if result.authors.isEmpty, let author = uniqueCapture(#"^(?:authors?\s*:\s*|by\s+)(.+)$"#, in: lines) {
            result.authors = names(author)
            result.origins["authors"] = .candidate
        }
        // Match identifiers in front matter first, then PDF attributes, then full page 1–2 before References.
        let lineIdentifiers: [(Field, String)] = [
            (.doi, #"^(?:(?:publication\s+)?doi(?:\s*:\s*|\s+)(?:https?://(?:dx\.)?doi\.org/)?|https?://(?:dx\.)?doi\.org/)(10\.\d{4,9}/[^\s]+)$"#),
            (.arxiv, #"^arxiv\s*:\s*(\d{4}\.\d{4,5}(?:v\d+)?|[a-z][a-z.\-]+/\d{7}(?:v\d+)?)(?:\s+\[[^\]]+\])?(?:\s+\d{1,2}\s+[a-z]{3,9}\s+\d{4})?$"#)
        ]
        for (field, pattern) in lineIdentifiers {
            if let candidate = uniqueCapture(pattern, in: lines) {
                result[field] = field == .doi ? Metadata.stripTrailingIdentifierPunctuation(candidate) : candidate
                result.origins[field.rawValue] = .candidate
            }
        }
        let inlinePatterns: [(Field, String)] = [
            (.doi, #"(?:(?:publication\s+)?doi\s*:\s*(?:https?://(?:dx\.)?doi\.org/)?|https?://(?:dx\.)?doi\.org/)(10\.\d{4,9}/[^\s<>"]+)"#),
            (.arxiv, #"arxiv\s*:\s*(\d{4}\.\d{4,5}(?:v\d+)?|[a-z][a-z.\-]+/\d{7}(?:v\d+)?)"#)
        ]
        let preRefLines = linesBeforeReferences(Array(pages.prefix(2)))
        let attrLines = [
            attributes[PDFDocumentAttribute.subjectAttribute] as? String,
            (attributes[PDFDocumentAttribute.keywordsAttribute] as? [String])?.joined(separator: " ") ?? (attributes[PDFDocumentAttribute.keywordsAttribute] as? String)
        ].compactMap(clean)
        for (field, pattern) in inlinePatterns where result[field].isEmpty {
            let frontHits = uniqueInlineCapture(pattern, in: lines, isDOI: field == .doi)
            if frontHits.count == 1, let candidate = frontHits.first {
                result[field] = candidate
                result.origins[field.rawValue] = .candidate
            } else if frontHits.isEmpty {
                let attrHits = uniqueInlineCapture(pattern, in: attrLines, isDOI: field == .doi)
                if attrHits.count == 1, let candidate = attrHits.first {
                    result[field] = candidate
                    result.origins[field.rawValue] = .embedded
                } else if attrHits.isEmpty {
                    let bodyHits = uniqueInlineCapture(pattern, in: preRefLines, isDOI: field == .doi)
                    if bodyHits.count == 1, let candidate = bodyHits.first {
                        result[field] = candidate
                        result.origins[field.rawValue] = .candidate
                    }
                }
            }
        }
        let evidence = try TitleEvidence.inspect(document, embedded: attributes[PDFDocumentAttribute.titleAttribute] as? String,
                                             filename: originalName ?? url.lastPathComponent)
        result.titleCandidates = evidence.candidates
        if let title = evidence.winner {
            result[.title] = title.text
            result.origins["title"] = title.origin
        }
        let effectiveFrontLines = lines.isEmpty ? frontMatter((evidence.openings.first ?? []).joined(separator: "\n")) : lines
        let effectivePages = pages.enumerated().map { idx, pageText in
            pageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (evidence.ocrText[idx] ?? "") : pageText
        }
        FrontPageMetadata.apply(to: &result, lines: effectiveFrontLines, pages: effectivePages)
        DocumentClassification.apply(to: &result, openings: evidence.openings, pages: effectivePages)
        if result[.isbn].isEmpty {
            let scanPages = (0..<min(10, document.pageCount)).compactMap { document.page(at: $0)?.string }
            let foundISBNs = extractISBNs(in: scanPages)
            if !foundISBNs.isEmpty {
                result[.isbn] = foundISBNs.joined(separator: ", ")
                result.origins["isbn"] = .header
            }
        }
        if let title = evidence.winner, result.authors.isEmpty {
            result.authors = evidence.byline(after: title, book: result.kind == .book)
            if !result.authors.isEmpty { result.origins["authors"] = title.origin == .ocr ? .ocr : .layout }
        }
        let previewPages = Set(pages.indices).union(evidence.ocrText.keys).sorted()
        let preview = previewPages.map { index in evidence.ocrText[index] ?? pages[index] }
        return Extraction(metadata: result, openingText: preview.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines),
                          pageCount: document.pageCount, ocrPages: evidence.ocrText.keys.sorted().map { $0 + 1 })
    }

    private static func clean(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    private static func names(_ text: String) -> [String] {
        // A comma can be part of a family-name-first author or a collaboration name.
        text.components(separatedBy: CharacterSet(charactersIn: ";").union(.newlines)).compactMap(clean)
    }

    static func frontMatter(_ text: String) -> [String] {
        let stop = #"^(?:(?:\d+(?:\.\d+)*[.)]?|[ivx]+\.)\s+)?(?:abstract|summary|overview|introduction|references|bibliography|works cited|literature cited)\b|^\[\d+\]|^\d+\.\s+\p{Lu}\."#
        return Array(text.components(separatedBy: .newlines).compactMap(clean).prefix(128).prefix {
            $0.range(of: stop, options: [.regularExpression, .caseInsensitive]) == nil
        })
    }

    static func uniqueCapture(_ pattern: String, in lines: [String]) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let values = Set(lines.compactMap { line -> String? in
            guard let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let range = Range(match.range(at: 1), in: line) else { return nil }
            return String(line[range])
        })
        return values.count == 1 ? values.first : nil
    }

    static func linesBeforeReferences(_ pages: [String]) -> [String] {
        let bibStop = #"^(?:(?:\d+(?:\.\d+)*[.)]?|[ivx]+\.)\s+)?(?:references|bibliography|works cited|literature cited)\b"#
        let refEntry = #"^\[\d+\]\s|^\d+\.\s+\p{Lu}\."#
        var result: [String] = []
        for page in pages {
            for raw in page.components(separatedBy: .newlines) {
                guard let line = clean(raw) else { continue }
                if line.range(of: bibStop, options: [.regularExpression, .caseInsensitive]) != nil { return result }
                if line.range(of: refEntry, options: [.regularExpression]) != nil { continue }
                result.append(line)
            }
        }
        return result
    }

    private static func uniqueInlineCapture(_ pattern: String, in lines: [String], isDOI: Bool) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        var seen: [String: String] = [:]
        for line in lines {
            for match in regex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                guard let range = Range(match.range(at: 1), in: line) else { continue }
                let raw = isDOI ? Metadata.stripTrailingIdentifierPunctuation(String(line[range])) : String(line[range])
                guard !raw.isEmpty else { continue }
                let norm = isDOI ? raw.lowercased() : raw.replacingOccurrences(of: #"(?i)v\d+$"#, with: "", options: .regularExpression).lowercased()
                if seen[norm] == nil || raw.count > (seen[norm]?.count ?? 0) { seen[norm] = raw }
            }
        }
        return Array(seen.values)
    }

    private static func extractISBNs(in pages: [String]) -> [String] {
        var found: [String] = []
        var seen = Set<String>()
        for page in pages {
            for line in page.components(separatedBy: .newlines) {
                guard line.range(of: #"(?i)\bISBN\b"#, options: .regularExpression) != nil else { continue }
                for isbn in Metadata.validISBNs(in: line) where seen.insert(isbn).inserted {
                    found.append(isbn)
                }
            }
        }
        return Array(found.prefix(6))
    }

    static func hash(_ url: URL) throws -> String {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var digest = SHA256()
        while let chunk = try input.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            digest.update(data: chunk)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

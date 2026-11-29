import CryptoKit
import Foundation
import PDFKit

struct Extraction {
    var metadata: Metadata
    var openingText: String
    var pageCount: Int
}

enum PDFExtraction {
    static func inspect(_ url: URL, originalName: String? = nil) throws -> Extraction {
        guard let document = PDFDocument(url: url) else {
            throw LibraryError.message("PDFKit could not read this file. Choose a valid PDF.")
        }
        guard !document.isLocked else {
            throw LibraryError.message("This PDF requires a password. Import an unlocked copy.")
        }
        guard document.pageCount > 0 else { throw LibraryError.message("This PDF contains no readable pages.") }
        var result = Metadata()
        let attributes = document.documentAttributes ?? [:]
        if let title = clean(attributes[PDFDocumentAttribute.titleAttribute] as? String),
           title.caseInsensitiveCompare(((originalName ?? url.lastPathComponent) as NSString).deletingPathExtension) != .orderedSame {
            result[.title] = title
            result.origins["title"] = .embedded
        }
        if let author = clean(attributes[PDFDocumentAttribute.authorAttribute] as? String) {
            result.authors = names(author)
            result.origins["authors"] = .embedded
        }
        let pages = try (0..<min(3, document.pageCount)).map { index in
            try Task.checkCancellation()
            return String((document.page(at: index)?.string ?? "").prefix(24_000))
        }
        let lines = frontMatter(pages.first ?? "")
        if result[.title].isEmpty, let first = lines.first, (8...240).contains(first.count),
           first.range(of: #"^(arxiv|doi|https?://|authors?\b|by\s|\d|published\b|received\b)"#, options: [.regularExpression, .caseInsensitive]) == nil,
           first.contains(where: \.isLetter) {
            result[.title] = first
            result.origins["title"] = .candidate
        }
        if result.authors.isEmpty, let author = uniqueCapture(#"^(?:authors?\s*:\s*|by\s+)(.+)$"#, in: lines) {
            result.authors = names(author)
            result.origins["authors"] = .candidate
        }
        // Match a whole identifier line. Inline citations and multi-identifier front matter stay unresolved.
        let identifiers: [(Field, String)] = [
            (.doi, #"^(?:(?:publication\s+)?doi(?:\s*:\s*|\s+)(?:https?://(?:dx\.)?doi\.org/)?|https?://(?:dx\.)?doi\.org/)(10\.\d{4,9}/[^\s]+)$"#),
            (.arxiv, #"^arxiv\s*:\s*(\d{4}\.\d{4,5}(?:v\d+)?|[a-z][a-z.\-]+/\d{7}(?:v\d+)?)(?:\s+\[[^\]]+\])?(?:\s+\d{1,2}\s+[a-z]{3,9}\s+\d{4})?$"#)
        ]
        for (field, pattern) in identifiers {
            if let candidate = uniqueCapture(pattern, in: lines) {
                result[field] = candidate
                result.origins[field.rawValue] = .candidate
            }
        }
        FrontPageMetadata.apply(to: &result, page: document.page(at: 0), lines: lines, pages: pages)
        if result[.title].isEmpty || result.origins["title"] == .candidate, pages.count > 1 {
            let cover = frontMatter(pages[1])
            if let label = uniqueCapture(#"^(?:document\s+)?title\s*:\s*(.+)$"#, in: cover), !FrontPageMetadata.isHeader(label) {
                result[.title] = label
                result.origins["title"] = .header
            }
        }
        return Extraction(metadata: result, openingText: pages.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines), pageCount: document.pageCount)
    }

    private static func clean(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    private static func names(_ text: String) -> [String] {
        // A comma can be part of a family-name-first author or a collaboration name.
        text.components(separatedBy: CharacterSet(charactersIn: ";").union(.newlines)).compactMap(clean)
    }

    private static func frontMatter(_ text: String) -> [String] {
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

import Foundation
import NaturalLanguage
import PDFKit

/// A local, advisory comparison of two independent signals on the first printed page.
struct LocalBylineCheck: Codable {
    let source: String
    let proposedTitle: String
    let candidateRecordIdentifier: String?
    let supportingEvidence, contradictoryEvidence, unresolvedQuestions: [String]
    let recommendedAction: String

    static var available: Bool {
        NLTagger.availableTagSchemes(for:.word,language:.english).contains(.nameType)
    }

    static func taggedName(_ line:String, using tagger:NLTagger) -> Bool {
        guard !line.isEmpty else { return false }
        tagger.string = line
        let range = line.startIndex..<line.endIndex
        tagger.setLanguage(.english,range:range)
        var found = false
        tagger.enumerateTags(in:range,unit:.word,scheme:.nameType,
                             options:[.omitWhitespace,.omitPunctuation,.joinNames]) { tag, _ in
            found = tag == .personalName
            return !found
        }
        return found
    }

    static func assess(lines:[String],metadata:Metadata,using tagger:NLTagger) -> LocalBylineCheck {
        var supported: [String] = [], disputed: [String] = []
        for raw in lines.prefix(24) {
            let line = raw.trimmingCharacters(in:.whitespacesAndNewlines)
            guard line.count <= 120, TitleEvidence.person(line) else { continue }
            if taggedName(line,using:tagger) { supported.append(line) }
            else { disputed.append(line) }
        }
        let question = supported.isEmpty ? "Can a printed author line be identified on the cover?" : "Which highlighted lines are authors on the printed cover?"
        return LocalBylineCheck(source:"Apple Natural Language · English person-name recognition", proposedTitle:metadata[.title],candidateRecordIdentifier:metadata.identifier(.doi) ?? metadata.identifier(.arxiv),
            supportingEvidence:supported,contradictoryEvidence:disputed,unresolvedQuestions:[question],
            recommendedAction:"Compare the lines with the PDF before editing the title or authors.")
    }
}

extension LibraryStore {
    func checkBylines(_ items:[Material]) throws -> [UUID:LocalBylineCheck] {
        guard LocalBylineCheck.available else { throw LibraryError.message("English name recognition is unavailable on this Mac.") }
        let tagger = NLTagger(tagSchemes:[.nameType])
        var results: [UUID:LocalBylineCheck] = [:]
        for item in items where !item.deleted {
            try Task.checkCancellation()
            guard let url = pdfURL(for:item), let text = PDFDocument(url:url)?.page(at:0)?.string, !text.isEmpty else { continue }
            results[item.id] = LocalBylineCheck.assess(lines:text.components(separatedBy:.newlines),metadata:item.metadata,using:tagger)
        }
        return results
    }
}

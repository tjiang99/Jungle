import Foundation
import PDFKit

enum DiscoveryQuery {
    case exact(PublicIdentifier), search(String, String, isbn: Bool)
    static func parse(_ typed: String, authors: String) throws -> Self {
        let input = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...500).contains(input.count), authors.count <= 300 else { throw LibraryError.message("Enter a public title, identifier or publication URL (up to 500 characters).") }
        let doi = #"(?i)(10\.\d{4,9}/[a-z0-9._();:/+-]+)"#
        let arxiv = #"(?i)^(?:arxiv:\s*|https?://(?:www\.)?arxiv\.org/(?:abs|pdf)/)?((?:\d{4}\.\d{4,5}|[a-z][a-z.-]+/\d{7}))(?:v\d+)?(?:\.pdf)?$"#
        let clean = (input.removingPercentEncoding ?? input).components(separatedBy: "?").first ?? input
        func match(_ pattern: String) -> String? {
            guard let re = try? NSRegularExpression(pattern: pattern), let hit = re.firstMatch(in: clean, range: NSRange(clean.startIndex..., in: clean)), let r = Range(hit.range(at: 1), in: clean) else { return nil }
            return String(clean[r]).lowercased()
        }
        if let id = match(arxiv) { return .exact(.init(.arxiv, id)) }
        if let id = match(doi), !id.components(separatedBy: "/").contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) { return .exact(.init(.doi, id)) }
        if let id = match(#"(?i)^(?:inspire(?:-hep)?[: ]+|https?://inspirehep\.net/(?:api/)?literature/)(\d+)$"#) { return .exact(.init(.inspire,id)) }
        let isbn = input.replacingOccurrences(of: #"(?i)^ISBN(?:-1[03])?\s*:?\s*|[- ]"#, with: "", options: .regularExpression).uppercased()
        if TitleEvidence.matches(isbn, #"^(?:\d{9}[\dX]|\d{13})$"#) {
            let digits = isbn.map { $0 == "X" ? 10 : $0.wholeNumberValue! }
            let sum = digits.enumerated().reduce(0) { $0 + $1.element * (digits.count == 10 ? 10 - $1.offset : $1.offset.isMultiple(of: 2) ? 1 : 3) }
            guard sum.isMultiple(of: digits.count == 10 ? 11 : 10) else { throw LibraryError.message("The ISBN check digit is invalid. Check the printed number or search by title.") }
            return .search(isbn, "", isbn: true)
        }
        if TitleEvidence.matches(input, "^" + TitleEvidence.reportPattern + "$") { return .exact(.init(.reportNumber,input)) }
        if input.contains("://"), let url = URLComponents(string: input) {
            guard ["https","http"].contains(url.scheme), url.host != nil, url.user == nil, url.password == nil else { throw LibraryError.message("Enter a public HTTP or HTTPS publication URL.") }
            var publicURL = url; publicURL.query = nil; publicURL.fragment = nil
            return .search(publicURL.string ?? clean, "", isbn: false)
        }
        return .search(input, authors.trimmingCharacters(in: .whitespacesAndNewlines), isbn: false)
    }
}

extension PublicCatalog {
    func candidates(_ query: String, authors: String, isbn: Bool) async throws -> [CatalogProposal] {
        if let url = URL(string:query), let host = url.host, ["http","https"].contains(url.scheme),
           ["cambridge.org","springer.com","nature.com","aps.org","iop.org","wiley.com","oup.com","sciencedirect.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }),
           var secure = URLComponents(url:url,resolvingAgainstBaseURL:false) {
            secure.scheme = "https"
            if let page = secure.url, let html = try? await get(page,accept:"text/html"),
               let identifier = Self.publisherDOI(in:String(decoding:html.prefix(2_000_000),as:UTF8.self)) {
                let doi = identifier.value
                let json = try await get(URL(string:"https://api.crossref.org/works")!.appendingPathComponent(doi))
                return [try crossref(json,id:identifier)]
            }
            try Task.checkCancellation()
        }
        var params: [URLQueryItem] = [.init(name: "rows", value: "12")]
        params.append(.init(name: isbn ? "filter" : "query.bibliographic", value: isbn ? "isbn:" + query : query))
        if !authors.isEmpty { params.append(.init(name: "query.author", value: authors)) }
        let data = try await get(URL(string: "https://api.crossref.org/works")!.appending(queryItems: params))
        guard let envelope = try JSONSerialization.jsonObject(with: data) as? [String:Any],
              let message = envelope["message"] as? [String:Any], let items = message["items"] as? [[String:Any]] else { throw CatalogFailure.invalid }
        let results = try items.compactMap { row -> CatalogProposal? in
            guard let doi = row["DOI"] as? String, let titles = row["title"] as? [String], titles.first?.isEmpty == false else { return nil }
            return try crossref(JSONSerialization.data(withJSONObject: ["message":row], options: [.sortedKeys]), id: .init(.doi,doi.lowercased()))
        }
        if let url = URL(string:query), url.host != nil {
            return results.filter { result in
                result.metadata[.website].caseInsensitiveCompare(query) == .orderedSame ||
                    result.evidence["Crossref JSON"]?.replacingOccurrences(of:"\\/",with:"/").localizedCaseInsensitiveContains(query) == true
            }
        }
        let sameTitle = results.filter { PublicIdentifier.words($0.metadata[.title]) == PublicIdentifier.words(query) }
        return sameTitle.isEmpty ? results : sameTitle + results.filter { candidate in !sameTitle.contains { $0.metadata[.doi] == candidate.metadata[.doi] } }
    }

    static func publisherDOI(in html: String) -> PublicIdentifier? {
        guard let tags = try? NSRegularExpression(pattern: #"(?i)<meta\b[^>]{1,3000}>"#),
              let attr = try? NSRegularExpression(pattern: #"(?i)\b(name|property|content)\s*=\s*["']([^"']+)["']"#) else { return nil }
        for tag in tags.matches(in:html,range:NSRange(html.startIndex...,in:html)) {
            guard let range = Range(tag.range,in:html) else { continue }
            let element = String(html[range]); var attributes: [String:String] = [:]
            for part in attr.matches(in:element,range:NSRange(element.startIndex...,in:element)) {
                if let k = Range(part.range(at:1),in:element), let v = Range(part.range(at:2),in:element) { attributes[element[k].lowercased()] = String(element[v]) }
            }
            if let name = attributes["name"] ?? attributes["property"], ["citation_doi","dc.identifier","dc.identifier.doi","prism.doi"].contains(name.lowercased()),
               let value = attributes["content"], case .exact(let id)? = try? DiscoveryQuery.parse(value,authors:""), id.field == .doi { return id }
        }
        return nil
    }

    func complete(_ selected: CatalogProposal) async throws -> CatalogProposal {
        guard let doi = selected.metadata.identifier(.doi) else { throw CatalogFailure.invalid }
        if selected.metadata.kind != .book {
            do { return try await fetch(.init(.doi,doi)) } catch CatalogFailure.missing { /* use the displayed Crossref record */ }
        }
        let work = URL(string: "https://api.crossref.org/works")!.appendingPathComponent(doi)
        var chosen = try crossref(try await get(work), id: .init(.doi,doi))
        try await doiBib(doi, into: &chosen)
        if chosen.metadata[.bibtex].isEmpty {
            try await bibliography(work.appendingPathComponent("transform/application/x-bibtex"), origin: .crossrefCatalog, into: &chosen)
        }
        if chosen.metadata.kind == .book, !chosen.metadata[.bibtex].isEmpty {
            let edited = try BibTeX.publisherBook(chosen.metadata[.bibtex],edition:chosen.metadata[.edition])
            if !edited.changes.isEmpty {
                chosen.metadata[.bibtex] = edited.source
                chosen.citationNote = edited.changes.joined(separator: ". ") + ". Original provider BibTeX retained."
                chosen.evidence["Citation formatting"] = chosen.citationNote
            }
        }
        // Supplement a book with independently attributed HEP metadata only when its DOI agrees.
        if chosen.metadata.kind == .book {
            do {
                let data = try await get(URL(string: "https://inspirehep.net/api/doi")!.appendingPathComponent(doi))
                if let json = try JSONSerialization.jsonObject(with: data) as? [String:Any],
                   let record = json["metadata"] as? [String:Any], let ids = record["dois"] as? [[String:Any]],
                   ids.contains(where: { ($0["value"] as? String)?.lowercased() == doi }) {
                    chosen.evidence["INSPIRE JSON"] = String(decoding: data, as: UTF8.self)
                    if let number = record["control_number"] as? Int { chosen.metadata[.inspire] = String(number); chosen.metadata.origins["inspire"] = .inspireCatalog }
                    let names = (record["authors"] as? [[String:Any]] ?? []).compactMap { $0["full_name"] as? String }
                    if !names.isEmpty && (names.count != chosen.metadata.authors.count || !zip(names,chosen.metadata.authors).allSatisfy(PublicIdentifier.sameAuthor)) {
                        chosen.discrepancy = "Crossref (publisher deposit): " + chosen.metadata.authors.joined(separator: ", ") + ". INSPIRE: " + names.joined(separator: " / ") + ". The proposed citation uses the publisher’s ordered byline."
                    }
                }
            } catch { try Task.checkCancellation(); chosen.evidence["INSPIRE comparison"] = error.localizedDescription }
        }
        return chosen
    }
}

enum EditionEvidence {
    static func read(_ url: URL) -> String {
        guard let doc = PDFDocument(url: url) else { return "" }
        var found: [String] = []
        for n in 0..<min(10,doc.pageCount) {
            for line in (doc.page(at:n)?.string ?? "").components(separatedBy:.newlines) {
                let text = line.trimmingCharacters(in:.whitespaces)
                if text.count < 170 && TitleEvidence.matches(text, #"(?i)^(?:©|ISBN\b|first published|(?:an |this )?open access edition|(?:first|second|third) edition$|DOI[: ])"#) {
                    let value = "p. " + String(n+1) + " · " + text
                    if !found.contains(value) { found.append(value) }
                }
            }
        }
        return found.prefix(18).joined(separator:"\n")
    }
}

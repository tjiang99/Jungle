import Foundation

struct PublicIdentifier: Equatable {
    let field: Field
    let value: String

    init?(_ metadata: Metadata) {
        guard metadata.category != .analysis, metadata[.noteID].isEmpty,
              [.journal, .preprint, .proceedings, .lecture, .book, .chapter, .thesis].contains(metadata.kind)
                || (metadata.kind == .unclassified && metadata.category == .publications) else { return nil }
        for field in [Field.arxiv, .doi] where metadata.pendingFields?.contains(field.rawValue) != true {
            guard let value = metadata.identifier(field), value.count <= 180 else { continue }
            let pattern = field == .arxiv ? #"^(?:\d{4}\.\d{4,5}|[a-z][a-z.-]+/\d{7})$"# : #"^10\.\d{4,9}/[a-z0-9._();:/-]+$"#
            guard value.range(of: pattern, options: .regularExpression) != nil,
                  !value.components(separatedBy: "/").contains(where: { $0 == "." || $0 == ".." || $0.isEmpty }) else { continue }
            self.field = field
            self.value = value
            return
        }
        return nil
    }
}

struct CatalogProposal {
    let origin: Origin
    var metadata: Metadata
    var bibliographyWarning: String?

    // The key and the supplied BibTeX are selected together.
    func keys(for original: Metadata) -> [String] {
        var keys = metadata.populatedKeys.subtracting(["citationKey"])
        keys = keys.filter { value($0, in: metadata) != value($0, in: original) }
        if !metadata[.bibtex].isEmpty && metadata[.citationKey] != original[.citationKey] { keys.insert("bibtex") }
        let front = ["title", "authors", "type", "doi", "arxiv", "publicationReference", "year", "publicationDate"]
        let long = ["abstract", "bibtex"]
        return front.filter(keys.contains) + keys.subtracting(front + long).sorted() + long.filter(keys.contains)
    }
    func value(_ key: String, in m: Metadata) -> String {
        key == "authors" ? m.authors.joined(separator: "\n") : m.fields[key] ?? ""
    }
    func defaults(for original: Metadata) -> Set<String> {
        Set(keys(for: original).filter { value($0, in: original).isEmpty && ($0 != "bibtex" || original[.citationKey].isEmpty || original[.citationKey] == metadata[.citationKey]) })
    }
    func apply(_ selected: Set<String>, to original: Metadata) -> Metadata {
        var result = original
        for key in selected.intersection(keys(for: original)) {
            if key == "authors" { result.authors = metadata.authors } else { result.fields[key] = metadata.fields[key] }
            result.origins[key] = origin
            result.pendingFields?.remove(key)
            if key == "type", let type = MaterialType(rawValue: result[.type]) {
                result[.category] = type.category.rawValue
                result.origins["category"] = origin
                result.pendingFields?.remove("category")
            }
            if key == "bibtex" {
                result[.citationKey] = metadata[.citationKey]
                result.origins["citationKey"] = origin
                result.pendingFields?.remove("citationKey")
            }
        }
        return result
    }
}

private final class CatalogRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let allowed = request.url?.scheme == "https" && request.url?.host == task.originalRequest?.url?.host
        completionHandler(allowed ? request : nil)
    }
}

struct PublicCatalog {
    let session: URLSession
    private static let publicSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 25
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: CatalogRedirects(), delegateQueue: nil)
    }()
    init(session: URLSession? = nil) { self.session = session ?? Self.publicSession }

    private struct Missing: Error {}
    private let malformed = LibraryError.message("The catalog response could not be matched to this identifier.")
    private func get(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse else { throw malformed }
        if http.statusCode == 404 { throw Missing() }
        guard http.statusCode == 200 else { throw LibraryError.message("The public catalog returned HTTP \(http.statusCode). Try again later.") }
        guard data.count <= 12_000_000 else { throw LibraryError.message("The catalog response is too large.") }
        return data
    }

    func fetch(_ id: PublicIdentifier) async throws -> CatalogProposal {
        let route = id.field == .doi ? "doi/" : "arxiv/"
        let url = URL(string: "https://inspirehep.net/api/")!.appendingPathComponent(route + id.value)
        do {
            let json = try await get(url)
            var proposal = try inspire(json, id: id)
            let bib = url.appending(queryItems: [URLQueryItem(name: "format", value: "bibtex")])
            try await bibliography(bib, into: &proposal)
            return proposal
        } catch is Missing {
            guard id.field == .doi else { throw LibraryError.message("INSPIRE has no record for this arXiv identifier.") }
            let work = URL(string: "https://api.crossref.org/works/")!.appendingPathComponent(id.value)
            do {
                var proposal = try crossref(try await get(work), id: id)
                try await bibliography(work.appendingPathComponent("transform/application/x-bibtex"), into: &proposal)
                return proposal
            } catch is Missing { throw LibraryError.message("Neither INSPIRE nor Crossref has a record for this DOI.") }
        }
    }

    private func bibliography(_ url: URL, into proposal: inout CatalogProposal) async throws {
        do {
            let data = try await get(url)
            guard let source = String(data: data, encoding: .utf8) else { throw malformed }
            proposal.metadata[.citationKey] = try BibTeX.key(in: source)
            proposal.metadata[.bibtex] = source
        } catch {
            try Task.checkCancellation()
            proposal.bibliographyWarning = "The provider's BibTeX could not be retrieved or validated."
        }
    }

    private typealias Object = [String: Any]
    private func object(_ data: Data, key: String) throws -> Object {
        guard let root = try JSONSerialization.jsonObject(with: data) as? Object, let object = root[key] as? Object else { throw malformed }
        return object
    }
    private func values(_ object: Object, _ key: String, _ member: String) -> [String] {
        (object[key] as? [Object] ?? []).compactMap { $0[member] as? String }.filter { !$0.isEmpty }
    }
    private func unique(_ items: [String]) -> String? {
        let distinct = Set(items)
        return distinct.count == 1 ? distinct.first : nil
    }

    private func inspire(_ data: Data, id: PublicIdentifier) throws -> CatalogProposal {
        let record = try object(data, key: "metadata")
        let arxiv = values(record, "arxiv_eprints", "value")
        let dois = values(record, "dois", "value")
        guard (id.field == .doi ? dois : arxiv).contains(where: { $0.lowercased() == id.value }) else { throw malformed }
        var m = Metadata()
        m[.title] = values(record, "titles", "title").first ?? ""
        m.authors = values(record, "authors", "full_name")
        m[.doi] = unique(dois) ?? ""
        // A provider's versionless ID must not strip the version in a local PDF.
        if id.field != .arxiv { m[.arxiv] = unique(arxiv) ?? "" }
        m[.abstract] = values(record, "abstracts", "value").first ?? ""
        m[.collaboration] = unique(values(record, "collaborations", "value")) ?? ""
        m[.publicationReference] = unique(values(record, "publication_info", "pubinfo_freetext")) ?? ""
        m[.journal] = unique(values(record, "publication_info", "journal_title")) ?? ""
        m[.publicationDate] = unique(values(record, "imprints", "date")) ?? ""
        let publications = record["publication_info"] as? [Object] ?? []
        m[.year] = unique(publications.compactMap { ($0["year"] as? Int).map(String.init) }) ?? ""
        if let pub = publications.first(where: { $0["page_start"] != nil }),
           let start = pub["page_start"] as? String, let end = pub["page_end"] as? String { m[.pages] = start + "–" + end }
        if let number = record["control_number"] as? Int {
            m[.inspire] = String(number)
            m[.website] = "https://inspirehep.net/literature/" + String(number)
        }
        let types = record["document_type"] as? [String] ?? []
        if types.contains("conference paper") { m[.type] = MaterialType.proceedings.rawValue }
        else if types.contains("article") && !m[.journal].isEmpty { m[.type] = MaterialType.journal.rawValue }
        return CatalogProposal(origin: .inspireCatalog, metadata: m)
    }

    private func crossref(_ data: Data, id: PublicIdentifier) throws -> CatalogProposal {
        let record = try object(data, key: "message")
        guard let doi = record["DOI"] as? String, doi.lowercased() == id.value else { throw malformed }
        var m = Metadata()
        m[.doi] = doi
        m[.title] = (record["title"] as? [String])?.first ?? ""
        m[.journal] = (record["container-title"] as? [String])?.first ?? ""
        m.authors = (record["author"] as? [Object] ?? []).compactMap { author in
            if let name = author["name"] as? String { return name }
            let name = ["given", "family"].compactMap { author[$0] as? String }.joined(separator: " ")
            return name.isEmpty ? nil : name
        }
        if let date = record["published"] as? Object, let parts = (date["date-parts"] as? [[Int]])?.first,
           let year = parts.first { m[.year] = String(year) }
        m[.website] = "https://doi.org/" + doi
        m[.pages] = record["page"] as? String ?? ""
        return CatalogProposal(origin: .crossrefCatalog, metadata: m)
    }
}

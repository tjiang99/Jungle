import Foundation

struct CatalogProposal {
    let origin: Origin
    var metadata: Metadata
    var bibliographyWarning: String?
    var bibliographyOrigin: Origin?
    var evidence: [String: String] = [:]
    var discrepancy: String?
    var citationNote: String?

    func keepingSavedKey(_ original: Metadata) -> Self {
        let key = original[.citationKey]
        guard !key.isEmpty, key != metadata[.citationKey], original[.bibtex].isEmpty, !metadata[.bibtex].isEmpty else { return self }
        var copy = self
        do {
            copy.metadata[.bibtex] = try BibTeX.preservingKey(key,in:metadata[.bibtex])
            copy.metadata[.citationKey] = key
            copy.evidence["Citation key decision"] = "Retained the existing local citation key " + key
        } catch {
            copy.metadata[.bibtex] = ""; copy.metadata[.citationKey] = ""
            copy.bibliographyWarning = "Review the saved citation key in Edit BibTeX before importing a provider entry."
        }
        return copy
    }

    // The key and the supplied BibTeX are selected together.
    func keys(for original: Metadata) -> [String] {
        var keys = metadata.populatedKeys.subtracting(["citationKey"])
        keys = keys.filter { value($0, in: metadata) != value($0, in: original) }
        if !metadata[.bibtex].isEmpty && metadata[.citationKey] != original[.citationKey] { keys.insert("bibtex") }
        if let local = original.identifier(.arxiv), metadata.identifier(.arxiv) == local { keys.remove("arxiv") }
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
        if !selected.isEmpty {
            result.providerEvidence = (original.providerEvidence ?? [:]).merging(evidence) { _, new in new }
            if let discrepancy { result.providerEvidence?["Contributor decision"] = discrepancy }
            if !metadata[.title].isEmpty {
                result[.sourceTitle] = metadata[.title]
                result.origins["sourceTitle"] = origin
            }
            for key in ["title","authors","type"] where !value(key, in: metadata).isEmpty && value(key, in: original) == value(key, in: metadata) && result.pendingFields?.contains(key) == true {
                result.pendingFields?.remove(key)
                result.origins[key] = origin
            }
        }
        for key in selected.intersection(keys(for: original)) {
            if key == "authors" { result.authors = metadata.authors } else { result.fields[key] = metadata.fields[key] }
            result.origins[key] = key == "bibtex" ? bibliographyOrigin ?? origin : metadata.origins[key] ?? origin
            result.pendingFields?.remove(key)
            if key == "type", let type = MaterialType(rawValue: result[.type]),
               original[.category].isEmpty || (original.pendingFields?.contains("category") == true && original.origins["category"] != .manual) {
                result[.category] = type.category.rawValue
                result.origins["category"] = origin
                result.pendingFields?.remove("category")
            }
            if key == "bibtex" {
                result[.citationKey] = metadata[.citationKey]
                if original[.citationKey] != metadata[.citationKey] { result.origins["citationKey"] = bibliographyOrigin ?? origin }
                result.pendingFields?.remove("citationKey")
            }
        }
        return result
    }
}

private final class CatalogRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let from = task.originalRequest?.url?.host
        let to = request.url?.host
        let doiHosts = ["doi.org", "data.crossref.org", "api.crossref.org", "data.datacite.org", "api.datacite.org", "data.crosscite.org"]
        let allowed = request.url?.scheme == "https" && (from == to || (from == "doi.org" && doiHosts.contains(to ?? "")))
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
    private let cache: CatalogCache?
    init(session: URLSession? = nil) {
        self.session = session ?? Self.publicSession
        cache = session == nil ? .shared : nil
    }

    private let malformed = CatalogFailure.invalid
    func get(_ url: URL, accept: String? = nil) async throws -> Data {
        if let cache { try await cache.wait(for: url.host ?? "") }
        try Task.checkCancellation()
        var request = URLRequest(url: url)
        if let accept { request.setValue(accept, forHTTPHeaderField: "Accept") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw malformed }
        if [404, 410].contains(http.statusCode) { throw CatalogFailure.missing }
        if http.statusCode == 429 {
            let delay = TimeInterval(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 10
            await cache?.backoff(url.host ?? "", seconds: delay)
        }
        guard http.statusCode == 200 else { throw CatalogFailure.http(http.statusCode) }
        guard data.count <= 12_000_000 else { throw CatalogFailure.invalid }
        return data
    }

    func fetch(_ id: PublicIdentifier) async throws -> CatalogProposal {
        if let hit = await cache?.cached(id) { return hit }
        let result: CatalogProposal
        do {
            let base = URL(string: "https://inspirehep.net/api")!
            let raw: Data
            switch id.field {
            case .reportNumber, .title:
                let query = id.field == .reportNumber ? "reportnumber:\"" + id.value + "\"" :
                    "title:\"" + PublicIdentifier.words(id.value).joined(separator: " ") + "\" and author:\"" + id.searchAuthor + "\""
                let url = base.appendingPathComponent("literature").appending(queryItems: [.init(name: "q", value: query), .init(name: "size", value: "2")])
                let hits = try object(try await get(url), key: "hits")
                guard let total = hits["total"] as? Int, let rows = hits["hits"] as? [Object] else { throw malformed }
                guard total > 0 else { throw CatalogFailure.missing }
                guard total == 1, rows.count == 1 else { throw CatalogFailure.ambiguous }
                raw = try JSONSerialization.data(withJSONObject: rows[0])
            default:
                let route = id.field == .doi ? "doi" : id.field == .inspire ? "literature" : "arxiv"
                raw = try await get(base.appendingPathComponent(route).appendingPathComponent(id.value))
            }
            var proposal = try inspire(raw, id: id)
            proposal.evidence["INSPIRE JSON"] = String(decoding: raw, as: UTF8.self)
            guard !proposal.metadata[.inspire].isEmpty else { throw malformed }
            let bib = base.appendingPathComponent("literature/" + proposal.metadata[.inspire])
                .appending(queryItems: [.init(name: "format", value: "bibtex")])
            try await bibliography(bib, origin: .inspireCatalog, into: &proposal)
            if proposal.metadata[.bibtex].isEmpty, let doi = proposal.metadata.identifier(.doi) {
                try await doiBib(doi, into: &proposal)
            }
            result = proposal
        } catch CatalogFailure.missing {
            if id.field == .doi { result = try await doiFallback(id) }
            else if id.field == .arxiv { result = try await arxivFallback(id) }
            else { throw CatalogFailure.missing }
        }
        if !result.metadata[.bibtex].isEmpty { await cache?.save(result, for: id) }
        return result
    }

    func bibliography(_ url: URL, accept: String? = nil, origin: Origin, into proposal: inout CatalogProposal) async throws {
        do {
            let data = try await get(url, accept: accept)
            guard let source = String(data: data, encoding: .utf8) else { throw malformed }
            proposal.evidence[origin.rawValue + " BibTeX"] = source
            proposal.metadata[.citationKey] = try BibTeX.key(in: source)
            proposal.metadata[.bibtex] = source
            proposal.bibliographyOrigin = origin
            proposal.bibliographyWarning = BibTeX.fieldWarning(in: source)
        } catch {
            try Task.checkCancellation()
            proposal.bibliographyWarning = origin.rawValue + " BibTeX · " + error.localizedDescription
        }
    }

    func doiBib(_ doi: String, into proposal: inout CatalogProposal) async throws {
        try await bibliography(URL(string: "https://doi.org")!.appendingPathComponent(doi),
                               accept: "application/x-bibtex", origin: .doiResolver, into: &proposal)
    }
    private func doiFallback(_ id: PublicIdentifier) async throws -> CatalogProposal {
        let work = URL(string: "https://api.crossref.org/works")!.appendingPathComponent(id.value)
        do {
            var p = try crossref(try await get(work), id: id)
            try await bibliography(work.appendingPathComponent("transform/application/x-bibtex"), origin: .crossrefCatalog, into: &p)
            if p.metadata[.bibtex].isEmpty { try await doiBib(id.value, into: &p) }
            return p
        } catch CatalogFailure.missing {
            let url = URL(string: "https://api.datacite.org/dois")!.appendingPathComponent(id.value)
            do {
                let raw = try await get(url)
                let record = try object(raw, key: "data")
                guard let a = record["attributes"] as? Object, (a["doi"] as? String)?.lowercased() == id.value else { throw malformed }
                var m = Metadata()
                m[.doi] = id.value
                m[.title] = values(a, "titles", "title").first ?? ""
                m.authors = values(a, "creators", "name")
                m[.publisher] = a["publisher"] as? String ?? ""
                if let year = a["publicationYear"] as? Int { m[.year] = String(year) }
                var p = CatalogProposal(origin: .dataCite, metadata: m, evidence:["DataCite JSON":String(decoding:raw,as:UTF8.self)])
                try await doiBib(id.value, into: &p)
                return p
            } catch CatalogFailure.missing {
                var m = Metadata(); m[.doi] = id.value
                var p = CatalogProposal(origin: .doiResolver, metadata: m)
                let doiURL = URL(string: "https://doi.org")!.appendingPathComponent(id.value)
                let data = try await get(doiURL, accept: "application/x-bibtex")
                guard let source = String(data: data, encoding: .utf8) else { throw malformed }
                p.metadata[.citationKey] = try BibTeX.key(in: source)
                p.metadata[.bibtex] = source
                p.evidence["DOI content negotiation BibTeX"] = source
                return p
            }
        }
    }

    private func arxivFallback(_ id: PublicIdentifier) async throws -> CatalogProposal {
        let url = URL(string: "https://export.arxiv.org/api/query")!.appending(queryItems: [.init(name: "id_list", value: id.value)])
        let data = try await get(url)
        guard let doc = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]) else { throw malformed }
        let entries = try doc.nodes(forXPath: "/*[local-name()='feed']/*[local-name()='entry']")
        guard !entries.isEmpty else { throw CatalogFailure.missing }
        guard entries.count == 1, let entry = entries.first else { throw CatalogFailure.ambiguous }
        func values(_ path: String) throws -> [String] {
            try entry.nodes(forXPath: path).compactMap { $0.stringValue?.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        }
        var m = Metadata()
        m[.arxiv] = try values("*[local-name()='id']").first?.components(separatedBy: "/abs/").last ?? ""
        guard m.identifier(.arxiv) == id.value else { throw malformed }
        m[.arxiv] = id.value
        m[.title] = try values("*[local-name()='title']").first ?? ""
        m.authors = try values("*[local-name()='author']/*[local-name()='name']")
        m[.doi] = try values("*[local-name()='doi']").first ?? ""
        m[.publicationReference] = try values("*[local-name()='journal_ref']").first ?? ""
        if !m[.publicationReference].isEmpty { m[.type] = MaterialType.journal.rawValue; m[.publicationStatus] = "Published" }
        var p = CatalogProposal(origin: .arxivCatalog, metadata: m,evidence:["arXiv XML":String(decoding:data,as:UTF8.self)])
        try await bibliography(URL(string: "https://arxiv.org/bibtex")!.appendingPathComponent(id.value), origin: .arxivCatalog, into: &p)
        if p.metadata[.bibtex].isEmpty, let doi = m.identifier(.doi) { try await doiBib(doi, into: &p) }
        return p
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
        let reports = values(record, "report_numbers", "value")
        let names = values(record, "authors", "full_name")
        let titles = values(record, "titles", "title")
        switch id.field {
        case .inspire: guard (record["control_number"] as? Int).map(String.init) == id.value else { throw malformed }
        case .reportNumber: guard reports.contains(where: { $0.caseInsensitiveCompare(id.value) == .orderedSame }) else { throw malformed }
        case .title:
            guard titles.contains(where: { PublicIdentifier.words($0) == PublicIdentifier.words(id.value) }),
                  names.contains(where: { PublicIdentifier.sameAuthor($0, id.author) }) else { throw CatalogFailure.ambiguous }
        default: guard (id.field == .doi ? dois : arxiv).contains(where: { $0.lowercased() == id.value }) else { throw malformed }
        }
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
        m[.volume] = unique(values(record, "publication_info", "journal_volume")) ?? ""
        m[.reportNumber] = unique(reports) ?? ""
        if !m[.journal].isEmpty { m[.publicationStatus] = "Published" }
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

    func crossref(_ data: Data, id: PublicIdentifier) throws -> CatalogProposal {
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
        m[.publisher] = record["publisher"] as? String ?? ""
        m[.edition] = record["edition-number"] as? String ?? ""
        m[.isbn] = (record["ISBN"] as? [String] ?? []).joined(separator: ", ")
        switch record["type"] as? String {
        case "book", "edited-book", "reference-book", "monograph": m[.type] = MaterialType.book.rawValue
        case "book-chapter", "reference-entry": m[.type] = MaterialType.chapter.rawValue
        case "dissertation": m[.type] = MaterialType.thesis.rawValue
        case "proceedings-article": m[.type] = MaterialType.proceedings.rawValue
        default: break
        }
        m[.volume] = record["volume"] as? String ?? ""
        if record["type"] as? String == "journal-article" { m[.type] = MaterialType.journal.rawValue; m[.publicationStatus] = "Published" }
        m[.website] = "https://doi.org/" + doi
        m[.pages] = record["page"] as? String ?? ""
        return CatalogProposal(origin: .crossrefCatalog, metadata: m, evidence: ["Crossref JSON":String(decoding: data, as: UTF8.self)])
    }
}

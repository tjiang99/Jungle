import Foundation

enum MatchConfidence: String, Equatable {
    case exact = "Exact match"
    case likely = "Likely match"
    case possible = "Possible match"
    case ambiguous = "Multiple matches"
}

enum DiscoveryOutcome {
    case exact(CatalogProposal)
    case likely(CatalogProposal, alternatives: [CatalogProposal])
    case ambiguous([CatalogProposal])
    case unresolved(String)
}

struct DiscoveryResult {
    let outcome: DiscoveryOutcome
    let candidates: [CatalogProposal]
    let providerNotes: [String]
    let hadNetworkFailure: Bool
}

struct CatalogProposal: Identifiable {
    let id = UUID()
    let origin: Origin
    var metadata: Metadata
    var bibliographyWarning: String?
    var bibliographyOrigin: Origin?
    var evidence: [String: String] = [:]
    var discrepancy: String?
    var citationNote: String?
    var matchConfidence: MatchConfidence = .possible
    var matchScore: Double = 0
    var matchSummary: String = ""

    var candidateIdentifier: String {
        if let doi = metadata.identifier(.doi) { return doi }
        if !metadata[.inspire].isEmpty { return "inspire-" + metadata[.inspire] }
        if let arxiv = metadata.identifier(.arxiv) { return "arxiv-" + arxiv }
        if let isbn = metadata.normalizedISBNs.first { return "isbn-" + isbn }
        return id.uuidString
    }

    func keepingSavedKey(_ original: Metadata) -> Self {
        let key = original[.citationKey]
        guard !key.isEmpty, key != metadata[.citationKey], original[.bibtex].isEmpty, !metadata[.bibtex].isEmpty else { return self }
        var copy = self
        do {
            copy.metadata[.bibtex] = try BibTeX.preservingKey(key, in: metadata[.bibtex])
            copy.metadata[.citationKey] = key
            copy.evidence["Citation key decision"] = "Retained the existing local citation key " + key
        } catch {
            copy.metadata[.bibtex] = ""; copy.metadata[.citationKey] = ""
            copy.bibliographyWarning = "Review the saved citation key in Edit BibTeX before importing a provider entry."
        }
        return copy
    }

    func resolvingKeyCollision(avoiding existingKeys: Set<String>) -> Self {
        let key = metadata[.citationKey]
        guard !key.isEmpty, !metadata[.bibtex].isEmpty else { return self }
        let lowered = Set(existingKeys.map { $0.lowercased() })
        guard lowered.contains(key.lowercased()) else { return self }
        let resolved = BibTeX.uniqueKey(base: key, avoiding: lowered)
        var copy = self
        if let updated = try? BibTeX.preservingKey(resolved, in: metadata[.bibtex]) {
            copy.metadata[.bibtex] = updated
            copy.metadata[.citationKey] = resolved
            let note = "Citation key “\(key)” already exists in this library; disambiguated to “\(resolved)”."
            copy.citationNote = copy.citationNote.map { $0 + " " + note } ?? note
            copy.evidence["Citation key decision"] = note
        }
        return copy
    }

    // The key and the supplied BibTeX are selected together.
    func keys(for original: Metadata) -> [String] {
        var keys = metadata.populatedKeys.subtracting(["citationKey"])
        keys = keys.filter { value($0, in: metadata) != value($0, in: original) }
        if !metadata[.bibtex].isEmpty && metadata[.citationKey] != original[.citationKey] { keys.insert("bibtex") }
        if let local = original.identifier(.arxiv), metadata.identifier(.arxiv) == local { keys.remove("arxiv") }
        let front = ["title", "authors", "collaboration", "type", "doi", "arxiv", "inspire", "isbn", "edition", "publisher", "journal", "bookTitle", "publicationReference", "year", "publicationDate", "volume", "issue", "pages", "website"]
        let long = ["abstract", "bibtex"]
        return front.filter(keys.contains) + keys.subtracting(front + long).sorted() + long.filter(keys.contains)
    }

    func value(_ key: String, in m: Metadata) -> String {
        key == "authors" ? m.authors.joined(separator: "\n") : m.fields[key] ?? ""
    }

    func defaults(for original: Metadata) -> Set<String> {
        Set(keys(for: original).filter { key in
            if key == "bibtex" {
                guard original[.bibtex].isEmpty else { return false }
                return original[.citationKey].isEmpty || original[.citationKey] == metadata[.citationKey]
            }
            let existing = value(key, in: original)
            if existing.isEmpty { return original.acknowledgedMissing?.contains(key) != true || key != "abstract" }
            guard original.origins[key] != .manual else { return false }
            if key == "title" {
                let candidateTitle = metadata[.title]
                guard !candidateTitle.isEmpty, !TitleEvidence.rejected(candidateTitle) else { return false }
                // Confirming an unchanged extracted title preserves its original provenance.
                guard original.pendingFields?.contains(key) == true else { return false }
                if TitleEvidence.rejected(existing) || ScientificText.hasCorruptedGlyphs(existing) || ScientificText.isDegradedASCIIFormula(existing) {
                    return true
                }
                // Upgrade an unconfirmed local title to a canonical TeX provider title when the provider has richer math markup
                if ScientificText.hasMathMarkup(candidateTitle) && !existing.contains("$") {
                    return true
                }
                return false
            }
            // Allow verified provider data to upgrade unconfirmed (pending) extracted fields.
            guard original.pendingFields?.contains(key) == true else { return false }
            return true
        })
    }

    func apply(_ selected: Set<String>, to original: Metadata) -> Metadata {
        var result = original
        if !selected.isEmpty {
            var mergedEvidence = (original.providerEvidence ?? [:]).merging(evidence) { _, new in new }
            mergedEvidence.removeValue(forKey: "Last lookup status")
            mergedEvidence.removeValue(forKey: "Last lookup reason")
            mergedEvidence.removeValue(forKey: "Last lookup detail")
            mergedEvidence.removeValue(forKey: "Pending candidates JSON")
            if let discrepancy { mergedEvidence["Contributor decision"] = discrepancy }
            result.providerEvidence = mergedEvidence
            if !metadata[.title].isEmpty {
                result[.sourceTitle] = metadata[.title]
                result.origins["sourceTitle"] = origin
            }
            for key in ["title", "authors", "type", "abstract"] where !value(key, in: metadata).isEmpty && result.pendingFields?.contains(key) == true {
                let same: Bool
                if key == "title" {
                    same = PublicIdentifier.words(value(key, in: original)) == PublicIdentifier.words(value(key, in: metadata))
                } else {
                    same = value(key, in: original) == value(key, in: metadata)
                }
                if same {
                    result.pendingFields?.remove(key)
                    if value(key, in: original) == value(key, in: metadata) { result.origins[key] = origin }
                }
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

final class CatalogRedirects: NSObject, URLSessionTaskDelegate {
    static let allowedRootDomains: Set<String> = [
        "inspirehep.net", "crossref.org", "datacite.org", "crosscite.org",
        "arxiv.org", "openlibrary.org", "archive.org", "doi.org"
    ]
    static let doiHosts: Set<String> = [
        "doi.org", "dx.doi.org", "data.crossref.org", "api.crossref.org",
        "data.datacite.org", "api.datacite.org", "data.crosscite.org"
    ]

    static func isAllowedRedirect(from originalHost: String?, to targetURL: URL?) -> Bool {
        guard let targetURL, targetURL.scheme?.lowercased() == "https",
              let from = originalHost?.lowercased(), let to = targetURL.host?.lowercased() else {
            return false
        }
        if from == to { return true }
        if from == "doi.org" || from == "dx.doi.org", doiHosts.contains(to) { return true }
        for root in allowedRootDomains {
            let fromInRoot = (from == root || from.hasSuffix("." + root))
            let toInRoot = (to == root || to.hasSuffix("." + root))
            if fromInRoot && toInRoot { return true }
        }
        // Open Library redirects ISBN/work queries to archive.org cover/data endpoints.
        if (from == "openlibrary.org" || from.hasSuffix(".openlibrary.org")),
           (to == "archive.org" || to.hasSuffix(".archive.org")) {
            return true
        }
        return false
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let allowed = Self.isAllowedRedirect(from: task.originalRequest?.url?.host, to: request.url)
        completionHandler(allowed ? request : nil)
    }
}

struct PublicCatalog {
    static let userAgent = "Jungle/1.0.2 (ResearchLibrary; macOS; local academic reference manager)"
    let session: URLSession
    private static let publicSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 14
        config.timeoutIntervalForResource = 28
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: CatalogRedirects(), delegateQueue: nil)
    }()
    let cache: CatalogCache?

    init(session: URLSession? = nil) {
        self.session = session ?? Self.publicSession
        cache = session == nil ? .shared : nil
    }

    let malformed = CatalogFailure.invalid

    func get(_ url: URL, accept: String? = nil) async throws -> Data {
        guard url.scheme?.lowercased() == "https", url.host != nil else { throw malformed }
        if let cache { try await cache.wait(for: url.host ?? "") }
        try Task.checkCancellation()
        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if let accept { request.setValue(accept, forHTTPHeaderField: "Accept") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw malformed }
        if [404, 410].contains(http.statusCode) { throw CatalogFailure.missing }
        if http.statusCode == 429 {
            let delay = TimeInterval(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 6
            await cache?.backoff(url.host ?? "", seconds: delay)
        }
        guard http.statusCode == 200 else { throw CatalogFailure.http(http.statusCode) }
        guard data.count <= 12_000_000 else { throw CatalogFailure.invalid }
        return data
    }

    func fetch(_ id: PublicIdentifier) async throws -> CatalogProposal {
        if let hit = await cache?.cached(id) { return hit }
        let result: CatalogProposal
        if id.field == .isbn {
            result = try await isbnExact(id)
            if !result.metadata[.bibtex].isEmpty { await cache?.save(result, for: id) }
            return result
        }
        do {
            let base = URL(string: "https://inspirehep.net/api")!
            let raw: Data
            switch id.field {
            case .reportNumber, .title:
                let query = id.field == .reportNumber
                    ? "report_numbers.value:\"" + id.value + "\""
                    : "t \"" + PublicIdentifier.words(id.value).joined(separator: " ") + "\" and a \"" + id.searchAuthor + "\""
                func search(_ expression: String) async throws -> Object {
                    let url = base.appendingPathComponent("literature").appending(queryItems: [.init(name:"q",value:expression), .init(name:"size",value:"5")])
                    return try object(try await get(url),key:"hits")
                }
                var hits = try await search(query)
                let terms = PublicIdentifier.words(id.value)
                if id.field == .title, hits["total"] as? Int == 0, terms.count > 5 {
                    // Broaden retrieval when a printed formula has several index spellings.
                    // inspire(_:id:) still verifies the entire title and the creator before accepting.
                    let phrase = terms.prefix(5).joined(separator:" ")
                    hits = try await search("t \"" + phrase + "\" and a \"" + id.searchAuthor + "\"")
                }
                guard let total = hits["total"] as? Int, let rows = hits["hits"] as? [Object] else { throw malformed }
                guard total > 0, !rows.isEmpty else { throw CatalogFailure.missing }
                if id.field == .reportNumber {
                    // Pick exact matching report number row if multiple hits exist
                    let matching = rows.filter { row in
                        let md = row["metadata"] as? Object ?? [:]
                        return values(md, "report_numbers", "value").contains { $0.caseInsensitiveCompare(id.value) == .orderedSame }
                    }
                    guard matching.count == 1 else { throw matching.isEmpty ? CatalogFailure.missing : CatalogFailure.ambiguous }
                    raw = try JSONSerialization.data(withJSONObject: matching[0])
                } else {
                    guard total == 1, rows.count == 1 else { throw CatalogFailure.ambiguous }
                    raw = try JSONSerialization.data(withJSONObject: rows[0])
                }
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
            proposal.matchConfidence = .exact
            proposal.matchScore = 1.0
            proposal.matchSummary = "Exact " + id.field.label + " match (INSPIRE-HEP)"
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
            guard let rawSource = String(data: data, encoding: .utf8), !rawSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw malformed
            }
            proposal.evidence[origin.rawValue + " BibTeX"] = rawSource
            let normalized = try BibTeX.normalizeProvider(rawSource, metadata: proposal.metadata, provider: origin, evidence:proposal.evidence)
            proposal.metadata[.citationKey] = normalized.key
            proposal.metadata[.bibtex] = normalized.source
            proposal.bibliographyOrigin = origin
            if !normalized.changes.isEmpty {
                let note = normalized.changes.joined(separator: ". ") + ". Original provider BibTeX retained."
                proposal.citationNote = note
                proposal.evidence["Citation formatting"] = note
            }
            proposal.bibliographyWarning = BibTeX.fieldWarning(in: normalized.source)
        } catch {
            try Task.checkCancellation()
            proposal.bibliographyWarning = origin.rawValue + " BibTeX · " + error.localizedDescription
        }
    }

    func doiBib(_ doi: String, into proposal: inout CatalogProposal) async throws {
        try await bibliography(URL(string: "https://doi.org")!.appendingPathComponent(doi),
                               accept: "application/x-bibtex", origin: .doiResolver, into: &proposal)
    }

    func doiFallback(_ id: PublicIdentifier) async throws -> CatalogProposal {
        let work = URL(string: "https://api.crossref.org/works")!.appendingPathComponent(id.value)
        do {
            var p = try crossref(try await get(work), id: id)
            try await bibliography(work.appendingPathComponent("transform/application/x-bibtex"), origin: .crossrefCatalog, into: &p)
            if p.metadata[.bibtex].isEmpty { try await doiBib(id.value, into: &p) }
            p.matchConfidence = .exact; p.matchScore = 1.0
            p.matchSummary = "Exact DOI match (Crossref)"
            return p
        } catch CatalogFailure.missing {
            let url = URL(string: "https://api.datacite.org/dois")!.appendingPathComponent(id.value)
            do {
                let raw = try await get(url)
                var p = try datacite(raw, expectedDOI: id.value)
                // Prefer DataCite's own BibTeX content negotiation, then doi.org, then clean generated BibTeX
                try await bibliography(url, accept: "application/x-bibtex", origin: .dataCite, into: &p)
                if p.metadata[.bibtex].isEmpty {
                    try await doiBib(id.value, into: &p)
                }
                if p.metadata[.bibtex].isEmpty, let generated = try? BibTeX.generateEntry(from: p.metadata, allowPending: true) {
                    p.metadata[.citationKey] = generated.key
                    p.metadata[.bibtex] = generated.source
                    p.bibliographyOrigin = .generated
                    p.citationNote = "Generated from verified DataCite metadata (provider BibTeX unavailable)."
                    p.bibliographyWarning = nil
                }
                p.matchConfidence = .exact; p.matchScore = 1.0
                p.matchSummary = "Exact DOI match (DataCite)"
                return p
            } catch CatalogFailure.missing {
                var m = Metadata(); m[.doi] = id.value; m[.website] = "https://doi.org/" + id.value
                var p = CatalogProposal(origin: .doiResolver, metadata: m, matchConfidence: .exact, matchScore: 1.0, matchSummary: "Exact DOI match (DOI content negotiation)")
                let doiURL = URL(string: "https://doi.org")!.appendingPathComponent(id.value)
                let data = try await get(doiURL, accept: "application/x-bibtex")
                guard let rawSource = String(data: data, encoding: .utf8) else { throw malformed }
                let normalized = try BibTeX.normalizeProvider(rawSource, metadata: m, provider: .doiResolver)
                p.metadata[.citationKey] = normalized.key
                p.metadata[.bibtex] = normalized.source
                p.bibliographyOrigin = .doiResolver
                p.evidence["DOI content negotiation BibTeX"] = rawSource
                return p
            }
        }
    }

    func arxivFallback(_ id: PublicIdentifier) async throws -> CatalogProposal {
        let url = URL(string: "https://export.arxiv.org/api/query")!.appending(queryItems: [.init(name: "id_list", value: id.value)])
        let data = try await get(url)
        var p = try parseArxivAtom(data, expectedID: id.value)
        // If arXiv reports a published journal DOI, prefer the published DOI metadata/BibTeX while keeping arXiv metadata!
        if let doi = p.metadata.identifier(.doi) {
            if let published = try? await doiFallback(.init(.doi, doi)) {
                var merged = published.metadata
                if merged[.arxiv].isEmpty { merged[.arxiv] = id.value }
                if merged[.arxivSubmitted].isEmpty { merged[.arxivSubmitted] = p.metadata[.arxivSubmitted] }
                if merged[.abstract].isEmpty { merged[.abstract] = p.metadata[.abstract] }
                var combined = published
                combined.metadata = merged
                combined.evidence["arXiv XML"] = String(decoding: data, as: UTF8.self)
                combined.matchConfidence = .exact; combined.matchScore = 1.0
                combined.matchSummary = "Exact arXiv → published DOI match (" + published.origin.rawValue + ")"
                return combined
            }
        }
        try await bibliography(URL(string: "https://arxiv.org/bibtex")!.appendingPathComponent(id.value), origin: .arxivCatalog, into: &p)
        if p.metadata[.bibtex].isEmpty, let doi = p.metadata.identifier(.doi) { try await doiBib(doi, into: &p) }
        if p.metadata[.bibtex].isEmpty, let generated = try? BibTeX.generateEntry(from: p.metadata, allowPending: true) {
            p.metadata[.citationKey] = generated.key
            p.metadata[.bibtex] = generated.source
            p.bibliographyOrigin = .generated
            p.bibliographyWarning = nil
        }
        p.matchConfidence = .exact; p.matchScore = 1.0
        p.matchSummary = "Exact arXiv match (arXiv)"
        return p
    }

    private func isbnExact(_ id: PublicIdentifier) async throws -> CatalogProposal {
        let discovery = try await discover(query: id.value, authors: "", localMetadata: nil)
        switch discovery.outcome {
        case .exact(let p): return try await complete(p)
        case .likely(let p, _): return try await complete(p)
        case .ambiguous: throw CatalogFailure.ambiguous
        case .unresolved: throw CatalogFailure.missing
        }
    }

    typealias Object = [String: Any]
    func object(_ data: Data, key: String) throws -> Object {
        guard let root = try JSONSerialization.jsonObject(with: data) as? Object, let object = root[key] as? Object else { throw malformed }
        return object
    }
    func values(_ object: Object, _ key: String, _ member: String) -> [String] {
        (object[key] as? [Object] ?? []).compactMap { $0[member] as? String }.filter { !$0.isEmpty }
    }

    /// Parse INSPIRE-HEP literature JSON cleanly (handles errata, multiple DOIs, arXiv DOIs, artid, books, theses, preprints, MathML).
    func inspire(_ data: Data, id: PublicIdentifier? = nil) throws -> CatalogProposal {
        let record = try object(data, key: "metadata")
        let arxivList = values(record, "arxiv_eprints", "value")
        let doiEntries = record["dois"] as? [Object] ?? []
        let allDOIs = doiEntries.compactMap { $0["value"] as? String }.filter { !$0.isEmpty }
        let reports = values(record, "report_numbers", "value")
        let names = values(record, "authors", "full_name")
        let rawTitles = values(record, "titles", "title")
        let collabs = values(record, "collaborations", "value")

        if let id {
            switch id.field {
            case .inspire:
                guard (record["control_number"] as? Int).map(String.init) == id.value else { throw malformed }
            case .reportNumber:
                guard reports.contains(where: { $0.caseInsensitiveCompare(id.value) == .orderedSame }) else { throw malformed }
            case .title:
                let titleOK = rawTitles.contains(where: { PublicIdentifier.words($0) == PublicIdentifier.words(id.value) })
                let authorOK = names.contains(where: { PublicIdentifier.authorMatches($0, id.author) }) ||
                    collabs.contains(where: { PublicIdentifier.authorMatches($0, id.author) })
                guard titleOK, authorOK else { throw CatalogFailure.ambiguous }
            default:
                let pool = id.field == .doi ? allDOIs : arxivList
                guard pool.contains(where: { $0.lowercased() == id.value }) else { throw malformed }
            }
        }

        // A compound INSPIRE record describes the primary article. Resolve an explicitly requested
        // supplement DOI against its own publisher deposit before accepting its title or pagination.
        if let id, id.field == .doi, doiEntries.contains(where: { entry in
            (entry["value"] as? String)?.lowercased() == id.value &&
            ["addendum","erratum","corrigendum"].contains((entry["material"] as? String)?.lowercased() ?? "")
        }) { throw CatalogFailure.missing }

        var m = Metadata()
        if let rawTitle = rawTitles.first(where: { $0.contains("$") || $0.localizedCaseInsensitiveContains("<mml:math") || $0.localizedCaseInsensitiveContains("<math") }) ?? rawTitles.first {
            m[.title] = ScientificText.markupToTeX(rawTitle)
        }
        // Preserve collaboration and ordered authors (for massive collaborations, keep first 20 + collaboration to avoid multi-thousand-entry bloat)
        if let collab = collabs.first { m[.collaboration] = collab }
        if !m[.collaboration].isEmpty && names.count > 25 {
            m.authors = Array(names.prefix(15))
        } else {
            m.authors = names
        }

        // Primary DOI: exclude errata/addenda and prefer publisher DOI over DataCite 10.48550/arXiv.* DOI
        let primaryDOIs = doiEntries.filter { entry in
            let mat = (entry["material"] as? String)?.lowercased() ?? ""
            return mat.isEmpty || mat == "publication"
        }.compactMap { $0["value"] as? String }.filter { !$0.isEmpty }
        let publisherDOIs = primaryDOIs.filter { !$0.lowercased().hasPrefix("10.48550/arxiv.") }
        if let requestedDOI = id?.field == .doi ? id?.value : nil,
           let matched = allDOIs.first(where: { $0.lowercased() == requestedDOI }) {
            m[.doi] = matched
        } else {
            m[.doi] = publisherDOIs.first ?? primaryDOIs.first ?? allDOIs.first ?? ""
        }

        // Always record canonical arXiv ID on the proposal; CatalogProposal.keys(for:) preserves any versioned local ID.
        if let firstArxiv = arxivList.first { m[.arxiv] = firstArxiv }
        let abstractEntries = record["abstracts"] as? [Object] ?? []
        let allAbstracts = abstractEntries.compactMap { entry -> (source: String, value: String)? in
            guard let value = entry["value"] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return ((entry["source"] as? String ?? "").lowercased(), value)
        }
        // Prefer structured LaTeX / MathML abstracts (e.g. arXiv) over stripped plain-text publisher abstracts (e.g. APS)
        let chosenAbstract = allAbstracts.max { lhs, rhs in
            func abstractScore(_ item: (source: String, value: String)) -> Int {
                var score = 0
                if item.value.contains("$") { score += 50 }
                if item.value.contains("\\frac") || item.value.contains("\\begin{") || item.value.contains("\\Lambda") || item.value.contains("\\to") { score += 30 }
                if item.value.localizedCaseInsensitiveContains("<mml:math") || item.value.localizedCaseInsensitiveContains("<math") { score += 25 }
                if item.source == "arxiv" { score += 10 }
                return score
            }
            return abstractScore(lhs) < abstractScore(rhs)
        }
        if let abs = chosenAbstract?.value { m[.abstract] = ScientificText.markupToTeX(abs, preserveParagraphs: true) }
        if let rep = reports.first { m[.reportNumber] = rep }

        // Primary publication_info: exclude errata/addenda/reprints; gather fields across primary entries
        let allPubs = record["publication_info"] as? [Object] ?? []
        let primaryPubs = allPubs.filter { pub in
            let mat = (pub["material"] as? String)?.lowercased() ?? ""
            return mat.isEmpty || mat == "publication"
        }
        let pubPool = primaryPubs.isEmpty ? allPubs : primaryPubs
        if let pub = pubPool.first(where: { $0["journal_title"] != nil }) ?? pubPool.first {
            m[.journal] = pub["journal_title"] as? String ?? ""
            m[.volume] = pub["journal_volume"] as? String ?? ""
            m[.issue] = pub["journal_issue"] as? String ?? ""
        }
        if let free = pubPool.compactMap({ $0["pubinfo_freetext"] as? String }).first(where: { !$0.isEmpty }) {
            m[.publicationReference] = free
        }
        if let paged = pubPool.first(where: { ($0["page_start"] as? String)?.isEmpty == false }) {
            let start = paged["page_start"] as? String ?? ""
            if let end = paged["page_end"] as? String, !end.isEmpty, end != start { m[.pages] = start + "–" + end }
            else { m[.pages] = start }
        } else if let art = pubPool.compactMap({ $0["artid"] as? String }).first(where: { !$0.isEmpty }) {
            m[.pages] = art
        }
        if let year = pubPool.compactMap({ $0["year"] as? Int }).first {
            m[.year] = String(year)
        }
        if !m[.journal].isEmpty { m[.publicationStatus] = "Published" }

        // Imprints, ISBNs, Edition, Thesis info
        let imprints = record["imprints"] as? [Object] ?? []
        if let imprint = imprints.first {
            if let date = imprint["date"] as? String { m[.publicationDate] = date }
            if let publisher = imprint["publisher"] as? String { m[.publisher] = publisher }
        }
        let isbns = values(record, "isbns", "value")
        if !isbns.isEmpty { m[.isbn] = isbns.joined(separator: ", ") }
        if let ed = record["edition"] as? String { m[.edition] = ed }
        if let thesis = record["thesis_info"] as? Object {
            if let deg = thesis["degree_type"] as? String { m[.degree] = deg.capitalized }
            if let inst = (thesis["institutions"] as? [Object])?.first?["name"] as? String { m[.institution] = inst }
            if m[.year].isEmpty, let date = thesis["date"] as? String, let y = extractYear(date) { m[.year] = y }
        }
        // Fallback year from imprint, preprint_date, or earliest_date
        if m[.year].isEmpty {
            for candidate in [m[.publicationDate], record["preprint_date"] as? String ?? "", record["earliest_date"] as? String ?? ""] {
                if let y = extractYear(candidate) { m[.year] = y; break }
            }
        }
        if let number = record["control_number"] as? Int {
            m[.inspire] = String(number)
            m[.website] = "https://inspirehep.net/literature/" + String(number)
        }

        // Document type mapping
        let types = (record["document_type"] as? [String] ?? []).map { $0.lowercased() }
        if types.contains("thesis") { m[.type] = MaterialType.thesis.rawValue }
        else if types.contains("book chapter") { m[.type] = MaterialType.chapter.rawValue }
        else if types.contains("book") { m[.type] = MaterialType.book.rawValue }
        else if types.contains("lectures") { m[.type] = MaterialType.lecture.rawValue }
        else if types.contains("conference paper") || types.contains("proceedings") { m[.type] = MaterialType.proceedings.rawValue }
        else if types.contains("report") { m[.type] = MaterialType.report.rawValue }
        else if types.contains("article") && !m[.journal].isEmpty { m[.type] = MaterialType.journal.rawValue }
        else if !arxivList.isEmpty && m[.journal].isEmpty { m[.type] = MaterialType.preprint.rawValue }

        var proposal = CatalogProposal(origin:.inspireCatalog,metadata:m)
        let publications = Set(doiEntries.filter { ($0["material"] as? String)?.lowercased() == "publication" }
            .compactMap { ($0["value"] as? String)?.lowercased() })
        let supplements = Set(doiEntries.filter { ["addendum","erratum","corrigendum"].contains(($0["material"] as? String)?.lowercased() ?? "") }
            .compactMap { ($0["value"] as? String)?.lowercased() })
        if publications.count == 1, publications.contains(m[.doi].lowercased()), !supplements.isEmpty {
            proposal.evidence["Primary publication DOI"] = m[.doi]
            proposal.evidence["Supplement DOIs"] = supplements.sorted().joined(separator:"\n")
        }
        return proposal
    }

    /// Parse Crossref work JSON cleanly (date cascade, bookTitle vs journal, HTML cleanup, editors, issue, posted-content).
    func crossref(_ data: Data, id: PublicIdentifier? = nil) throws -> CatalogProposal {
        let record = try object(data, key: "message")
        guard let doi = record["DOI"] as? String, !doi.isEmpty else { throw malformed }
        if let id, id.field == .doi {
            guard doi.lowercased() == id.value else { throw malformed }
        }
        var m = Metadata()
        m[.doi] = doi
        if let rawTitle = (record["title"] as? [String])?.first {
            let subtitle = (record["subtitle"] as? [String])?.first.flatMap { $0.isEmpty ? nil : $0 }
            let cleanTitle = PublicIdentifier.cleanMarkup(rawTitle)
            if let subtitle, !cleanTitle.localizedCaseInsensitiveContains(subtitle) {
                m[.title] = cleanTitle + ": " + PublicIdentifier.cleanMarkup(subtitle)
            } else {
                m[.title] = cleanTitle
            }
        }
        func parsePeople(_ key: String) -> [String] {
            (record[key] as? [Object] ?? []).compactMap { person in
                if let name = person["name"] as? String { return name }
                let name = ["given", "family"].compactMap { person[$0] as? String }.joined(separator: " ")
                return name.isEmpty ? nil : name
            }
        }
        m.authors = parsePeople("author")
        let editors = parsePeople("editor")
        if !editors.isEmpty { m[.editors] = editors.joined(separator: "; ") }

        // Date cascade: published -> published-print -> published-online -> issued -> created
        for dateKey in ["published", "published-print", "published-online", "issued", "created"] {
            if let dateObj = record[dateKey] as? Object,
               let parts = (dateObj["date-parts"] as? [[Int]])?.first,
               let year = parts.first, year >= 1800 {
                m[.year] = String(year)
                if parts.count >= 3 {
                    m[.publicationDate] = String(format: "%04d-%02d-%02d", parts[0], parts[1], parts[2])
                } else if parts.count == 2 {
                    m[.publicationDate] = String(format: "%04d-%02d", parts[0], parts[1])
                }
                break
            }
        }

        m[.publisher] = record["publisher"] as? String ?? ""
        m[.edition] = record["edition-number"] as? String ?? ""
        let isbns = record["ISBN"] as? [String] ?? []
        if !isbns.isEmpty { m[.isbn] = isbns.joined(separator: ", ") }
        m[.volume] = record["volume"] as? String ?? ""
        m[.issue] = record["issue"] as? String ?? ""
        m[.pages] = record["page"] as? String ?? record["article-number"] as? String ?? ""
        if let rawAbstract = record["abstract"] as? String, !rawAbstract.isEmpty {
            m[.abstract] = ScientificText.markupToTeX(rawAbstract, preserveParagraphs: true)
        }

        let containers = (record["container-title"] as? [String] ?? []).map(PublicIdentifier.cleanMarkup).filter { !$0.isEmpty }
        let crossrefType = record["type"] as? String ?? ""
        switch crossrefType {
        case "book", "edited-book", "reference-book", "monograph":
            m[.type] = MaterialType.book.rawValue
        case "book-chapter", "reference-entry":
            m[.type] = MaterialType.chapter.rawValue
            // When Crossref returns [series, book title], prefer the book title (last container)
            m[.bookTitle] = containers.count > 1 ? containers.last! : (containers.first ?? "")
        case "dissertation":
            m[.type] = MaterialType.thesis.rawValue
        case "proceedings-article":
            m[.type] = MaterialType.proceedings.rawValue
            m[.bookTitle] = containers.last ?? ""
        case "posted-content":
            m[.type] = MaterialType.preprint.rawValue
        case "report":
            m[.type] = MaterialType.report.rawValue
        case "journal-article":
            m[.type] = MaterialType.journal.rawValue
            m[.publicationStatus] = "Published"
            m[.journal] = containers.first ?? ""
        default:
            m[.journal] = containers.first ?? ""
        }
        m[.website] = "https://doi.org/" + doi
        return CatalogProposal(origin: .crossrefCatalog, metadata: m, evidence: ["Crossref JSON": String(decoding: data, as: UTF8.self)])
    }

    func datacite(_ data: Data, expectedDOI: String) throws -> CatalogProposal {
        let record = try object(data, key: "data")
        guard let a = record["attributes"] as? Object,
              let doi = a["doi"] as? String, doi.lowercased() == expectedDOI else { throw malformed }
        var m = Metadata()
        m[.doi] = doi
        if let rawTitle = values(a, "titles", "title").first {
            m[.title] = PublicIdentifier.cleanMarkup(rawTitle)
        }
        m.authors = (a["creators"] as? [Object] ?? []).compactMap { creator in
            if let given = creator["givenName"] as? String, let family = creator["familyName"] as? String, !family.isEmpty {
                return (given.isEmpty ? family : given + " " + family)
            }
            return creator["name"] as? String
        }.filter { !$0.isEmpty }
        m[.publisher] = a["publisher"] as? String ?? ""
        if let year = a["publicationYear"] as? Int { m[.year] = String(year) }
        if let site = a["url"] as? String, !site.isEmpty { m[.website] = site } else { m[.website] = "https://doi.org/" + doi }
        if let types = a["types"] as? Object {
            let general = (types["resourceTypeGeneral"] as? String ?? "").lowercased()
            let specific = (types["resourceType"] as? String ?? "").lowercased()
            if general == "dissertation" || specific.contains("thesis") || specific.contains("dissertation") {
                m[.type] = MaterialType.thesis.rawValue
                if m[.institution].isEmpty { m[.institution] = m[.publisher] }
            } else if general == "book" { m[.type] = MaterialType.book.rawValue }
            else if general == "bookchapter" { m[.type] = MaterialType.chapter.rawValue }
            else if general == "conferencepaper" || general == "conferenceproceeding" { m[.type] = MaterialType.proceedings.rawValue }
            else if general == "preprint" { m[.type] = MaterialType.preprint.rawValue }
            else if general == "report" { m[.type] = MaterialType.report.rawValue }
            else if general == "journalarticle" { m[.type] = MaterialType.journal.rawValue }
        }
        if let desc = (a["descriptions"] as? [Object])?.first(where: { ($0["descriptionType"] as? String) == "Abstract" })?["description"] as? String {
            m[.abstract] = ScientificText.markupToTeX(desc, preserveParagraphs: true)
        }
        return CatalogProposal(origin: .dataCite, metadata: m, evidence: ["DataCite JSON": String(decoding: data, as: UTF8.self)])
    }

    func parseArxivAtom(_ data: Data, expectedID: String? = nil) throws -> CatalogProposal {
        let list = try parseArxivFeed(data)
        if let expectedID {
            guard !list.isEmpty else { throw CatalogFailure.missing }
            guard list.count == 1, var first = list.first else { throw CatalogFailure.ambiguous }
            guard first.metadata.identifier(.arxiv) == expectedID else { throw malformed }
            first.metadata[.arxiv] = expectedID
            return first
        }
        guard let first = list.first else { throw CatalogFailure.missing }
        return first
    }

    func parseArxivFeed(_ data: Data) throws -> [CatalogProposal] {
        guard let doc = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]) else { throw malformed }
        let entries = try doc.nodes(forXPath: "/*[local-name()='feed']/*[local-name()='entry']")
        let rawXML = String(decoding: data, as: UTF8.self)
        return try entries.compactMap { entry -> CatalogProposal? in
            func xpath(_ path: String) throws -> [String] {
                try entry.nodes(forXPath: path).compactMap { $0.stringValue?.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            }
            let rawID = try xpath("*[local-name()='id']").first?.components(separatedBy: "/abs/").last ?? ""
            guard !rawID.isEmpty else { return nil }
            var m = Metadata()
            m[.arxiv] = rawID
            m[.title] = try xpath("*[local-name()='title']").first ?? ""
            guard !m[.title].isEmpty else { return nil }
            m.authors = try xpath("*[local-name()='author']/*[local-name()='name']")
            m[.doi] = try xpath("*[local-name()='doi']").first ?? ""
            m[.publicationReference] = try xpath("*[local-name()='journal_ref']").first ?? ""
            if let summary = try xpath("*[local-name()='summary']").first, !summary.isEmpty { m[.abstract] = summary }
            if let published = try xpath("*[local-name()='published']").first {
                m[.arxivSubmitted] = String(published.prefix(10))
                if let y = extractYear(published) { m[.year] = y }
            }
            m[.website] = "https://arxiv.org/abs/" + (m.identifier(.arxiv) ?? rawID)
            if !m[.publicationReference].isEmpty {
                m[.type] = MaterialType.journal.rawValue
                m[.publicationStatus] = "Published"
            } else {
                m[.type] = MaterialType.preprint.rawValue
            }
            return CatalogProposal(origin: .arxivCatalog, metadata: m, evidence: ["arXiv XML": rawXML])
        }
    }

    func extractYear(_ text: String) -> String? {
        guard let range = text.range(of: #"(?:18|19|20)\d{2}"#, options: .regularExpression) else { return nil }
        return String(text[range])
    }
}

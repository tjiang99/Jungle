import Foundation
import PDFKit

enum DiscoveryQuery {
    case exact(PublicIdentifier), search(String, String, isbn: Bool)

    static func parse(_ typed: String, authors: String) throws -> Self {
        let input = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...500).contains(input.count), authors.count <= 400 else {
            throw LibraryError.message("Enter a public title, identifier or publication URL (up to 500 characters).")
        }
        let doi = #"(?i)(10\.\d{4,9}/[a-z0-9._();:/+<>-]+)"#
        let arxiv = #"(?i)^(?:arxiv:\s*|https?://(?:www\.|export\.)?arxiv\.org/(?:abs|pdf|html)/)?((?:\d{4}\.\d{4,5}|[a-z][a-z.-]+/\d{7}))(?:v\d+)?(?:\.pdf)?$"#
        let clean = (input.removingPercentEncoding ?? input).components(separatedBy: "?").first ?? input
        let cleanNoFrag = clean.components(separatedBy: "#").first ?? clean
        func match(_ pattern: String) -> String? {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let hit = re.firstMatch(in: cleanNoFrag, range: NSRange(cleanNoFrag.startIndex..., in: cleanNoFrag)),
                  let r = Range(hit.range(at: 1), in: cleanNoFrag) else { return nil }
            return Metadata.stripTrailingIdentifierPunctuation(String(cleanNoFrag[r])).lowercased()
        }
        if let id = match(arxiv) { return .exact(.init(.arxiv, id)) }
        if let id = match(doi), !id.components(separatedBy: "/").contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) {
            return .exact(.init(.doi, id))
        }
        if let id = match(#"(?i)^(?:inspire(?:-hep)?[: ]+|https?://inspirehep\.net/(?:api/)?literature/)(\d+)/?$"#) {
            return .exact(.init(.inspire, id))
        }
        let isbn = input.replacingOccurrences(of: #"(?i)^ISBN(?:-1[03])?\s*:?\s*|[- ]"#, with: "", options: .regularExpression).uppercased()
        if TitleEvidence.matches(isbn, #"^(?:\d{9}[\dX]|\d{13})$"#) {
            guard Metadata.isValidISBN(isbn) else {
                throw LibraryError.message("The ISBN check digit is invalid. Check the printed number or search by title.")
            }
            return .search(isbn, "", isbn: true)
        }
        if TitleEvidence.matches(input, "^" + TitleEvidence.reportPattern + "$") {
            return .exact(.init(.reportNumber, input))
        }
        if input.contains("://"), let url = URLComponents(string: input) {
            guard ["https", "http"].contains(url.scheme?.lowercased()), url.host != nil, url.user == nil, url.password == nil else {
                throw LibraryError.message("Enter a public HTTP or HTTPS publication URL.")
            }
            var publicURL = url; publicURL.query = nil; publicURL.fragment = nil
            return .search(publicURL.string ?? cleanNoFrag, "", isbn: false)
        }
        return .search(input, authors.trimmingCharacters(in: .whitespacesAndNewlines), isbn: false)
    }
}

extension PublicCatalog {
    /// Unified entry point for interactive and batch discovery across INSPIRE-HEP, Crossref, DataCite, arXiv, and Open Library.
    func discover(query: String, authors: String, localMetadata: Metadata? = nil) async throws -> DiscoveryResult {
        if let localMetadata, PublicIdentifier.isInternalMetadata(localMetadata) { throw DisclosureError.restricted }
        let parsed = try DiscoveryQuery.parse(query, authors: authors)
        let cacheKey = query.lowercased() + "|" + authors.lowercased() + "|" + (localMetadata?.normalizedISBNs.joined(separator: ",") ?? "") + "|" + (localMetadata?.kind.rawValue ?? "")
        if let hit = await cache?.cachedSearch(cacheKey) { return hit }

        let result: DiscoveryResult
        switch parsed {
        case .exact(let id):
            do {
                let fetched: CatalogProposal
                if id.field == .doi && localMetadata?.kind == .book {
                    var bm = Metadata(); bm[.doi] = id.value; bm[.type] = MaterialType.book.rawValue
                    fetched = try await complete(CatalogProposal(origin: .crossrefCatalog, metadata: bm, matchConfidence: .exact, matchScore: 1.0, matchSummary: "Exact DOI match"))
                } else {
                    fetched = try await fetch(id)
                }
                result = DiscoveryResult(outcome: .exact(fetched), candidates: [fetched], providerNotes: [], hadNetworkFailure: false)
            } catch CatalogFailure.missing {
                result = DiscoveryResult(outcome: .unresolved("No provider record for \(id.field.label) \(id.value)."), candidates: [], providerNotes: [], hadNetworkFailure: false)
            } catch CatalogFailure.ambiguous {
                // Fall back to candidate search when an exact report number / title query is ambiguous
                result = try await multiProviderSearch(query: id.value, authors: authors, isbn: false, localMetadata: localMetadata)
            }
        case .search(let q, let a, let isbn):
            result = try await multiProviderSearch(query: q, authors: a, isbn: isbn, localMetadata: localMetadata)
        }
        if !result.candidates.isEmpty { await cache?.saveSearch(result, for: cacheKey) }
        return result
    }

    /// Compatibility wrapper returning ranked candidates for legacy callers.
    func candidates(_ query: String, authors: String, isbn: Bool) async throws -> [CatalogProposal] {
        let res = try await multiProviderSearch(query: query, authors: authors, isbn: isbn, localMetadata: nil)
        return res.candidates
    }

    private func multiProviderSearch(query: String, authors: String, isbn: Bool, localMetadata: Metadata?) async throws -> DiscoveryResult {
        var collected: [CatalogProposal] = []
        var notes: [String] = []
        var networkFailed = false
        var anySucceeded = false

        // 1. Publication URL: attempt bounded HTML meta/JSON-LD extraction first on any HTTPS URL
        if !isbn, let url = URL(string: query), let host = url.host, ["http", "https"].contains(url.scheme?.lowercased()) {
            if var secure = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                secure.scheme = "https"
                if let page = secure.url {
                    do {
                        let htmlData = try await get(page, accept: "text/html")
                        let html = String(decoding: htmlData.prefix(1_500_000), as: UTF8.self)
                        if let extractedID = Self.publisherIdentifier(in: html) {
                            let fetched = try await fetch(extractedID)
                            return DiscoveryResult(outcome: .exact(fetched), candidates: [fetched], providerNotes: ["Extracted \(extractedID.field.label) from \(host)"], hadNetworkFailure: false)
                        }
                        anySucceeded = true
                    } catch {
                        try Task.checkCancellation()
                        notes.append("Direct page check (\(host)): \(error.localizedDescription)")
                    }
                }
            }
            // Fall back to Crossref URL search
            if let cr = try? await crossrefSearch(query: query, authors: "", isbn: false) {
                anySucceeded = true
                let filtered = cr.filter { result in
                    result.metadata[.website].caseInsensitiveCompare(query) == .orderedSame ||
                    result.evidence["Crossref JSON"]?.replacingOccurrences(of: "\\/", with: "/").localizedCaseInsensitiveContains(query) == true
                }
                if let exact = filtered.first, filtered.count == 1 {
                    var p = exact; p.matchConfidence = .exact; p.matchScore = 1.0; p.matchSummary = "Exact publication URL match (Crossref)"
                    return DiscoveryResult(outcome: .exact(p), candidates: [p], providerNotes: notes, hadNetworkFailure: false)
                }
                collected.append(contentsOf: filtered)
            }
            if collected.isEmpty {
                return DiscoveryResult(outcome: .unresolved("No bibliographic record matched that URL. Try entering the paper's DOI, arXiv ID, or title and authors."), candidates: [], providerNotes: notes, hadNetworkFailure: networkFailed)
            }
        }

        // 2. ISBN search: Crossref + INSPIRE + Open Library
        if isbn {
            do {
                let cr = try await crossrefSearch(query: query, authors: "", isbn: true)
                collected.append(contentsOf: cr); anySucceeded = true
            } catch {
                try Task.checkCancellation()
                if isTransportError(error) { networkFailed = true }
                notes.append("Crossref ISBN: \(error.localizedDescription)")
            }
            do {
                let ol = try await openLibraryISBN(query)
                collected.append(contentsOf: ol); anySucceeded = true
            } catch {
                try Task.checkCancellation()
                if isTransportError(error) { networkFailed = true }
                notes.append("Open Library ISBN: \(error.localizedDescription)")
            }
            do {
                let ins = try await inspireSearch(title: "", authors: "", isbn: query)
                collected.append(contentsOf: ins); anySucceeded = true
            } catch {
                try Task.checkCancellation()
                if isTransportError(error) { networkFailed = true }
                notes.append("INSPIRE ISBN: \(error.localizedDescription)")
            }
            let ranked = scoreAndDeduplicate(collected, queryTitle: localMetadata?[.title] ?? "", queryAuthors: authors, queryISBNs: [query], localMetadata: localMetadata, isISBNQuery: true)
            if !anySucceeded && networkFailed { throw CatalogFailure.http(0) }
            return classify(ranked, queryTitle: query, queryAuthors: authors, isISBNQuery: true, notes: notes, networkFailed: networkFailed)
        }

        // 3. Title + Authors / Collaboration search: INSPIRE-HEP + Crossref (+ Open Library for books + arXiv fallback)
        let effectiveAuthors = authors.isEmpty ? (localMetadata?[.collaboration] ?? "") : authors
        let localISBNs = localMetadata?.normalizedISBNs ?? []

        // If local metadata has an ISBN for a book, also query Crossref & Open Library by ISBN so the exact edition is always included!
        if !localISBNs.isEmpty {
            for isbnCode in localISBNs.prefix(2) {
                if let cr = try? await crossrefSearch(query: isbnCode, authors: "", isbn: true) { collected.append(contentsOf: cr); anySucceeded = true }
                if let ol = try? await openLibraryISBN(isbnCode) { collected.append(contentsOf: ol); anySucceeded = true }
            }
        }

        // Query INSPIRE-HEP
        do {
            let ins = try await inspireSearch(title: query, authors: effectiveAuthors, isbn: nil)
            collected.append(contentsOf: ins); anySucceeded = true
        } catch {
            try Task.checkCancellation()
            if isTransportError(error) { networkFailed = true }
            notes.append("INSPIRE search: \(error.localizedDescription)")
        }

        // Query Crossref
        do {
            let cr = try await crossrefSearch(query: query, authors: effectiveAuthors, isbn: false)
            collected.append(contentsOf: cr); anySucceeded = true
        } catch {
            try Task.checkCancellation()
            if isTransportError(error) { networkFailed = true }
            notes.append("Crossref search: \(error.localizedDescription)")
        }

        var ranked = scoreAndDeduplicate(collected, queryTitle: query, queryAuthors: effectiveAuthors, queryISBNs: localISBNs, localMetadata: localMetadata, isISBNQuery: false)

        // If this looks like a book and no exact match yet, query Open Library by title+author
        let wantsBookFallback = (localMetadata?.kind == .book || !localISBNs.isEmpty) && (ranked.first?.matchScore ?? 0) < 0.88
        if wantsBookFallback {
            if let ol = try? await openLibrarySearch(title: query, authors: effectiveAuthors) {
                anySucceeded = true
                collected.append(contentsOf: ol)
                ranked = scoreAndDeduplicate(collected, queryTitle: query, queryAuthors: effectiveAuthors, queryISBNs: localISBNs, localMetadata: localMetadata, isISBNQuery: false)
            }
        }

        // If neither INSPIRE nor Crossref yielded a likely match, try arXiv search for non-HEP or very recent preprints
        if (ranked.first?.matchScore ?? 0) < 0.65 {
            if let arx = try? await arxivSearch(title: query, authors: effectiveAuthors) {
                anySucceeded = true
                collected.append(contentsOf: arx)
                ranked = scoreAndDeduplicate(collected, queryTitle: query, queryAuthors: effectiveAuthors, queryISBNs: localISBNs, localMetadata: localMetadata, isISBNQuery: false)
            }
        }

        if !anySucceeded && networkFailed {
            throw CatalogFailure.http(0)
        }
        return classify(ranked, queryTitle: query, queryAuthors: effectiveAuthors, isISBNQuery: false, notes: notes, networkFailed: networkFailed)
    }

    // MARK: - Individual Provider Search Queries

    private func crossrefSearch(query: String, authors: String, isbn: Bool) async throws -> [CatalogProposal] {
        func fetchRows(_ params: [URLQueryItem]) async throws -> [CatalogProposal] {
            let data = try await get(URL(string: "https://api.crossref.org/works")!.appending(queryItems: params))
            guard let envelope = try JSONSerialization.jsonObject(with: data) as? Object,
                  let message = envelope["message"] as? Object,
                  let items = message["items"] as? [Object] else { throw malformed }
            return try items.compactMap { row -> CatalogProposal? in
                guard let doi = row["DOI"] as? String, let titles = row["title"] as? [String], titles.first?.isEmpty == false else { return nil }
                let wrapped = try JSONSerialization.data(withJSONObject: ["message": row], options: [.sortedKeys])
                return try crossref(wrapped, id: .init(.doi, doi.lowercased()))
            }
        }
        if isbn {
            // Query whole-book records first so frontmatter/chapters sharing the ISBN don't crowd out the book deposit.
            let books = try await fetchRows([
                .init(name: "rows", value: "10"),
                .init(name: "filter", value: "isbn:" + query + ",type:book,type:monograph,type:edited-book,type:reference-book")
            ])
            if !books.isEmpty { return books }
            return try await fetchRows([.init(name: "rows", value: "10"), .init(name: "filter", value: "isbn:" + query)])
        }
        var params: [URLQueryItem] = [.init(name: "rows", value: "10"), .init(name: "query.bibliographic", value: query)]
        let conciseAuthors = conciseAuthorQuery(authors)
        if !conciseAuthors.isEmpty { params.append(.init(name: "query.author", value: conciseAuthors)) }
        return try await fetchRows(params)
    }

    private func inspireSearch(title: String, authors: String, isbn: String?) async throws -> [CatalogProposal] {
        let base = URL(string: "https://inspirehep.net/api/literature")!
        func runQuery(_ q: String, size: Int = 8) async throws -> [CatalogProposal] {
            let url = base.appending(queryItems: [.init(name: "q", value: q), .init(name: "size", value: String(size))])
            let data = try await get(url)
            let hits = try object(data, key: "hits")
            guard let rows = hits["hits"] as? [Object] else { return [] }
            return rows.compactMap { row -> CatalogProposal? in
                guard let raw = try? JSONSerialization.data(withJSONObject: row) else { return nil }
                guard var p = try? inspire(raw, id: nil) else { return nil }
                p.evidence["INSPIRE JSON"] = String(decoding: raw, as: UTF8.self)
                return p
            }
        }
        if let isbn, !isbn.isEmpty {
            return try await runQuery("isbns.value:\"" + isbn + "\"", size: 5)
        }
        // Build clean ASCII prose words so Unicode/math/Greek symbols match INSPIRE LaTeX titles reliably
        let words = PublicIdentifier.words(title).filter { $0.count >= 2 && $0.allSatisfy(\.isASCII) }
        guard !words.isEmpty else { return [] }
        let stop: Set<String> = [
            "the", "of", "in", "on", "for", "and", "to", "with", "at", "by", "from", "as", "is", "are", "into", "an", "using", "via",
            "alpha", "beta", "gamma", "delta", "epsilon", "eta", "theta", "kappa", "lambda", "mu", "nu", "xi", "pi", "rho", "sigma", "tau", "phi", "chi", "psi", "omega"
        ]
        let prose = words.filter { $0.count >= 3 && !stop.contains($0) }
        let content = words.filter { !stop.contains($0) }
        let selectedWords = prose.count >= 3 ? prose : (content.count >= 2 ? content : words)
        let titleTerms = Array(selectedWords.prefix(10)).joined(separator: " ")

        let authorTrimmed = authors.trimmingCharacters(in: .whitespacesAndNewlines)
        var results: [CatalogProposal] = []
        if !authorTrimmed.isEmpty {
            let isCollab = authorTrimmed.localizedCaseInsensitiveContains("collaboration") ||
                ["lhcb", "atlas", "cms", "alice", "planck", "hflav", "babar", "belle", "pdg", "particle data group"].contains(authorTrimmed.lowercased())
            if isCollab {
                let cn = authorTrimmed.replacingOccurrences(of: #"(?i)\b(?:the|collaboration)\b"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cn.isEmpty {
                    results = (try? await runQuery("t \(titleTerms) and cn \(cn)", size: 8)) ?? []
                }
            } else {
                let firstAuthor = splitAuthorQuery(authorTrimmed).first ?? authorTrimmed
                let surname = PublicIdentifier.surnameToken(firstAuthor)
                if !surname.isEmpty {
                    results = (try? await runQuery("t \(titleTerms) and a \(surname)", size: 8)) ?? []
                }
            }
        }
        if results.isEmpty {
            // Broader title-only query (local evidence scorer will still strictly verify author agreement!)
            results = try await runQuery("t \(titleTerms)", size: 8)
        }
        return results
    }

    private func openLibraryISBN(_ isbn: String) async throws -> [CatalogProposal] {
        let key = "ISBN:" + isbn
        let url = URL(string: "https://openlibrary.org/api/books")!.appending(queryItems: [
            .init(name: "bibkeys", value: key),
            .init(name: "format", value: "json"),
            .init(name: "jscmd", value: "data")
        ])
        let data = try await get(url)
        guard let root = try JSONSerialization.jsonObject(with: data) as? Object,
              let book = root[key] as? Object,
              let title = book["title"] as? String, !title.isEmpty else {
            return []
        }
        var m = Metadata()
        m[.type] = MaterialType.book.rawValue
        let subtitle = book["subtitle"] as? String
        m[.title] = (subtitle?.isEmpty == false) ? title + ": " + subtitle! : title
        m.authors = (book["authors"] as? [Object] ?? []).compactMap { $0["name"] as? String }.filter { !$0.isEmpty }
        m[.publisher] = (book["publishers"] as? [Object] ?? []).compactMap { $0["name"] as? String }.first ?? ""
        if let pubDate = book["publish_date"] as? String {
            m[.publicationDate] = pubDate
            if let y = extractYear(pubDate) { m[.year] = y }
        }
        if let ids = book["identifiers"] as? Object {
            let i13 = ids["isbn_13"] as? [String] ?? []
            let i10 = ids["isbn_10"] as? [String] ?? []
            let all = Array(NSOrderedSet(array: [isbn] + i13 + i10)).compactMap { $0 as? String }
            m[.isbn] = all.joined(separator: ", ")
        } else {
            m[.isbn] = isbn
        }
        if let site = book["url"] as? String, !site.isEmpty { m[.website] = site }
        var p = CatalogProposal(origin: .openLibrary, metadata: m, evidence: ["Open Library JSON": String(decoding: data, as: UTF8.self)])
        if let generated = try? BibTeX.generateEntry(from: m, allowPending: true) {
            p.metadata[.citationKey] = generated.key
            p.metadata[.bibtex] = generated.source
            p.bibliographyOrigin = .openLibrary
            p.citationNote = "BibTeX generated from verified Open Library edition metadata."
        }
        return [p]
    }

    private func openLibrarySearch(title: String, authors: String) async throws -> [CatalogProposal] {
        var params: [URLQueryItem] = [
            .init(name: "title", value: title),
            .init(name: "limit", value: "5"),
            .init(name: "fields", value: "key,title,author_name,first_publish_year,publisher,isbn,edition_count")
        ]
        if let first = splitAuthorQuery(authors).first, !first.isEmpty {
            params.append(.init(name: "author", value: first))
        }
        let url = URL(string: "https://openlibrary.org/search.json")!.appending(queryItems: params)
        let data = try await get(url)
        guard let root = try JSONSerialization.jsonObject(with: data) as? Object,
              let docs = root["docs"] as? [Object] else { return [] }
        return docs.compactMap { doc -> CatalogProposal? in
            guard let t = doc["title"] as? String, !t.isEmpty else { return nil }
            var m = Metadata()
            m[.type] = MaterialType.book.rawValue
            m[.title] = t
            m.authors = doc["author_name"] as? [String] ?? []
            if let y = doc["first_publish_year"] as? Int { m[.year] = String(y) }
            if let pub = (doc["publisher"] as? [String])?.first { m[.publisher] = pub }
            if let isbns = doc["isbn"] as? [String], !isbns.isEmpty {
                m[.isbn] = isbns.prefix(4).joined(separator: ", ")
            }
            if let key = doc["key"] as? String { m[.website] = "https://openlibrary.org" + key }
            var p = CatalogProposal(origin: .openLibrary, metadata: m, evidence: ["Open Library JSON": String(decoding: data, as: UTF8.self)])
            if let generated = try? BibTeX.generateEntry(from: m, allowPending: true) {
                p.metadata[.citationKey] = generated.key
                p.metadata[.bibtex] = generated.source
                p.bibliographyOrigin = .openLibrary
                p.citationNote = "BibTeX generated from verified Open Library metadata."
            }
            return p
        }
    }

    private func arxivSearch(title: String, authors: String) async throws -> [CatalogProposal] {
        let words = Array(PublicIdentifier.words(title).filter { $0.count >= 3 && $0.allSatisfy(\.isASCII) }.prefix(6))
        guard !words.isEmpty else { return [] }
        var clauses = words.map { "ti:" + $0 }
        if let first = splitAuthorQuery(authors).first {
            let surname = PublicIdentifier.surnameToken(first)
            if surname.count >= 3 { clauses.append("au:" + surname) }
        }
        let q = clauses.joined(separator: " AND ")
        let url = URL(string: "https://export.arxiv.org/api/query")!.appending(queryItems: [
            .init(name: "search_query", value: q),
            .init(name: "max_results", value: "5")
        ])
        return try parseArxivFeed(try await get(url))
    }

    // MARK: - Evidence-Based Scoring, Deduplication, and Classification

    private func scoreAndDeduplicate(_ raw: [CatalogProposal], queryTitle: String, queryAuthors: String,
                                     queryISBNs: [String], localMetadata: Metadata?, isISBNQuery: Bool) -> [CatalogProposal] {
        let qContent = PublicIdentifier.contentWords(queryTitle)
        let qAllWords = PublicIdentifier.words(queryTitle)
        let qAuthors = splitAuthorQuery(queryAuthors)
        let qISBNSet = Set(queryISBNs)
        let localEdition = localMetadata?[.edition].lowercased() ?? ""
        let localYear = localMetadata?[.year] ?? ""
        let localIsBook = localMetadata?.kind == .book || isISBNQuery || !qISBNSet.isEmpty

        var scored: [CatalogProposal] = []
        for var p in raw {
            let m = p.metadata
            let cISBNs = Set(m.normalizedISBNs)
            let isbnHit = !qISBNSet.isEmpty && !qISBNSet.isDisjoint(with: cISBNs)

            // Title similarity (F1 over content words + exact-word bonus)
            let cContent = PublicIdentifier.contentWords(m[.title])
            let titleSim: Double
            if qContent.isEmpty || cContent.isEmpty {
                titleSim = isbnHit ? 1.0 : 0.0
            } else {
                let overlap = Double(qContent.intersection(cContent).count)
                let precision = overlap / Double(cContent.count)
                let recall = overlap / Double(qContent.count)
                let f1 = (precision + recall) > 0 ? (2 * precision * recall) / (precision + recall) : 0
                let exactBonus = PublicIdentifier.words(m[.title]) == qAllWords ? 0.15 : 0
                titleSim = min(1.0, f1 + exactBonus)
            }

            // Author / Collaboration match
            let candidateCreators = m.authors + (m[.collaboration].isEmpty ? [] : [m[.collaboration]])
            var authorScore = 0.0
            var authorMatched = false
            if !qAuthors.isEmpty && !candidateCreators.isEmpty {
                let hits = qAuthors.filter { qa in candidateCreators.contains { PublicIdentifier.authorMatches(qa, $0) } }.count
                authorMatched = hits > 0
                authorScore = Double(hits) / Double(qAuthors.count)
            }

            // Strict evidence gate: reject irrelevant noise!
            if !isbnHit {
                if titleSim < 0.42 { continue }
                if !qAuthors.isEmpty && !candidateCreators.isEmpty && !authorMatched && titleSim < 0.85 { continue }
                // Even if title words partially overlap, require strong title match when authors are absent or unmatched
                if !qAuthors.isEmpty && !authorMatched && titleSim < 0.90 { continue }
            }

            // Combined score
            var score = 0.0
            var reasons: [String] = []
            if isbnHit {
                // On ISBN queries, Crossref returns BOTH the whole book (monograph/book) AND individual frontmatter/chapters sharing the same ISBN.
                // Strongly prefer whole-book records (and matching book title/authors) over chapters/frontmatter!
                if localIsBook && m.kind != .book {
                    score = 0.45 + titleSim * 0.20
                    reasons.append("Book component/chapter sharing ISBN")
                } else {
                    score = 0.90
                    reasons.append("Exact ISBN match")
                    if !qContent.isEmpty { score += titleSim * 0.06 }
                    if authorMatched { score += 0.03 }
                }
            } else {
                score = titleSim * (qAuthors.isEmpty ? 0.85 : 0.65)
                if authorMatched {
                    score += 0.30 * max(0.75, authorScore)
                    reasons.append("Author/collaboration match")
                } else if qAuthors.isEmpty {
                    reasons.append("Title match (no author filter)")
                }
                if titleSim >= 0.90 { reasons.insert("Strong title match", at: 0) }
                else if titleSim >= 0.65 { reasons.insert("Title match", at: 0) }
            }

            // Edition / year corroboration
            if !localYear.isEmpty && m[.year] == localYear { score += 0.04; reasons.append("Year \(localYear)") }
            if !localEdition.isEmpty && !m[.edition].isEmpty {
                let normLocal = localEdition.replacingOccurrences(of: "second", with: "2").replacingOccurrences(of: "first", with: "1").replacingOccurrences(of: "third", with: "3")
                let normCand = m[.edition].lowercased().replacingOccurrences(of: "second", with: "2").replacingOccurrences(of: "first", with: "1").replacingOccurrences(of: "third", with: "3")
                if normLocal.contains(normCand) || normCand.contains(normLocal) {
                    score += 0.03; reasons.append("Edition match")
                }
            }

            // Provider preference tie-breaker: INSPIRE for HEP papers/theses/proceedings/lectures, Crossref for publisher book deposits
            if localIsBook || m.kind == .book {
                if p.origin == .crossrefCatalog { score += 0.03 }
                else if p.origin == .openLibrary { score += 0.01 }
            } else {
                if p.origin == .inspireCatalog { score += 0.04 }
                else if p.origin == .crossrefCatalog { score += 0.01 }
            }

            p.matchScore = min(1.0, score)
            p.matchSummary = reasons.joined(separator: " · ") + (reasons.isEmpty ? "" : " (\(p.origin.rawValue))")
            if p.matchScore >= 0.88 { p.matchConfidence = .exact }
            else if p.matchScore >= 0.68 { p.matchConfidence = .likely }
            else { p.matchConfidence = .possible }
            scored.append(p)
        }

        // Sort highest score first
        scored.sort { lhs, rhs in
            if abs(lhs.matchScore - rhs.matchScore) > 0.001 { return lhs.matchScore > rhs.matchScore }
            return lhs.origin == .inspireCatalog && rhs.origin != .inspireCatalog
        }

        // Deduplicate same record across providers while keeping distinct editions (different DOI + different year/ISBN) separate!
        var deduped: [CatalogProposal] = []
        for candidate in scored {
            let cm = candidate.metadata
            let cDOI = cm.identifier(.doi)
            let cArxiv = cm.identifier(.arxiv)
            let cInspire = cm[.inspire]
            let cISBNs = Set(cm.normalizedISBNs)

            if let idx = deduped.firstIndex(where: { existing in
                let em = existing.metadata
                if let cDOI, let eDOI = em.identifier(.doi), cDOI == eDOI { return true }
                if !cInspire.isEmpty && em[.inspire] == cInspire { return true }
                if let cArxiv, let eArxiv = em.identifier(.arxiv), cArxiv == eArxiv { return true }
                // Same book edition across Crossref & Open Library (matching ISBN + same year)
                if !cISBNs.isEmpty && !cISBNs.isDisjoint(with: Set(em.normalizedISBNs)) && (cm[.year] == em[.year] || cm[.year].isEmpty || em[.year].isEmpty) {
                    return true
                }
                // Same non-book paper across Crossref & INSPIRE (very high title overlap + same year + matching first author)
                if cm.kind != .book && em.kind != .book && !cm[.year].isEmpty && cm[.year] == em[.year] {
                    let w1 = PublicIdentifier.contentWords(cm[.title])
                    let w2 = PublicIdentifier.contentWords(em[.title])
                    if !w1.isEmpty && !w2.isEmpty {
                        let jaccard = Double(w1.intersection(w2).count) / Double(w1.union(w2).count)
                        if jaccard >= 0.85 { return true }
                    }
                }
                return false
            }) {
                // Merge useful IDs from lower-priority duplicate into the winning candidate
                var winner = deduped[idx]
                if winner.metadata[.doi].isEmpty && !cm[.doi].isEmpty { winner.metadata[.doi] = cm[.doi] }
                if winner.metadata[.arxiv].isEmpty && !cm[.arxiv].isEmpty { winner.metadata[.arxiv] = cm[.arxiv] }
                if winner.metadata[.inspire].isEmpty && !cm[.inspire].isEmpty { winner.metadata[.inspire] = cm[.inspire] }
                if winner.metadata[.isbn].isEmpty && !cm[.isbn].isEmpty { winner.metadata[.isbn] = cm[.isbn] }
                deduped[idx] = winner
            } else {
                deduped.append(candidate)
            }
        }
        return Array(deduped.prefix(12))
    }

    private func classify(_ ranked: [CatalogProposal], queryTitle: String, queryAuthors: String,
                          isISBNQuery: Bool, notes: [String], networkFailed: Bool) -> DiscoveryResult {
        guard !ranked.isEmpty else {
            let msg = networkFailed
                ? "Provider request failed. Check your connection or try again."
                : "No matching bibliographic record found. Check the title, authors, or enter a DOI, arXiv ID, or ISBN."
            return DiscoveryResult(outcome: .unresolved(msg), candidates: [], providerNotes: notes, hadNetworkFailure: networkFailed)
        }
        // Ambiguity guard: if title-only search with no authors and no ISBN returns multiple plausible matches, NEVER auto-select!
        let hasCreatorFilter = !queryAuthors.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !isISBNQuery && !hasCreatorFilter && ranked.count > 1 {
            let marked = ranked.map { p -> CatalogProposal in
                var copy = p; copy.matchConfidence = .ambiguous; return copy
            }
            return DiscoveryResult(outcome: .ambiguous(marked), candidates: marked, providerNotes: notes, hadNetworkFailure: networkFailed)
        }
        let top = ranked[0]
        let second = ranked.count > 1 ? ranked[1] : nil
        let gap = second.map { top.matchScore - $0.matchScore } ?? 1.0

        // Distinct book editions with the same title+authors and no ISBN filter -> ambiguous so user compares editions!
        if !isISBNQuery, top.metadata.kind == .book, let second, second.metadata.kind == .book,
           abs(top.matchScore - second.matchScore) < 0.08,
           top.metadata[.year] != second.metadata[.year] || top.metadata.identifier(.doi) != second.metadata.identifier(.doi) {
            let marked = ranked.map { p -> CatalogProposal in
                var copy = p; copy.matchConfidence = .ambiguous; return copy
            }
            return DiscoveryResult(outcome: .ambiguous(marked), candidates: marked, providerNotes: notes, hadNetworkFailure: networkFailed)
        }

        if top.matchScore >= 0.88 && (second == nil || gap >= 0.08 || isISBNQuery) {
            var best = top; best.matchConfidence = .exact
            return DiscoveryResult(outcome: .exact(best), candidates: [best] + ranked.dropFirst(), providerNotes: notes, hadNetworkFailure: networkFailed)
        }
        if top.matchScore >= 0.68 && (second == nil || gap >= 0.06) {
            var best = top; best.matchConfidence = .likely
            return DiscoveryResult(outcome: .likely(best, alternatives: Array(ranked.dropFirst())), candidates: [best] + ranked.dropFirst(), providerNotes: notes, hadNetworkFailure: networkFailed)
        }
        let marked = ranked.map { p -> CatalogProposal in
            var copy = p; copy.matchConfidence = .ambiguous; return copy
        }
        return DiscoveryResult(outcome: .ambiguous(marked), candidates: marked, providerNotes: notes, hadNetworkFailure: networkFailed)
    }

    // MARK: - Completing a Selected Candidate (Works Across ALL Providers!)

    func complete(_ selected: CatalogProposal) async throws -> CatalogProposal {
        // 1. Open Library book candidate (no DOI)
        if selected.origin == .openLibrary && selected.metadata.identifier(.doi) == nil {
            var chosen = selected
            if chosen.metadata[.bibtex].isEmpty, let generated = try? BibTeX.generateEntry(from: chosen.metadata, allowPending: true) {
                chosen.metadata[.citationKey] = generated.key
                chosen.metadata[.bibtex] = generated.source
                chosen.bibliographyOrigin = .openLibrary
                chosen.citationNote = "BibTeX generated from verified Open Library metadata."
            }
            return chosen
        }

        // 2. INSPIRE-HEP non-book candidate (handles theses, preprints, conference papers WITHOUT DOIs!)
        if selected.origin == .inspireCatalog && selected.metadata.kind != .book && !selected.metadata[.inspire].isEmpty {
            if !selected.metadata[.bibtex].isEmpty { return selected }
            var completed = try await fetch(.init(.inspire, selected.metadata[.inspire]))
            completed.matchConfidence = selected.matchConfidence
            completed.matchScore = selected.matchScore
            completed.matchSummary = selected.matchSummary
            return completed
        }

        // 3. arXiv candidate without DOI
        if selected.origin == .arxivCatalog, let arxivID = selected.metadata.identifier(.arxiv), selected.metadata.identifier(.doi) == nil {
            if !selected.metadata[.bibtex].isEmpty { return selected }
            return try await fetch(.init(.arxiv, arxivID))
        }

        // 4. DOI-backed candidate (Crossref / DataCite / Books / INSPIRE enrichment)
        guard let doi = selected.metadata.identifier(.doi) else {
            if !selected.metadata[.inspire].isEmpty { return try await fetch(.init(.inspire, selected.metadata[.inspire])) }
            if let arxiv = selected.metadata.identifier(.arxiv) { return try await fetch(.init(.arxiv, arxiv)) }
            throw CatalogFailure.invalid
        }

        if selected.metadata.kind != .book {
            do {
                var fetched = try await fetch(.init(.doi, doi))
                fetched.matchConfidence = selected.matchConfidence
                fetched.matchScore = selected.matchScore
                if !selected.matchSummary.isEmpty { fetched.matchSummary = selected.matchSummary }
                return fetched
            } catch CatalogFailure.missing { /* fall through to Crossref below */ }
        }

        let work = URL(string: "https://api.crossref.org/works")!.appendingPathComponent(doi)
        var chosen = try crossref(try await get(work), id: .init(.doi, doi))
        chosen.matchConfidence = selected.matchConfidence
        chosen.matchScore = selected.matchScore
        chosen.matchSummary = selected.matchSummary
        try await doiBib(doi, into: &chosen)
        if chosen.metadata[.bibtex].isEmpty {
            try await bibliography(work.appendingPathComponent("transform/application/x-bibtex"), origin: .crossrefCatalog, into: &chosen)
        }
        if chosen.metadata[.bibtex].isEmpty, let generated = try? BibTeX.generateEntry(from: chosen.metadata, allowPending: true) {
            chosen.metadata[.citationKey] = generated.key
            chosen.metadata[.bibtex] = generated.source
            chosen.bibliographyOrigin = .generated
            chosen.citationNote = "BibTeX generated from verified Crossref metadata."
        }

        // Supplement a book with independently attributed HEP metadata only when its DOI agrees.
        if chosen.metadata.kind == .book {
            do {
                let data = try await get(URL(string: "https://inspirehep.net/api/doi")!.appendingPathComponent(doi))
                if let json = try JSONSerialization.jsonObject(with: data) as? Object,
                   let record = json["metadata"] as? Object, let ids = record["dois"] as? [Object],
                   ids.contains(where: { ($0["value"] as? String)?.lowercased() == doi }) {
                    chosen.evidence["INSPIRE JSON"] = String(decoding: data, as: UTF8.self)
                    if let number = record["control_number"] as? Int {
                        chosen.metadata[.inspire] = String(number)
                        chosen.metadata.origins["inspire"] = .inspireCatalog
                    }
                    let names = (record["authors"] as? [Object] ?? []).compactMap { $0["full_name"] as? String }
                    if !names.isEmpty && (names.count != chosen.metadata.authors.count || !zip(names, chosen.metadata.authors).allSatisfy(PublicIdentifier.sameAuthor)) {
                        chosen.discrepancy = "Crossref (publisher deposit): " + chosen.metadata.authors.joined(separator: ", ") + ". INSPIRE: " + names.joined(separator: " / ") + ". The proposed citation uses the publisher’s ordered byline."
                    }
                }
            } catch { try Task.checkCancellation(); chosen.evidence["INSPIRE comparison"] = error.localizedDescription }
        }
        return chosen
    }

    // MARK: - Publisher Page Metadata Extraction & Helpers

    static func publisherDOI(in html: String) -> PublicIdentifier? {
        if let id = publisherIdentifier(in: html), id.field == .doi { return id }
        return nil
    }

    static func publisherIdentifier(in html: String) -> PublicIdentifier? {
        guard let tags = try? NSRegularExpression(pattern: #"(?i)<meta\b[^>]{1,3000}>"#),
              let attr = try? NSRegularExpression(pattern: #"(?i)\b(name|property|content)\s*=\s*["']([^"']+)["']"#) else { return nil }
        for tag in tags.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let range = Range(tag.range, in: html) else { continue }
            let element = String(html[range]); var attributes: [String: String] = [:]
            for part in attr.matches(in: element, range: NSRange(element.startIndex..., in: element)) {
                if let k = Range(part.range(at: 1), in: element), let v = Range(part.range(at: 2), in: element) {
                    attributes[element[k].lowercased()] = String(element[v])
                }
            }
            if let name = attributes["name"] ?? attributes["property"],
               ["citation_doi", "dc.identifier", "dc.identifier.doi", "prism.doi", "citation_arxiv_id"].contains(name.lowercased()),
               let value = attributes["content"],
               case .exact(let id)? = try? DiscoveryQuery.parse(value, authors: ""),
               id.field == .doi || id.field == .arxiv {
                return id
            }
        }
        // Fallback: JSON-LD "doi" or "sameAs": "https://doi.org/..."
        if let re = try? NSRegularExpression(pattern: #"(?i)"(?:doi|identifier|sameAs)"\s*:\s*"(?:https?://(?:dx\.)?doi\.org/)?(10\.\d{4,9}/[^"\s]+)"#),
           let hit = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           let r = Range(hit.range(at: 1), in: html),
           case .exact(let id)? = try? DiscoveryQuery.parse(String(html[r]), authors: ""), id.field == .doi {
            return id
        }
        return nil
    }

    private func splitAuthorQuery(_ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.contains(";") || trimmed.contains("\n") {
            return trimmed.components(separatedBy: CharacterSet(charactersIn: ";\n"))
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        if trimmed.contains(" and ") {
            return trimmed.components(separatedBy: " and ")
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return [trimmed]
    }

    private func conciseAuthorQuery(_ text: String) -> String {
        let people = splitAuthorQuery(text)
        guard !people.isEmpty else { return "" }
        return people.prefix(3).joined(separator: " ")
    }

    private func isTransportError(_ error: Error) -> Bool {
        if case CatalogFailure.http = error { return true }
        return (error as NSError).domain == NSURLErrorDomain
    }
}

enum EditionEvidence {
    static func read(_ url: URL) -> String {
        guard let doc = PDFDocument(url: url) else { return "" }
        var found: [String] = []
        for n in 0..<min(10, doc.pageCount) {
            for line in (doc.page(at: n)?.string ?? "").components(separatedBy: .newlines) {
                let text = line.trimmingCharacters(in: .whitespaces)
                if text.count < 180 && TitleEvidence.matches(text, #"(?i)(?:^©|\bISBN(?:-1[03])?\b|^first published|(?:an |this )?open access edition|\b(?:first|second|third|fourth) edition\b|\bDOI[: ]|doi\.org/|arXiv:\s*(?:\d{4}\.\d{4,5}|[a-z-]+/\d{7}))"#) {
                    let value = "p. " + String(n + 1) + " · " + text
                    if !found.contains(value) { found.append(value) }
                }
            }
        }
        return found.prefix(20).joined(separator: "\n")
    }
}

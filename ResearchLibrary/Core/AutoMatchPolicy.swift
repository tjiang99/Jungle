import Foundation

struct PendingMatchCandidate: Codable, Equatable, Identifiable {
    let id: String
    let origin: String
    let title: String
    let authors: [String]
    let collaboration: String
    let year: String
    let venue: String
    let edition: String
    let materialType: String
    let doi: String
    let arxiv: String
    let inspire: String
    let isbn: String
    let website: String
    let confidence: String
    let summary: String

    init(from proposal: CatalogProposal) {
        let m = proposal.metadata
        self.id = proposal.candidateIdentifier
        self.origin = proposal.origin.rawValue
        self.title = m[.title]
        self.authors = Array(m.authors.prefix(6))
        self.collaboration = m[.collaboration]
        self.year = m[.year]
        self.venue = [m[.journal], m[.bookTitle], m[.publisher]].first(where: { !$0.isEmpty }) ?? ""
        self.edition = m[.edition]
        self.materialType = m.typeName
        self.doi = m[.doi]
        self.arxiv = m[.arxiv]
        self.inspire = m[.inspire]
        self.isbn = m[.isbn]
        self.website = m[.website]
        self.confidence = proposal.matchConfidence.rawValue
        self.summary = proposal.matchSummary
    }

    func toProposalStub() -> CatalogProposal {
        var m = Metadata()
        m[.title] = title
        m.authors = authors
        if !collaboration.isEmpty { m[.collaboration] = collaboration }
        if !year.isEmpty { m[.year] = year }
        if !edition.isEmpty { m[.edition] = edition }
        if !materialType.isEmpty { m[.type] = materialType }
        if !doi.isEmpty { m[.doi] = doi }
        if !arxiv.isEmpty { m[.arxiv] = arxiv }
        if !inspire.isEmpty { m[.inspire] = inspire }
        if !isbn.isEmpty { m[.isbn] = isbn }
        if !website.isEmpty { m[.website] = website }
        let orig = Origin(rawValue: origin) ?? .crossrefCatalog
        return CatalogProposal(origin: orig, metadata: m, matchConfidence: MatchConfidence(rawValue: confidence) ?? .possible, matchSummary: summary)
    }
}

enum AutoMatchDecision {
    case autoAccept(proposal: CatalogProposal, reason: String)
    case needsReview(reason: String, detail: String, candidates: [CatalogProposal], bestProposal: CatalogProposal?)
    case lookupFailed(reason: String, detail: String, isNetworkError: Bool)
    case preserved(reason: String)
    case notAuthorized
    case notRequired

    var label: String {
        switch self {
        case .autoAccept: return "Automatically accepted"
        case .needsReview: return "Needs review"
        case .lookupFailed: return "Lookup failed"
        case .preserved: return "Preserved existing citation"
        case .notAuthorized: return "Public lookup not authorized"
        case .notRequired: return "Not required"
        }
    }
}

enum AutoMatchEngine {
    enum QueryRoute: Equatable {
        case exactIdentifier(Field, String)
        case isbn(String)
        case titleAndCreator(title: String, creator: String)
        case titleOnly(String)
        case insufficient
    }

    static func preferredRoute(for m: Metadata) -> QueryRoute {
        guard m.workflow == .reference, !PublicIdentifier.isInternalMetadata(m) else { return .insufficient }
        let options = PublicIdentifier.options(m, includePending: true)
        if let exact = options.first(where: { $0.field != .title && $0.field != .isbn }) {
            return .exactIdentifier(exact.field, exact.value)
        }
        if !m[.website].isEmpty, case .exact(let fromSite)? = try? DiscoveryQuery.parse(m[.website], authors: ""), fromSite.field != .isbn {
            return .exactIdentifier(fromSite.field, fromSite.value)
        }
        if let isbnOpt = options.first(where: { $0.field == .isbn }) {
            return .isbn(isbnOpt.value)
        }
        let title = m[.title].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !TitleEvidence.rejected(title) else { return .insufficient }
        let creator: String
        if !m.authors.isEmpty {
            creator = m.authors.prefix(3).joined(separator: "; ")
        } else {
            creator = m[.collaboration].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if !creator.isEmpty { return .titleAndCreator(title: title, creator: creator) }
        return .titleOnly(title)
    }

    /// Perform full asynchronous discovery, completion, and evidence-based automatic acceptance evaluation.
    /// If `pdfURL` is provided for an existing record imported under an older app version, performs local-only
    /// read-only PDF evidence re-extraction when exact identifiers or authors are missing from saved metadata.
    static func match(item: Material, pdfURL: URL? = nil, catalog: PublicCatalog = PublicCatalog(), recheckExisting: Bool = false) async throws -> AutoMatchDecision {
        if item.approvedAsIs { return .preserved(reason: "Approved as is on this Mac.") }
        var m = item.metadata
        if m.workflow == .analysis || PublicIdentifier.isInternalMetadata(m) {
            return .notRequired
        }
        if !recheckExisting && !m[.bibtex].isEmpty && BibTeX.assess(item).status == .ready {
            return .preserved(reason: "Existing verified BibTeX (\(m[.citationKey])) preserved.")
        }
        guard m.publicLookupAllowed == true else {
            return .notAuthorized
        }

        do {
            m = try DocumentIdentity.lookupEvidence(for: item, pdf: pdfURL)
        } catch DisclosureError.restricted {
            return .notRequired
        } catch {
            try Task.checkCancellation()
            return .lookupFailed(reason: "Local PDF unavailable", detail: error.localizedDescription, isNetworkError: false)
        }

        let route = preferredRoute(for: m)
        let query: String
        let authors: String
        switch route {
        case .exactIdentifier(let field, let value):
            query = field == .inspire ? "INSPIRE " + value : value
            authors = !m.authors.isEmpty ? m.authors.prefix(3).joined(separator: "; ") : m[.collaboration]
        case .isbn(let value):
            query = value
            authors = !m.authors.isEmpty ? m.authors.prefix(3).joined(separator: "; ") : ""
        case .titleAndCreator(let title, let creator):
            query = title
            authors = creator
        case .titleOnly(let title):
            query = title
            authors = ""
        case .insufficient:
            return .needsReview(
                reason: "Insufficient local evidence",
                detail: "No reliable title, author, or public identifier was extracted from the PDF.",
                candidates: [],
                bestProposal: nil
            )
        }

        do {
            let discovery = try await catalog.discover(query: query, authors: authors, localMetadata: m)
            try Task.checkCancellation()

            // If exact identifier had no record, try fallback title+creator search if available, then evaluate strictly
            if case .unresolved = discovery.outcome, !discovery.hadNetworkFailure,
               case .exactIdentifier = route {
                let title = m[.title].trimmingCharacters(in: .whitespacesAndNewlines)
                let creator = !m.authors.isEmpty ? m.authors.prefix(3).joined(separator: "; ") : m[.collaboration]
                if !title.isEmpty && !TitleEvidence.rejected(title) && !creator.isEmpty {
                    let fallback = try await catalog.discover(query: title, authors: creator, localMetadata: m)
                    try Task.checkCancellation()
                    return try await finalize(local: m, route: .titleAndCreator(title: title, creator: creator), discovery: fallback, catalog: catalog)
                }
            }

            return try await finalize(local: m, route: route, discovery: discovery, catalog: catalog)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let isNetwork = (error as NSError).domain == NSURLErrorDomain || {
                if case CatalogFailure.http = error { return true }
                return false
            }()
            if case CatalogFailure.missing = error {
                return .lookupFailed(reason: "No provider record", detail: error.localizedDescription, isNetworkError: false)
            }
            return .lookupFailed(reason: isNetwork ? "Network or provider failure" : "Provider error", detail: error.localizedDescription, isNetworkError: isNetwork)
        }
    }

    private static func finalize(local: Metadata, route: QueryRoute, discovery: DiscoveryResult, catalog: PublicCatalog) async throws -> AutoMatchDecision {
        switch discovery.outcome {
        case .unresolved(let reason):
            return .lookupFailed(
                reason: discovery.hadNetworkFailure ? "Network or provider failure" : "No provider record",
                detail: reason,
                isNetworkError: discovery.hadNetworkFailure
            )
        case .ambiguous(let list):
            let reason = list.first?.metadata.kind == .book || local.kind == .book
                ? "Book editions cannot be distinguished"
                : "Multiple plausible bibliographic identities"
            return .needsReview(
                reason: reason,
                detail: "\(list.count) plausible matching records were found. Compare year, edition, venue, and identifiers against the PDF.",
                candidates: list,
                bestProposal: nil
            )
        case .exact(let top):
            let completed = try await catalog.complete(top)
            return evaluate(local: local, route: route, discovery: discovery, completedTop: completed)
        case .likely(let top, _):
            let completed = try await catalog.complete(top)
            return evaluate(local: local, route: route, discovery: discovery, completedTop: completed)
        }
    }

    /// Pure deterministic policy gate: decides whether a completed match is reliable enough for automatic acceptance
    /// or must be sent to Needs review with a specific explanation.
    static func evaluate(local: Metadata, route: QueryRoute, discovery: DiscoveryResult, completedTop: CatalogProposal?) -> AutoMatchDecision {
        if local.workflow == .analysis || PublicIdentifier.isInternalMetadata(local) { return .notRequired }
        guard let candidate = completedTop else {
            return .lookupFailed(reason: "No provider record", detail: "No candidate was available to verify.", isNetworkError: discovery.hadNetworkFailure)
        }
        let cm = candidate.metadata
        let allCandidates = [candidate] + discovery.candidates.dropFirst()
        let isPublicNote = local.kind == .publicNote || TitleEvidence.publicNoteNumber(local[.reportNumber]) != nil
        if isPublicNote {
            let localNumber = TitleEvidence.publicNoteNumber(local[.reportNumber])
            let otherNumber = TitleEvidence.publicNoteNumber(cm[.reportNumber])
            if cm.kind == .journal || !cm[.journal].isEmpty ||
                (localNumber != nil && otherNumber != nil && localNumber != otherNumber) {
                return .needsReview(reason: "Check the public note citation",
                                    detail: "Compare the report number on the cover with the candidate. A related journal article can have the same title.",
                                    candidates: allCandidates, bestProposal: candidate)
            }
        }

        // 1. Check for conflicting local identifiers (e.g., local DOI vs provider DOI, local arXiv vs provider arXiv, disjoint ISBNs)
        if let localDOI = local.identifier(.doi), let candDOI = cm.identifier(.doi), localDOI != candDOI {
            // Allow arXiv DataCite DOI (10.48550/arXiv.*) to upgrade to the published journal DOI if arXiv IDs match
            let localIsArxivDOI = localDOI.hasPrefix("10.48550/arxiv.")
            if !localIsArxivDOI {
                return .needsReview(
                    reason: "Identifier conflict",
                    detail: "Local DOI (\(localDOI)) differs from the candidate DOI (\(candDOI)). Verify which publication the PDF corresponds to.",
                    candidates: allCandidates,
                    bestProposal: candidate
                )
            }
        }
        if let localArxiv = local.identifier(.arxiv), let candArxiv = cm.identifier(.arxiv), localArxiv != candArxiv {
            return .needsReview(
                reason: "Identifier conflict",
                detail: "Local arXiv ID (\(localArxiv)) differs from the candidate arXiv ID (\(candArxiv)).",
                candidates: allCandidates,
                bestProposal: candidate
            )
        }
        if !local[.inspire].isEmpty && !cm[.inspire].isEmpty && local[.inspire] != cm[.inspire] {
            return .needsReview(
                reason: "Identifier conflict",
                detail: "Local INSPIRE ID (\(local[.inspire])) differs from the candidate INSPIRE ID (\(cm[.inspire])).",
                candidates: allCandidates,
                bestProposal: candidate
            )
        }
        let localISBNs = Set(local.normalizedISBNs)
        let candISBNs = Set(cm.normalizedISBNs)
        if !localISBNs.isEmpty && !candISBNs.isEmpty && localISBNs.isDisjoint(with: candISBNs) {
            return .needsReview(
                reason: "Book edition conflict",
                detail: "Local ISBN (\(local.normalizedISBNs.joined(separator: ", "))) does not match the candidate edition's ISBN (\(cm.normalizedISBNs.joined(separator: ", "))).",
                candidates: allCandidates,
                bestProposal: candidate
            )
        }

        // 2. Book edition guard: never guess between distinct book editions without an edition-specific ISBN or DOI
        let isBook = local.kind == .book || cm.kind == .book
        if isBook {
            let distinctBookEditions = allCandidates.filter { $0.metadata.kind == .book }
            let hasExactBookID: Bool = {
                switch route {
                case .isbn: return true
                case .exactIdentifier(let f, _): return f == .doi || f == .inspire
                default: return !localISBNs.isEmpty && !localISBNs.isDisjoint(with: candISBNs)
                }
            }()
            if distinctBookEditions.count > 1 && !hasExactBookID {
                let years = Set(distinctBookEditions.compactMap { $0.metadata[.year].isEmpty ? nil : $0.metadata[.year] })
                let dois = Set(distinctBookEditions.compactMap { $0.metadata.identifier(.doi) })
                if years.count > 1 || dois.count > 1 {
                    return .needsReview(
                        reason: "Book editions cannot be distinguished",
                        detail: "Multiple editions of this book exist online. Compare copyright year, edition, and ISBN with the local PDF.",
                        candidates: allCandidates,
                        bestProposal: candidate
                    )
                }
            }
            if !local[.edition].isEmpty && !cm[.edition].isEmpty && !hasExactBookID {
                let le = normalizeEdition(local[.edition])
                let ce = normalizeEdition(cm[.edition])
                if !le.isEmpty && !ce.isEmpty && le != ce {
                    return .needsReview(
                        reason: "Book edition disagrees",
                        detail: "Local PDF states edition “\(local[.edition])”, while the candidate states “\(cm[.edition])”.",
                        candidates: allCandidates,
                        bestProposal: candidate
                    )
                }
            }
        }

        // 3. Title corroboration (catches accidental cited-reference DOIs / wrong-document identifiers!)
        let localTitle = local[.title].trimmingCharacters(in: .whitespacesAndNewlines)
        let hasValidLocalTitle = !localTitle.isEmpty && !TitleEvidence.rejected(localTitle) && !ScientificText.hasCorruptedGlyphs(localTitle)
        let titleF1 = titleSimilarity(localTitle, cm[.title])
        let sharedWords = PublicIdentifier.contentWords(localTitle).intersection(PublicIdentifier.contentWords(cm[.title])).count

        if hasValidLocalTitle && scientificTitleConflict(localTitle,cm[.title]) {
            return .needsReview(reason: "Scientific notation differs",
                detail: "Compare the printed decay, charges and indices with the provider title before selecting this reference.",
                candidates: allCandidates, bestProposal: candidate)
        }

        switch route {
        case .exactIdentifier, .isbn:
            if hasValidLocalTitle && !cm[.title].isEmpty && titleF1 < 0.25 && sharedWords < 2 {
                return .needsReview(
                    reason: "Title disagrees with identifier record",
                    detail: "The \(routeLabel(route)) resolved to “\(cm[.title])”, which strongly disagrees with the local title “\(localTitle)”. Verify the identifier did not come from a cited reference.",
                    candidates: allCandidates,
                    bestProposal: candidate
                )
            }
            // Check author/collaboration contradiction on exact identifier lookups too
            if authorsMeaningfullyDisagree(local: local, candidate: cm) {
                // Allow a well-corroborated title match on an exact identifier when local authors were unconfirmed OCR/layout noise
                if !(local.pendingFields?.contains("authors") == true && titleF1 >= 0.70) {
                    return .needsReview(
                        reason: "Authors disagree with identifier record",
                        detail: "The candidate's authors/collaboration disagree with the local metadata for \(fieldLabel(route)).",
                        candidates: allCandidates,
                        bestProposal: candidate
                    )
                }
            }
        case .titleAndCreator:
            if !hasValidLocalTitle || titleF1 < 0.65 {
                return .needsReview(
                    reason: "Title similarity too weak for automatic acceptance",
                    detail: "Best candidate “\(cm[.title])” did not sufficiently match the local title “\(localTitle)”.",
                    candidates: allCandidates,
                    bestProposal: candidate
                )
            }
            if authorsMeaningfullyDisagree(local: local, candidate: cm) {
                return .needsReview(
                    reason: "Authors or collaboration disagree",
                    detail: "Candidate creators do not match the local authors/collaboration.",
                    candidates: allCandidates,
                    bestProposal: candidate
                )
            }
            // Ensure unambiguous winner (not a tie or close runner-up among distinct records)
            if case .ambiguous = discovery.outcome {
                return .needsReview(
                    reason: "Multiple plausible matches",
                    detail: "More than one record matched this title and author.",
                    candidates: allCandidates,
                    bestProposal: candidate
                )
            }
            if case .likely(let top, let alts) = discovery.outcome, let runnerUp = alts.first {
                let gap = top.matchScore - runnerUp.matchScore
                let distinctDOI = top.metadata.identifier(.doi) != runnerUp.metadata.identifier(.doi)
                let distinctYear = !top.metadata[.year].isEmpty && !runnerUp.metadata[.year].isEmpty && top.metadata[.year] != runnerUp.metadata[.year]
                if gap < 0.12 && (distinctDOI || distinctYear) {
                    return .needsReview(
                        reason: "Multiple plausible bibliographic identities",
                        detail: "Two plausible candidate records scored closely. Compare title, year, venue, and identifiers with the local PDF.",
                        candidates: allCandidates,
                        bestProposal: candidate
                    )
                }
            }
        case .titleOnly:
            // Title-only (no identifier, no author/collaboration): NEVER auto-accept unless it's a long, distinctive, unique exact title match
            let wordCount = PublicIdentifier.contentWords(localTitle).count
            guard wordCount >= 5, titleF1 >= 0.90, discovery.candidates.count == 1 else {
                return .needsReview(
                    reason: "Local evidence insufficient for automatic match",
                    detail: "Only a title was available without authors or an identifier. Review the candidate before applying.",
                    candidates: allCandidates,
                    bestProposal: candidate
                )
            }
        case .insufficient:
            return .needsReview(reason: "Insufficient local evidence", detail: "No reliable evidence available.", candidates: [], bestProposal: nil)
        }

        // 4. Verify usable, clean BibTeX before auto-accepting
        let bib = cm[.bibtex]
        guard !bib.isEmpty,
              let parsed = try? BibTeX.parseEntry(bib),
              BibTeX.isCleanKey(parsed.key) else {
            return .needsReview(
                reason: "Provider BibTeX unavailable or invalid",
                detail: "A matching bibliographic record was found via \(candidate.origin.rawValue), but usable BibTeX could not be verified.",
                candidates: allCandidates,
                bestProposal: candidate
            )
        }
        if let conflict = BibTeX.identityConflict(parsed, metadata: cm) {
            return .needsReview(reason: "Provider citation identifiers disagree", detail: conflict,
                candidates: allCandidates, bestProposal: candidate)
        }
        if isPublicNote {
            if let conflict = BibTeX.identityConflict(parsed, metadata: local) {
                return .needsReview(reason: "Check the public note citation", detail: conflict,
                                    candidates: allCandidates, bestProposal: candidate)
            }
            if parsed.type == "article", !(parsed.fields["journal"] ?? "").isEmpty {
                return .needsReview(reason: "Check the public note citation", detail: "The candidate citation is for a journal article. Compare it with the note on CDS.",
                                    candidates: allCandidates, bestProposal: candidate)
            }
        }
        let hasTitle = !(parsed.fields["title"] ?? "").isEmpty || !cm[.title].isEmpty
        let hasCreator = !(parsed.fields["author"] ?? "").isEmpty || !(parsed.fields["editor"] ?? "").isEmpty || !(parsed.fields["collaboration"] ?? "").isEmpty
        let hasYear = !(parsed.fields["year"] ?? "").isEmpty || !cm[.year].isEmpty
        guard hasTitle && hasCreator && hasYear else {
            return .needsReview(
                reason: "Incomplete provider citation",
                detail: "The matched record from \(candidate.origin.rawValue) is missing essential BibTeX fields (title, author, or year).",
                candidates: allCandidates,
                bestProposal: candidate
            )
        }

        // 5. All corroboration & quality gates passed -> Auto-Accept!
        let reason: String
        switch route {
        case .exactIdentifier(let field, let val):
            reason = "Automatically verified via exact \(field.label) (\(val)) from \(candidate.origin.rawValue)."
        case .isbn(let val):
            reason = "Automatically verified via edition-specific ISBN (\(val)) from \(candidate.origin.rawValue)."
        case .titleAndCreator:
            reason = "Automatically verified via unique corroborated title + author/collaboration match from \(candidate.origin.rawValue)."
        case .titleOnly:
            reason = "Automatically verified via unique exact long-title match from \(candidate.origin.rawValue)."
        case .insufficient:
            reason = "Verified via \(candidate.origin.rawValue)."
        }
        return .autoAccept(proposal: candidate, reason: reason)
    }

    /// Fuzzy search deliberately drops punctuation. Before accepting its winner, check whether
    /// the two printed titles differ only in scientifically meaningful signs, bars or script positions.
    private static func scientificTitleConflict(_ local: String, _ candidate: String) -> Bool {
        typealias Glyph = (base: String, script: ScientificText.InlineMathRun.ScriptStyle, barred: Bool)
        func glyphs(_ title: String) -> [Glyph] {
            ScientificText.parseInlineMath(title).flatMap { run in
                run.text.filter { !$0.isWhitespace }.map { character -> Glyph in
                    let scalars = String(character).decomposedStringWithCanonicalMapping.unicodeScalars
                    let base = scalars.filter { $0 != "\u{0304}" && $0 != "\u{0305}" }
                    let bare = String(base).replacingOccurrences(of:"−",with:"-")
                    return (bare,run.script,base.count != scalars.count)
                }
            }
        }
        let left = glyphs(local), right = glyphs(candidate)
        if left.count == right.count {
            var conflict = false, aligned = true
            for (a,b) in zip(left,right) {
                if a.base != b.base {
                    let charges = ["+", "-", "0", "±", "∓"]
                    guard a.script == .superscript, b.script == .superscript,
                          charges.contains(a.base), charges.contains(b.base) else { aligned = false; break }
                    conflict = true
                }
                if a.barred != b.barred || (a.script != .normal && b.script != .normal && a.script != b.script) {
                    conflict = true
                }
            }
            if aligned && conflict { return true }
        }
        // Equivalent notation can reorder scripts or final-state particles. Compare base symbols
        // (including multiplicity) only for an unambiguous single inline decay on each side.
        func explicitDecay(_ title: String) -> (parent: [Character], products: [Character])? {
            guard let regex = try? NSRegularExpression(pattern:#"\$[^$]+\$|\\\([^\n]+?\\\)"#) else { return nil }
            let decays = regex.matches(in:title,range:NSRange(title.startIndex...,in:title)).compactMap { match -> ([Character],[Character])? in
                guard let range = Range(match.range,in:title) else { return nil }
                let base = ScientificText.parseInlineMath(String(title[range])).filter { $0.script == .normal }.map(\.text).joined()
                let sides = base.components(separatedBy:"→")
                guard sides.count == 2 else { return nil }
                let parent = sides[0].filter(\.isLetter).sorted()
                let products = sides[1].filter(\.isLetter).sorted()
                return parent.isEmpty || products.isEmpty ? nil : (parent,products)
            }
            return decays.count == 1 ? decays[0] : nil
        }
        guard let a = explicitDecay(local), let b = explicitDecay(candidate) else { return false }
        return a.parent == b.parent && a.products != b.products
    }

    static func titleSimilarity(_ a: String, _ b: String) -> Double {
        let wa = PublicIdentifier.contentWords(a)
        let wb = PublicIdentifier.contentWords(b)
        guard !wa.isEmpty, !wb.isEmpty else { return 0 }
        let overlap = Double(wa.intersection(wb).count)
        let p = overlap / Double(wb.count)
        let r = overlap / Double(wa.count)
        return (p + r) > 0 ? (2 * p * r) / (p + r) : 0
    }

    private static func authorsMeaningfullyDisagree(local: Metadata, candidate: Metadata) -> Bool {
        let localCreators = local.authors + (local[.collaboration].isEmpty ? [] : [local[.collaboration]])
        let candCreators = candidate.authors + (candidate[.collaboration].isEmpty ? [] : [candidate[.collaboration]])
        guard !localCreators.isEmpty, !candCreators.isEmpty else { return false }
        let matched = localCreators.contains { lc in
            candCreators.contains { cc in PublicIdentifier.authorMatches(lc, cc) }
        }
        if matched { return false }
        // Also check Particle Data Group <-> PDG equivalence
        let localPDG = localCreators.contains { $0.localizedCaseInsensitiveContains("particle data group") || $0.caseInsensitiveCompare("PDG") == .orderedSame }
        let candPDG = candCreators.contains { $0.localizedCaseInsensitiveContains("particle data group") || $0.caseInsensitiveCompare("PDG") == .orderedSame }
        if localPDG && candPDG { return false }
        return true
    }

    private static func normalizeEdition(_ text: String) -> String {
        let lower = text.lowercased()
        let map = [("first", "1"), ("1st", "1"), ("second", "2"), ("2nd", "2"), ("third", "3"), ("3rd", "3"), ("fourth", "4"), ("4th", "4"), ("fifth", "5"), ("5th", "5")]
        for (word, digit) in map where lower.contains(word) { return digit }
        if let range = lower.range(of: #"\d+"#, options: .regularExpression) { return String(lower[range]) }
        return ""
    }

    private static func routeLabel(_ route: QueryRoute) -> String {
        switch route {
        case .exactIdentifier(let f, let v): return f.label + " " + v
        case .isbn(let v): return "ISBN " + v
        default: return "query"
        }
    }

    private static func fieldLabel(_ route: QueryRoute) -> String {
        switch route {
        case .exactIdentifier(let f, _): return f.label
        case .isbn: return "ISBN"
        default: return "record"
        }
    }
}

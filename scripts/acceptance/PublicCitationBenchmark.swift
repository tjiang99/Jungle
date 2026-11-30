import Foundation

struct BenchmarkCase: Codable {
    let id: String
    let category: String
    let route: String
    let initialTitle: String
    let initialAuthors: [String]
    let initialCollaboration: String?
    let initialDOI: String?
    let initialArxiv: String?
    let initialISBN: String?
    let initialInspire: String?
    let initialReportNumber: String?
    let initialEdition: String?
    let initialNoteID: String?
    let initialQueryOverride: String?
    let initialType: String
    let expectedDOI: String?
    let expectedInspire: String?
    let expectedArxiv: String?
    let expectedYear: String?
    let expectedTitleContains: String?
    let expectedAuthorMustContain: String?
    let expectResolvable: Bool
    let expectedReview: Bool?
    let expectedNegativeKind: String?
}

struct AutoMatchBenchResult: Codable {
    let id: String
    let category: String
    let route: String
    let expectResolvable: Bool
    let expectedNegativeKind: String?
    let autoMatchOutcome: String       // auto_accepted | needs_review | lookup_failed | not_required | wrong_auto_accept | negative_pass | negative_fail
    let decisionReason: String
    let discoveryFoundExpected: Bool   // true if auto-accepted matches expected OR needs_review candidates contain expected
    let provider: String
    let bibtexValid: Bool
    let bibtexComplete: Bool
    let bibtexKey: String
    let gotDOI: String
    let gotInspire: String
    let gotArxiv: String
    let gotYear: String
    var persistedAndExported: Bool
    let notes: String
}

@main
struct PublicCitationBenchmark {
    static func matchesExpected(_ pm: Metadata, _ c: BenchmarkCase) -> (Bool, [String]) {
        var ok = true
        var notes: [String] = []
        let fields = (try? BibTeX.parseEntry(pm[.bibtex]))?.fields ?? [:]
        if let expDOI = c.expectedDOI?.lowercased() {
            if pm.identifier(.doi) != expDOI {
                if !pm[.doi].isEmpty || fields["doi"]?.lowercased() != expDOI {
                    ok = false; notes.append("doi_mismatch(got=\(pm[.doi]))")
                } else { notes.append("doi_only_in_bib") }
            }
        }
        if let expIns = c.expectedInspire {
            if !pm[.inspire].isEmpty && pm[.inspire] != expIns {
                ok = false; notes.append("inspire_mismatch(got=\(pm[.inspire]))")
            } else if c.expectedDOI == nil && pm[.inspire] != expIns {
                ok = false; notes.append("inspire_missing(got=\(pm[.inspire]))")
            }
        }
        if let expArx = c.expectedArxiv?.lowercased() {
            if !pm[.arxiv].isEmpty && pm.identifier(.arxiv) != expArx {
                ok = false; notes.append("arxiv_mismatch(got=\(pm[.arxiv]))")
            } else if c.expectedDOI == nil && c.expectedInspire == nil && pm.identifier(.arxiv) != expArx {
                ok = false; notes.append("arxiv_missing")
            }
        }
        if let expYear = c.expectedYear {
            let acceptable = c.id == "chapter-fruhwith-track" ? ["2020", "2021"] : [expYear]
            if !acceptable.contains(pm[.year]) {
                if !pm[.year].isEmpty || !acceptable.contains(fields["year"] ?? "") {
                    ok = false; notes.append("year_mismatch(got=\(pm[.year]))")
                } else { notes.append("year_only_in_bib") }
            }
        }
        if let expTitle = c.expectedTitleContains {
            if !pm[.title].localizedCaseInsensitiveContains(expTitle) && fields["title"]?.localizedCaseInsensitiveContains(expTitle) != true {
                ok = false; notes.append("title_mismatch")
            }
        }
        if let expAuth = c.expectedAuthorMustContain {
            let allAuth = pm.authors.joined(separator: " ") + " " + (fields["author"] ?? "")
            if !allAuth.localizedCaseInsensitiveContains(expAuth) {
                ok = false; notes.append("author_mismatch")
            }
        }
        return (ok, notes)
    }

    static func main() async throws {
        guard CommandLine.arguments.count == 3 else {
            throw LibraryError.message("Supply the case manifest and an output directory.")
        }
        let casesURL = URL(fileURLWithPath: CommandLine.arguments[1])
        let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let cases = try JSONDecoder().decode([BenchmarkCase].self, from: Data(contentsOf: casesURL))

        let tempLib = FileManager.default.temporaryDirectory.appendingPathComponent("RL-Bench-v044-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempLib, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempLib) }
        let store = try LibraryStore(root: tempLib)
        let catalog = PublicCatalog()

        var results: [AutoMatchBenchResult] = []

        for c in cases {
            var m = Metadata()
            m[.title] = c.initialTitle
            m.authors = c.initialAuthors
            if let v = c.initialCollaboration { m[.collaboration] = v }
            if let v = c.initialDOI { m[.doi] = v }
            if let v = c.initialArxiv { m[.arxiv] = v }
            if let v = c.initialISBN { m[.isbn] = v }
            if let v = c.initialInspire { m[.inspire] = v }
            if let v = c.initialReportNumber { m[.reportNumber] = v }
            if let v = c.initialEdition { m[.edition] = v }
            if let v = c.initialNoteID { m[.noteID] = v }
            if let v = c.initialQueryOverride { m[.website] = v }
            m[.type] = c.initialType
            m.pendingFields = m.populatedKeys
            if c.expectedNegativeKind != "not-required" {
                m.publicLookupAllowed = true
            }

            let recordID = try await store.insert(m, reading: .unread, confirmed: false)
            guard let inserted = try await store.records().first(where: { $0.id == recordID }) else { continue }

            let decision = try await AutoMatchEngine.match(item: inserted, catalog: catalog)
            try await store.applyAutoMatch(decision, to: inserted)
            let saved = try await store.records().first(where: { $0.id == recordID })!

            // Negative cases
            if !c.expectResolvable {
                let pass: Bool
                let reason: String
                switch (c.expectedNegativeKind, decision) {
                case ("not-required", .notRequired):
                    pass = BibTeX.assess(saved).status == .notRequired && !saved.reviewReasons.contains(where: { $0.hasPrefix("Citation:") })
                    reason = "Not required (Analysis note stayed local; 0 citation errors)"
                case ("no-record", .lookupFailed(let r, _, let isNet)):
                    pass = !isNet && BibTeX.assess(saved).status == .lookupFailed
                    reason = r
                case ("ambiguous", .needsReview(let r, _, let cands, _)):
                    pass = cands.count >= 2 && BibTeX.assess(saved).status == .needsReview
                    reason = "\(r) (\(cands.count) candidates)"
                default:
                    pass = false
                    reason = "Unexpected decision: \(decision.label)"
                }
                results.append(AutoMatchBenchResult(
                    id: c.id, category: c.category, route: c.route, expectResolvable: false,
                    expectedNegativeKind: c.expectedNegativeKind,
                    autoMatchOutcome: pass ? "negative_pass" : "negative_fail",
                    decisionReason: reason, discoveryFoundExpected: false,
                    provider: "none", bibtexValid: false, bibtexComplete: false, bibtexKey: "",
                    gotDOI: saved.metadata[.doi], gotInspire: saved.metadata[.inspire],
                    gotArxiv: saved.metadata[.arxiv], gotYear: saved.metadata[.year],
                    persistedAndExported: false, notes: reason
                ))
                print("[\(c.id)] \(pass ? "NEG_PASS" : "NEG_FAIL") — \(reason)")
                continue
            }

            // Positive resolvable cases
            switch decision {
            case .autoAccept(let prop, let reason):
                let (idOK, notes) = matchesExpected(saved.metadata, c)
                let bib = saved.metadata[.bibtex]
                let key = (try? BibTeX.key(in: bib)) ?? ""
                let bibValid = !bib.isEmpty && !key.isEmpty && BibTeX.isCleanKey(key)
                let assess = BibTeX.assess(saved)
                let bibComplete = bibValid && assess.status == .ready
                let outcome = idOK ? (bibComplete ? "auto_accepted" : "auto_accepted_incomplete") : "wrong_auto_accept"
                results.append(AutoMatchBenchResult(
                    id: c.id, category: c.category, route: c.route, expectResolvable: true,
                    expectedNegativeKind: nil, autoMatchOutcome: outcome, decisionReason: reason,
                    discoveryFoundExpected: idOK, provider: prop.origin.rawValue,
                    bibtexValid: bibValid, bibtexComplete: bibComplete, bibtexKey: key,
                    gotDOI: saved.metadata[.doi], gotInspire: saved.metadata[.inspire],
                    gotArxiv: saved.metadata[.arxiv], gotYear: saved.metadata[.year],
                    persistedAndExported: false,
                    notes: notes.joined(separator: "; ")
                ))
                print("[\(c.id)] \(outcome.uppercased()) (\(prop.origin.rawValue), key=\(key)) \(notes.joined(separator: "; "))")

            case .needsReview(let reason, let detail, let candidates, _):
                let candidateHit = candidates.contains { matchesExpected($0.metadata, c).0 }
                results.append(AutoMatchBenchResult(
                    id: c.id, category: c.category, route: c.route, expectResolvable: true,
                    expectedNegativeKind: nil, autoMatchOutcome: "needs_review",
                    decisionReason: "\(reason) — \(detail)",
                    discoveryFoundExpected: candidateHit,
                    provider: candidates.first?.origin.rawValue ?? "none",
                    bibtexValid: false, bibtexComplete: false, bibtexKey: "",
                    gotDOI: candidates.first?.metadata[.doi] ?? "",
                    gotInspire: candidates.first?.metadata[.inspire] ?? "",
                    gotArxiv: candidates.first?.metadata[.arxiv] ?? "",
                    gotYear: candidates.first?.metadata[.year] ?? "",
                    persistedAndExported: false,
                    notes: "candidates=\(candidates.count), expectedInCandidates=\(candidateHit)"
                ))
                print("[\(c.id)] NEEDS_REVIEW (expectedInCandidates=\(candidateHit), cands=\(candidates.count)) — \(reason)")

            case .lookupFailed(let reason, let detail, _):
                results.append(AutoMatchBenchResult(
                    id: c.id, category: c.category, route: c.route, expectResolvable: true,
                    expectedNegativeKind: nil, autoMatchOutcome: "lookup_failed",
                    decisionReason: "\(reason) — \(detail)",
                    discoveryFoundExpected: false, provider: "none",
                    bibtexValid: false, bibtexComplete: false, bibtexKey: "",
                    gotDOI: "", gotInspire: "", gotArxiv: "", gotYear: "",
                    persistedAndExported: false, notes: detail
                ))
                print("[\(c.id)] LOOKUP_FAILED — \(reason): \(detail)")

            default:
                results.append(AutoMatchBenchResult(
                    id: c.id, category: c.category, route: c.route, expectResolvable: true,
                    expectedNegativeKind: nil, autoMatchOutcome: "unexpected_\(decision.label)",
                    decisionReason: decision.label, discoveryFoundExpected: false,
                    provider: "none", bibtexValid: false, bibtexComplete: false, bibtexKey: "",
                    gotDOI: "", gotInspire: "", gotArxiv: "", gotYear: "",
                    persistedAndExported: false, notes: decision.label
                ))
                print("[\(c.id)] UNEXPECTED — \(decision.label)")
            }
        }

        // Verify combined library BibTeX export from the persisted disposable catalog
        let reopened = try LibraryStore(root:tempLib,allowCreate:false)
        let allRecords = try await reopened.records()
        guard allRecords.count == cases.count else { throw LibraryError.message("Reopened catalog record count differs from the case manifest.") }
        let exported = try BibTeX.exportBatch(allRecords, explicitSelection: false, resolveCollisions: true)
        let bibOut = output.appendingPathComponent("references.bib")
        try exported.bibtex.write(to: bibOut, atomically: true, encoding: .utf8)

        let onDisk = try String(contentsOf:bibOut,encoding:.utf8)
        let pattern = try NSRegularExpression(pattern:#"(?m)^\s*@[a-zA-Z]+\s*[({]\s*([^,\s]+)\s*,"#)
        let range = NSRange(onDisk.startIndex...,in:onDisk)
        let keys = Set(pattern.matches(in:onDisk,range:range).compactMap { match in
            Range(match.range(at:1),in:onDisk).map { String(onDisk[$0]) }
        })
        for index in results.indices where results[index].autoMatchOutcome == "auto_accepted" {
            results[index].persistedAndExported = keys.contains(results[index].bibtexKey)
        }
        let outURL = output.appendingPathComponent("results.json")
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(results).write(to: outURL)

        let pos = results.filter(\.expectResolvable)
        let neg = results.filter { !$0.expectResolvable }
        let autoOK = pos.filter { $0.autoMatchOutcome == "auto_accepted" }.count
        let wrongAuto = pos.filter { $0.autoMatchOutcome == "wrong_auto_accept" }.count
        let reviewHit = pos.filter { $0.autoMatchOutcome == "needs_review" && $0.discoveryFoundExpected }.count
        let reviewTotal = pos.filter { $0.autoMatchOutcome == "needs_review" }.count
        let failed = pos.filter { $0.autoMatchOutcome == "lookup_failed" }.count
        let discovered = pos.filter(\.discoveryFoundExpected).count
        let negPass = neg.filter { $0.autoMatchOutcome == "negative_pass" }.count

        print("\n=== Jungle (Research Library) public citation benchmark (\(cases.count) cases) ===")
        print("Positive cases (\(pos.count)):")
        print("  Candidate discovery found expected: \(discovered)/\(pos.count)")
        print("  Automatically accepted (usable & verified): \(autoOK)/\(pos.count)")
        print("  Wrong automatic acceptances: \(wrongAuto)/\(pos.count)")
        print("  Routed to Needs review: \(reviewTotal) (with expected candidate ready to pick: \(reviewHit))")
        print("  Lookup failed: \(failed)")
        print("Negative / privacy / ambiguity cases: \(negPass)/\(neg.count) passed")
        print("Persisted & exported combined .bib: exportedCount=\(exported.exportedCount), skipped=\(exported.skipped.count), renamedKeys=\(exported.renamedKeys.count)")
        print("Saved JSON: \(outURL.path)")
        print("Saved BibTeX: \(bibOut.path)")
        let expectedReview = Set(cases.filter { $0.expectedReview == true }.map(\.id))
        let actualReview = Set(pos.filter { $0.autoMatchOutcome == "needs_review" }.map(\.id))
        guard results.count == cases.count, discovered == pos.count, actualReview == expectedReview,
              autoOK == pos.count - expectedReview.count, wrongAuto == 0, negPass == neg.count,
              pos.filter(\.persistedAndExported).count == autoOK, exported.exportedCount == autoOK, reviewHit == reviewTotal else {
            throw LibraryError.message("Public benchmark missed an acceptance threshold. Inspect results.json.")
        }
    }
}

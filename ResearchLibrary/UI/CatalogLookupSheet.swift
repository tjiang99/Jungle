import SwiftUI

struct CatalogLookupSheet: View {
    @ObservedObject var model: Workspace
    let item: Material
    @State private var query: String
    @State private var authors: String
    @State private var results: [CatalogProposal] = []
    @State private var proposal: CatalogProposal?
    @State private var selected: Set<String> = []
    @State private var status = "Ready"
    @State private var statusKind: CitationStatus?
    @State private var loading = false
    @State private var pdfEvidence = ""
    @State private var job: Task<Void, Never>?
    @State private var transientConsent = false
    @State private var canFallbackToTitle = false
    @State private var canRetry = false

    init(model: Workspace, item: Material) {
        self.model = model; self.item = item
        let m = item.metadata
        if m.workflow == .analysis || PublicIdentifier.isInternalMetadata(m) {
            // Privacy guard: never auto-prefill internal note titles or IDs.
            _query = State(initialValue: "")
            _authors = State(initialValue: "")
        } else {
            let exact = PublicIdentifier.options(m, includePending: true).first { $0.field != .title }
            let value = exact.map { $0.field == .inspire ? "INSPIRE " + $0.value : $0.value }
            _query = State(initialValue: value ?? [m[.title], m[.isbn], m[.website]].first(where: { !$0.isEmpty }) ?? "")
            if !m.authors.isEmpty {
                _authors = State(initialValue: m.authors.prefix(3).joined(separator: "; "))
            } else {
                _authors = State(initialValue: m[.collaboration])
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Find reference online").font(.title2.bold())
                Spacer()
                if let kind = statusKind {
                    Label(kind.rawValue, systemImage: kind.symbol)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(badgeColor(kind).opacity(0.14), in: Capsule())
                        .foregroundStyle(badgeColor(kind))
                }
            }

            if item.metadata.workflow == .analysis {
                Label("This document is an Analysis note. Its identification and citation tools are local.", systemImage: "lock.shield")
                    .font(.caption).foregroundStyle(.orange)
            }

            TextField("Public title, DOI, arXiv, ISBN, INSPIRE ID, report number, or publication URL", text: $query)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("referenceQuery")
                .onSubmit(search)
            TextField("Authors or collaboration (optional for exact identifiers)", text: $authors)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("referenceAuthors")
                .onSubmit(search)

            if item.metadata.publicLookupAllowed == true {
                Text("Online lookup enabled for this material. Only the query above is sent to public bibliography services.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Search sends only the public query above to INSPIRE-HEP, Crossref, DataCite, arXiv, or Open Library. Clicking Search authorizes this lookup.").font(.caption).foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button(exactInput ? "Look Up Identifier" : "Search Public Sources", action: search)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("searchPublic")
                    .disabled(PublicIdentifier.isInternalMetadata(item.metadata) || loading || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if loading {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { job?.cancel(); loading = false; status = "Cancelled" }
                }
                Text(status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }

            if canFallbackToTitle && !loading {
                HStack(spacing: 10) {
                    Button("Search by Title & Authors Instead") { fallbackToTitleSearch() }
                    Button("Generate Local BibTeX…") {
                        model.lookupItem = nil
                        model.repair = RepairRequest(items: [item], mode: .generate)
                    }
                    Button("Enter BibTeX Manually…") {
                        model.lookupItem = nil
                        model.edit(item, section: "Citation")
                    }
                }.font(.callout)
            } else if canRetry && !loading {
                HStack(spacing: 10) {
                    Button("Retry Search", action: search)
                    Button("Enter BibTeX Manually…") {
                        model.lookupItem = nil
                        model.edit(item, section: "Citation")
                    }
                }.font(.callout)
            }

            if !pdfEvidence.isEmpty {
                DisclosureGroup("Compare with local PDF evidence") {
                    ScrollView {
                        Text(pdfEvidence).font(.caption).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 110)
                }
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let p = proposal {
                        reviewView(p)
                    } else if !results.isEmpty {
                        candidateListView
                    } else if !loading && statusKind == .lookupFailed {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("No matching online record was found.").font(.headline)
                            Text("You can edit the query above, try an exact DOI/arXiv/ISBN from the PDF, generate local BibTeX from confirmed fields, or paste BibTeX manually.").font(.callout).foregroundStyle(.secondary)
                            HStack(spacing: 10) {
                                Button("Generate Local BibTeX…") {
                                    model.lookupItem = nil
                                    model.repair = RepairRequest(items: [item], mode: .generate)
                                }
                                Button("Edit BibTeX Manually…") {
                                    model.lookupItem = nil
                                    model.edit(item, section: "Citation")
                                }
                            }
                        }.padding(.vertical, 6)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Button("Close") { job?.cancel(); model.lookupItem = nil }.keyboardShortcut(.cancelAction)
                if proposal != nil && results.count > 1 {
                    Button("Back to Matches (\(results.count))") {
                        proposal = nil
                        status = "Compare candidates and select the exact work."
                        statusKind = .needsReview
                    }
                }
                Spacer()
                if let p = proposal {
                    Button("Apply Selected") { apply(p) }
                        .buttonStyle(.borderedProminent)
                        .disabled(selected.isEmpty || loading)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(18)
        .frame(minWidth: 520, idealWidth: 700, minHeight: 460, idealHeight: 610)
        .onDisappear { job?.cancel() }
        .task {
            guard let url = model.store?.pdfURL(for: item) else { return }
            pdfEvidence = await Task.detached { EditionEvidence.read(url) }.value
        }
    }

    @ViewBuilder
    private var candidateListView: some View {
        ForEach(results) { p in
            let m = p.metadata
            Button { complete(p) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        ScientificTitle(value: m[.title], size: 13).font(.headline).multilineTextAlignment(.leading)
                        Spacer()
                        Text(p.matchConfidence.rawValue)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(confidenceColor(p.matchConfidence).opacity(0.15), in: Capsule())
                            .foregroundStyle(confidenceColor(p.matchConfidence))
                    }
                    let creators = !m.authors.isEmpty
                        ? (m.authors.count > 5 ? m.authors.prefix(4).joined(separator: ", ") + " et al." : m.authors.joined(separator: ", "))
                        : m[.collaboration]
                    if !creators.isEmpty {
                        Text(creators).font(.callout).foregroundStyle(.primary)
                    }
                    let venue = [m[.journal], m[.bookTitle], m[.publisher]].first(where: { !$0.isEmpty }) ?? ""
                    let metaLine = [
                        m[.year],
                        venue,
                        m[.edition].isEmpty ? "" : "Edition " + m[.edition],
                        m.typeName,
                        p.origin.rawValue
                    ].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !metaLine.isEmpty {
                        Text(metaLine).font(.callout).foregroundStyle(.secondary)
                    }
                    let idParts = [
                        m[.doi].isEmpty ? "" : "DOI: " + m[.doi],
                        m[.arxiv].isEmpty ? "" : "arXiv: " + m[.arxiv],
                        m[.inspire].isEmpty ? "" : "INSPIRE: " + m[.inspire],
                        m[.isbn].isEmpty ? "" : "ISBN: " + m[.isbn]
                    ].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !idParts.isEmpty {
                        Text(idParts).font(.caption).foregroundStyle(.secondary)
                    }
                    if !p.matchSummary.isEmpty {
                        Text(p.matchSummary).font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("candidate-" + p.candidateIdentifier)
            .disabled(loading)
            Divider()
        }
    }

    @ViewBuilder
    private func reviewView(_ p: CatalogProposal) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Review fields from " + p.origin.rawValue).font(.headline)
                Spacer()
                if !p.matchSummary.isEmpty {
                    Text(p.matchSummary).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let note = p.citationNote {
                Label(note, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
            }
            if let conflict = p.discrepancy {
                Label(conflict, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange).textSelection(.enabled)
            }
            if let warning = p.bibliographyWarning {
                Label(warning + " You can edit BibTeX or generate a local entry after saving.", systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.orange)
            }
            if p.keys(for: item.metadata).isEmpty {
                Text("All retrieved fields already match the saved record.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(p.keys(for: item.metadata), id: \.self) { key in
                let old = p.value(key, in: item.metadata)
                let replacingBib = key == "bibtex" && !old.isEmpty
                Toggle(isOn: Binding(get: { selected.contains(key) }, set: { on in
                    if on { selected.insert(key) } else { selected.remove(key) }
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(Field(rawValue: key)?.label ?? "Authors").font(.headline)
                            if replacingBib {
                                Text("Replaces existing saved BibTeX").font(.caption).foregroundStyle(.orange)
                            }
                        }
                        if !old.isEmpty {
                            if key == "title" || key == "sourceTitle" {
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    Text("Saved ·").font(.caption).foregroundStyle(.secondary)
                                    ScientificTitle(value: old, size: 11).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                                }
                            } else {
                                Text("Saved · " + old).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            }
                        }
                        if key == "bibtex" {
                            Text(p.value(key, in: p.metadata))
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                        } else if key == "title" || key == "sourceTitle" {
                            ScientificTitle(value: p.value(key, in: p.metadata), size: 13).textSelection(.enabled)
                        } else {
                            Text(p.value(key, in: p.metadata)).textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }

    private var exactInput: Bool {
        if case .exact? = try? DiscoveryQuery.parse(query, authors: authors) { return true }
        return false
    }

    private func search() {
        job?.cancel()
        do {
            let parsed = try DiscoveryQuery.parse(query, authors: authors)
            transientConsent = true
            proposal = nil; results = []
            canFallbackToTitle = false; canRetry = false
            status = "Searching public bibliography providers…"; statusKind = nil; loading = true
            job = Task {
                defer { loading = false }
                do {
                    let catalog = PublicCatalog()
                    guard let store = model.store else { throw DisclosureError.unavailable }
                    let evidence = try await store.lookupEvidence(for: item)
                    let discovery = try await catalog.discover(query: query, authors: authors, localMetadata: evidence)
                    try Task.checkCancellation()
                    results = discovery.candidates
                    switch discovery.outcome {
                    case .exact(let match):
                        let completed = try await catalog.complete(match)
                        try Task.checkCancellation()
                        await show(completed)
                    case .likely(let best, let alts):
                        results = [best] + alts
                        if alts.isEmpty {
                            let completed = try await catalog.complete(best)
                            try Task.checkCancellation()
                            await show(completed)
                        } else {
                            status = "Likely match ranked first · review and select a candidate."
                            statusKind = .needsReview
                        }
                    case .ambiguous(let list):
                        results = list
                        status = "Multiple matches (\(list.count)) · compare year, edition, venue and identifiers."
                        statusKind = .needsReview
                        await persistDiagnostic(.needsReview, reason: "Multiple plausible matches", detail: "\(list.count) matching candidates found for query.", candidates: list)
                    case .unresolved(let reason):
                        status = reason
                        statusKind = .lookupFailed
                        canRetry = discovery.hadNetworkFailure
                        if case .exact = parsed, !item.metadata[.title].isEmpty, item.metadata.workflow != .analysis {
                            canFallbackToTitle = true
                        }
                        await persistDiagnostic(.lookupFailed, reason: discovery.hadNetworkFailure ? "Network or provider failure" : "No provider record", detail: reason)
                    }
                } catch {
                    if !Task.isCancelled { await failed(error) }
                }
            }
        } catch {
            status = error.localizedDescription
            statusKind = .needsReview
        }
    }

    private func fallbackToTitleSearch() {
        let m = item.metadata
        query = m[.title]
        authors = !m.authors.isEmpty ? m.authors.prefix(3).joined(separator: "; ") : m[.collaboration]
        search()
    }

    private func complete(_ p: CatalogProposal) {
        guard transientConsent || item.metadata.publicLookupAllowed == true else { return }
        job?.cancel()
        loading = true; status = "Retrieving verified metadata and BibTeX…"; canRetry = false
        job = Task {
            defer { loading = false }
            do {
                let completed = try await PublicCatalog().complete(p)
                try Task.checkCancellation()
                await show(completed)
            } catch {
                if !Task.isCancelled { await failed(error) }
            }
        }
    }

    @MainActor
    private func show(_ raw: CatalogProposal) async {
        var p = raw.keepingSavedKey(item.metadata)
        if let store = model.store, let existing = try? await store.existingCitationKeys(excluding: item.id) {
            p = p.resolvingKeyCollision(avoiding: existing)
        }
        proposal = p
        selected = p.defaults(for: item.metadata)
        if p.metadata[.bibtex].isEmpty {
            status = "Metadata found · provider BibTeX unavailable (generate local BibTeX after applying)."
            statusKind = .needsReview
        } else {
            status = "Ready · review the selected changes and click Apply Selected."
            statusKind = .ready
        }
    }

    @MainActor
    private func failed(_ error: Error) async {
        if case CatalogFailure.missing = error {
            status = "No provider record · " + error.localizedDescription
            statusKind = .lookupFailed
            if !item.metadata[.title].isEmpty && item.metadata.workflow != .analysis { canFallbackToTitle = true }
            await persistDiagnostic(.lookupFailed, reason: "No provider record", detail: error.localizedDescription)
        } else if case CatalogFailure.ambiguous = error {
            status = "Multiple matches · search by title and authors to compare candidates."
            statusKind = .needsReview
            await persistDiagnostic(.needsReview, reason: "Multiple plausible matches", detail: error.localizedDescription)
        } else {
            status = "Network or provider failure · " + error.localizedDescription
            statusKind = .lookupFailed
            canRetry = true
            await persistDiagnostic(.lookupFailed, reason: "Network or provider failure", detail: error.localizedDescription)
        }
    }

    private func persistDiagnostic(_ kind: CitationStatus, reason: String, detail: String, candidates: [CatalogProposal] = []) async {
        guard let store = model.store, item.metadata[.bibtex].isEmpty else { return }
        if let latest = try? await store.records().first(where: { $0.id == item.id }) {
            try? await store.recordLookupDiagnostic(kind, reason: reason, detail: detail, candidates: candidates, for: latest)
            if let refreshed = try? await store.records() {
                await MainActor.run { model.records = refreshed }
            }
        }
    }

    private func apply(_ p: CatalogProposal) {
        guard let store = model.store else { return }
        loading = true
        Task {
            defer { loading = false }
            do {
                let latest = try await store.records().first(where: { $0.id == item.id }) ?? item
                try await store.applyCatalog(p, selected: selected, to: latest)
                model.records = try await store.records()
                model.lookupItem = nil
            } catch {
                status = error.localizedDescription
            }
        }
    }

    private func badgeColor(_ kind: CitationStatus) -> Color {
        switch kind {
        case .ready: return .green
        case .matching: return .blue
        case .needsReview: return .orange
        case .lookupFailed: return .red
        case .notAuthorized, .notRequired, .approvedAsIs: return .secondary
        }
    }

    private func confidenceColor(_ conf: MatchConfidence) -> Color {
        switch conf {
        case .exact: return .green
        case .likely: return .blue
        case .possible, .ambiguous: return .orange
        }
    }
}

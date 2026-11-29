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
    @State private var loading = false
    @State private var edition = ""
    @State private var job: Task<Void, Never>?
    @State private var transientConsent = false
    init(model: Workspace, item: Material) {
        self.model = model; self.item = item
        let m = item.metadata
        let exact = PublicIdentifier.options(m, includePending: true).first { $0.field != .title }
        let value = exact.map { $0.field == .inspire ? "INSPIRE " + $0.value : $0.value }
        _query = State(initialValue: value ?? [m[.title], m[.isbn], m[.website]].first(where:{ !$0.isEmpty }) ?? "")
        _authors = State(initialValue: m.authors.joined(separator:" "))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Find reference online").font(.title2.bold())
            TextField("Public title, DOI, arXiv, ISBN or publication URL", text: $query).textFieldStyle(.roundedBorder).accessibilityIdentifier("referenceQuery")
            TextField("Authors", text: $authors).textFieldStyle(.roundedBorder).accessibilityIdentifier("referenceAuthors")
            if item.metadata.publicLookupAllowed == true { Text("Online lookup enabled for this material.").font(.caption) }
            else { Text("Search sends the public query shown above to Crossref, INSPIRE or the identifier provider. Clicking Search authorizes this lookup.").font(.caption) }
            HStack {
                Button(exactInput ? "Look Up Identifier" : "Search Public Sources", action: search)
                    .accessibilityIdentifier("searchPublic").disabled(loading)
                Text(status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                if loading { ProgressView().controlSize(.small) }
            }
            if !edition.isEmpty {
                DisclosureGroup("Compare with the local PDF") { ScrollView { Text(edition).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }.frame(maxHeight:120) }
            }
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    if let p = proposal {
                        Text("Review fields from " + p.origin.rawValue).font(.headline)
                        if let note = p.citationNote { Text(note).font(.callout) }
                        if let conflict = p.discrepancy { Text(conflict).font(.callout).textSelection(.enabled) }
                        if let warning = p.bibliographyWarning { Text(warning + " You can generate a citation from confirmed fields.").font(.callout) }
                        ForEach(p.keys(for:item.metadata), id:\.self) { key in
                            Toggle(isOn: Binding(get:{ selected.contains(key) },set:{ on in if on { selected.insert(key) } else { selected.remove(key) } })) {
                                VStack(alignment:.leading) {
                                    Text(Field(rawValue:key)?.label ?? "Authors").font(.headline)
                                    let old = p.value(key,in:item.metadata)
                                    if !old.isEmpty { Text("Saved · " + old).foregroundStyle(.secondary) }
                                    Text(p.value(key,in:p.metadata)).textSelection(.enabled)
                                }
                            }.disabled(key == "bibtex" && !item.metadata[.bibtex].isEmpty)
                        }
                    } else {
                        ForEach(results.indices, id:\.self) { i in
                            let p = results[i], m = p.metadata
                            Button { complete(p) } label: {
                                VStack(alignment:.leading, spacing:3) {
                                    Text(m[.title]).font(.headline)
                                    Text(m.authors.joined(separator:", "))
                                    Text([m[.year],m[.edition].isEmpty ? "" : "Edition " + m[.edition],m.typeName,p.origin.rawValue].filter { !$0.isEmpty }.joined(separator:" · "))
                                    Text([m[.doi],m[.isbn]].filter { !$0.isEmpty }.joined(separator:" · ISBN ")).font(.caption)
                                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityIdentifier("candidate-" + m[.doi]).disabled(loading)
                            Divider()
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            HStack {
                Button("Close") { model.lookupItem = nil }.keyboardShortcut(.cancelAction)
                if proposal != nil && !results.isEmpty { Button("Back to Matches") { proposal = nil; status = "Choose a match" } }
                Spacer()
                if let p = proposal { Button("Apply Selected") { apply(p) }.disabled(selected.isEmpty || loading).keyboardShortcut(.defaultAction) }
            }
        }.padding(18).frame(minWidth:470, idealWidth:655, minHeight:430, idealHeight:570)
        .onDisappear { job?.cancel() }
        .task {
            guard item.metadata.kind == .book, let url = model.store?.pdfURL(for:item) else { return }
            edition = await Task.detached { EditionEvidence.read(url) }.value
        }
    }
    private var exactInput: Bool { if case .exact? = try? DiscoveryQuery.parse(query,authors:authors) { return true }; return false }
    private func search() {
        do {
            let lookup = try DiscoveryQuery.parse(query,authors:authors)
            transientConsent = true
            proposal = nil; results = []; status = "Searching…"; loading = true
            job = Task {
                defer { loading = false }
                do {
                    switch lookup {
                    case .exact(let id):
                        if id.field == .doi && item.metadata.kind == .book {
                            var m = Metadata(); m[.doi] = id.value; m[.type] = MaterialType.book.rawValue
                            show(try await PublicCatalog().complete(CatalogProposal(origin:.crossrefCatalog,metadata:m)))
                        } else { show(try await PublicCatalog().fetch(id)) }
                    case .search(let title,let names,let isbn):
                        results = try await PublicCatalog().candidates(title,authors:names,isbn:isbn)
                        status = results.isEmpty ? "No match · revise the query or use a printed identifier." : results.count == 1 ? "One match · review before applying." : "Multiple matches · compare year, edition and identifiers."
                    }
                } catch { failed(error) }
            }
        } catch { status = "Incomplete draft · " + error.localizedDescription }
    }
    private func complete(_ p: CatalogProposal) {
        guard transientConsent || item.metadata.publicLookupAllowed == true else { return }
        loading = true; status = "Retrieving metadata and citation…"
        job = Task { defer { loading = false }; do { show(try await PublicCatalog().complete(p)) } catch { failed(error) } }
    }
    private func show(_ p: CatalogProposal) {
        let p = p.keepingSavedKey(item.metadata)
        proposal = p; selected = p.defaults(for:item.metadata)
        status = p.metadata[.bibtex].isEmpty ? "Incomplete draft · provider citation unavailable." : "Ready · review the selected changes."
    }
    private func failed(_ error: Error) {
        if case CatalogFailure.missing = error { status = "No match · " + error.localizedDescription }
        else if case CatalogFailure.ambiguous = error { status = "Multiple matches · search by title and authors to compare candidates." }
        else { status = "Provider failure · " + error.localizedDescription }
    }
    private func apply(_ p: CatalogProposal) {
        guard let store = model.store else { return }; loading = true
        Task { defer { loading = false }; do {
            try await store.applyCatalog(p,selected:selected,to:item)
            model.records = try await store.records(); model.lookupItem = nil
        } catch { status = error.localizedDescription } }
    }
}

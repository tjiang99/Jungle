import SwiftUI

struct CatalogLookupSheet: View {
    @ObservedObject var model: Workspace
    let item: Material
    @State private var identifier: PublicIdentifier?
    private var choices: [PublicIdentifier] { PublicIdentifier.options(item.metadata, includePending: true) }
    init(model: Workspace, item: Material) {
        self.model = model; self.item = item
        _identifier = State(initialValue: PublicIdentifier.options(item.metadata, includePending: true).first)
    }
    @State private var attempt = 0
    @State private var loading = false
    @State private var proposal: CatalogProposal?
    @State private var selected = Set<String>()
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.bibOnly ? "Fetch BibTeX" : "Fetch public metadata").font(.title2.bold())
            Text(item.displayTitle).lineLimit(3)
            if choices.count > 1 && proposal == nil {
                Picker("Look up", selection: $identifier) {
                    ForEach(choices, id: \.self) { option in Text(option.label).tag(Optional(option)) }
                }.disabled(loading)
            }
            if let identifier {
                Text("Send " + identifier.label + " to INSPIRE-HEP. Fallbacks may use the same public DOI or arXiv ID at Crossref, DataCite, doi.org or arXiv.")
                    .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                if proposal == nil { Text("Look up only material you confirm is public.").font(.callout) }
            } else { Text("Confirm a public identifier or a public title and author in Edit Metadata.") }
            Divider()
            if loading {
                ProgressView("Looking up identifier…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let proposal {
                Text("Proposed fields from " + proposal.origin.rawValue).font(.headline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if proposal.keys(for: item.metadata).isEmpty { Text("Your metadata already matches this record.") }
                        ForEach(proposal.keys(for: item.metadata).filter { !model.bibOnly || $0 == "bibtex" }, id: \.self) { key in
                            Toggle(isOn: Binding(get: { selected.contains(key) }, set: { use in
                                if use { selected.insert(key) } else { selected.remove(key) }
                            })) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(Field(rawValue: key)?.label ?? "Authors").font(.headline)
                                    let old = proposal.value(key, in: item.metadata)
                                    if !old.isEmpty { Text("Saved · " + old).foregroundStyle(.secondary) }
                                    if key == "bibtex", !item.metadata[.citationKey].isEmpty {
                                        Text("Saved citation key · " + item.metadata[.citationKey]).foregroundStyle(.secondary)
                                    }
                                    Text(proposal.value(key, in: proposal.metadata)).textSelection(.enabled)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if let warning = proposal.bibliographyWarning { Text(warning).font(.caption) }
            } else {
                Text("You can review each proposed change before saving it.").foregroundStyle(.secondary)
                Spacer()
            }
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            Divider()
            HStack {
                Spacer()
                Button("Close") { model.lookupItem = nil }.keyboardShortcut(.cancelAction)
                if let proposal {
                    Button("Apply Selected") { save(proposal) }.disabled(selected.isEmpty || model.busy)
                        .keyboardShortcut(.defaultAction)
                } else if !loading && identifier != nil {
                    Button("Look Up Identifier") { loading = true; error = nil; attempt += 1 }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }.padding(18).frame(minWidth: 380, idealWidth: 620, maxWidth: .infinity,
                            minHeight: 300, idealHeight: 490, maxHeight: .infinity)
        .task(id: attempt) {
            guard attempt > 0, let identifier else { return }
            defer { loading = false }
            do {
                let proposed = try await PublicCatalog().fetch(identifier)
                try Task.checkCancellation()
                selected = proposed.defaults(for: item.metadata).filter { !model.bibOnly || $0 == "bibtex" }
                proposal = proposed
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    private func save(_ proposal: CatalogProposal) {
        guard let store = model.store, !model.busy else { return }
        model.busy = true
        Task {
            defer { model.busy = false }
            do {
                try await store.applyCatalog(proposal, selected: selected, to: item)
                model.records = try await store.records()
                model.lookupItem = nil
            } catch { self.error = error.localizedDescription }
        }
    }
}

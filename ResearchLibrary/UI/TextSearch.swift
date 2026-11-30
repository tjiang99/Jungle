import SwiftUI

struct SearchRequest: Identifiable {
    let id = UUID()
    var document: UUID?
}

struct ReaderTarget: Equatable {
    let document: UUID
    let page: Int
    let token = UUID()
}

extension Workspace {
    func refreshTextIndex() {
        indexTask?.cancel()
        guard let store, let catalogID else { return }
        let index = FullTextIndex(catalog:catalogID,root:store.root)
        let items = records
        if textIndex != index { indexCoverage = nil }
        textIndex = index
        indexError = nil
        indexing = true
        indexTask = Task.detached(priority: .utility) { [weak self] in
            do {
                let result = try index.update(items, store: store)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.textIndex == index else { return }
                    self.indexCoverage = result
                    self.indexRevision += 1
                    self.indexing = false
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.textIndex == index else { return }
                    self.indexError = error.localizedDescription
                    self.indexing = false
                }
            }
        }
    }

    func openHit(_ hit: TextHit) {
        guard records.contains(where:{ $0.id == hit.document && !$0.deleted }) else { return }
        searchRequest = nil
        scope = .all
        filters = CatalogFilters()
        search = ""
        selectedID = hit.document
        readerTarget = ReaderTarget(document:hit.document,page:hit.page)
    }
}

struct TextSearchSheet: View {
    @ObservedObject var model: Workspace
    let request: SearchRequest
    @State private var query = ""
    @State private var hits: [TextHit] = []
    @State private var failure: String?
    @State private var searching = false
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(request.document == nil ? "Search library text" : "Find in PDF").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField("Search words",text:$query).textFieldStyle(.roundedBorder).focused($focused)
                .accessibilityIdentifier("fullTextQuery")
            if let error = failure ?? model.indexError {
                Text(error).foregroundStyle(.secondary)
                Button("Retry indexing") { model.refreshTextIndex() }
            } else if model.indexing {
                HStack { ProgressView().controlSize(.small); Text("Indexing local documents…") }
            } else if let coverage = model.indexCoverage, coverage.imageOnly + coverage.unreadable > 0 {
                Text("\(coverage.imageOnly) image-only · \(coverage.unreadable) unavailable PDFs").font(.caption).foregroundStyle(.secondary)
            }
            if !hits.isEmpty {
                let titles = Dictionary(uniqueKeysWithValues:model.records.filter { !$0.deleted }.map { ($0.id,$0.displayTitle) })
                List(hits) { hit in
                    if let title = titles[hit.document] {
                        Button { model.openHit(hit) } label: {
                            VStack(alignment:.leading,spacing:4) {
                                ScientificTitle(value: title, size: 13).font(.headline).lineLimit(2)
                                Text(hit.page == 0 ? "Catalog metadata" : "Page \(hit.page)").font(.caption).foregroundStyle(.secondary)
                                Text(hit.snippet).lineLimit(3)
                            }.padding(.vertical,4).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("textHit-\(hit.page)")
                    }
                }
            } else {
                ContentUnavailableView(query.isEmpty ? "Enter search words" : searching || model.indexing ? "Searching…" : "No matching text",
                                       systemImage:"text.magnifyingglass")
            }
        }.padding(18).frame(minWidth:440,idealWidth:600,minHeight:340,idealHeight:440)
        .onAppear { focused = true }
        .task(id: Lookup(query:query, revision:model.indexRevision, index:model.textIndex?.file)) {
            hits = []; failure = nil
            guard let index = model.textIndex, !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { searching = false; return }
            searching = true
            let text = query, document = request.document
            do {
                try await Task.sleep(for:.milliseconds(120))
                let rows = try await Task.detached(priority:.userInitiated) { try index.search(text,document:document) }.value
                try Task.checkCancellation()
                hits = rows.filter { document == nil || $0.page > 0 }
            } catch {
                guard !Task.isCancelled else { return }
                failure = error.localizedDescription
            }
            searching = false
        }
    }

    private struct Lookup: Equatable { let query: String; let revision: Int; let index: URL? }
}

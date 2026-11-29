import SwiftUI

struct LibraryWindow: View {
    @ObservedObject var model: Workspace
    @FocusState private var searching: Bool

    var body: some View {
        Group {
            if let store = model.store {
                NavigationSplitView {
                    sidebar(store: store)
                        .navigationSplitViewColumnWidth(min: 150, ideal: 185, max: 260)
                } content: {
                    catalog.navigationSplitViewColumnWidth(min: 230, ideal: 310, max: 560)
                } detail: {
                    if let item = model.selected {
                        MaterialDetail(model: model, item: item, url: store.pdfURL(for: item)).id(item.id)
                    } else {
                        ContentUnavailableView("Select a reference", systemImage: "doc.text.magnifyingglass",
                                               description: Text("Choose a material to view its PDF and details."))
                    }
                }
                .navigationSplitViewStyle(.balanced)
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Menu { ExportActions(model: model) } label: { Label("Export BibTeX", systemImage: "square.and.arrow.up") }
                            .accessibilityIdentifier("exportMenu")
                        Button { model.edit() } label: { Label("New Reference", systemImage: "square.and.pencil") }
                            .help("New reference (⌘N)").accessibilityIdentifier("newReference")
                        Button { model.importFolder() } label: { Label("Import Folder", systemImage: "folder.badge.plus") }.accessibilityIdentifier("importFolder")
                        Button { model.importPDF() } label: { Label("Import PDF", systemImage: "square.and.arrow.down") }
                            .help("Import PDF (⌘I)").accessibilityIdentifier("importPDF")
                    }
                }
                .dropDestination(for: URL.self) { urls, _ in
                    guard model.batch == nil, model.editor == nil, !model.busy else { return false }
                    model.beginBatch(urls)
                    return true
                }
                .disabled(model.busy)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "books.vertical").font(.system(size: 48, weight: .light)).foregroundStyle(.tint)
                    Text("ResearchLibrary").font(.largeTitle.weight(.semibold))
                    Text("Choose where to keep your references and PDF copies.")
                        .foregroundStyle(.secondary)
                    Button("Choose Library Folder…") { model.chooseLibrary() }
                        .buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 8)
                    Button("Use a Temporary Library") { model.temporaryLibrary() }.buttonStyle(.link)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).disabled(model.busy)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if model.busy { ProgressView().controlSize(.small).padding(10).background(.regularMaterial, in: Capsule()).padding(12) }
        }
        .sheet(isPresented: $model.showTemplate) { TemplateSheet(model: model, text: model.templateText) }
        .sheet(item: $model.batch) { batch in BatchSheet(batch: batch, model: model) }
        .sheet(item: $model.editor) { session in
            MetadataEditor(model: model, session: session).interactiveDismissDisabled(model.busy)
        }
        .alert("ResearchLibrary", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        } message: { Text(model.message ?? "") }
    }

    private func sidebar(store: LibraryStore) -> some View {
        VStack(spacing: 0) {
            List(selection: $model.scope) {
                Section("Library") {
                    scopeRow(.all, "books.vertical")
                    scopeRow(.unreviewed, "checklist")
                }
                Section("Material categories") {
                    ForEach(Category.allCases) { category in scopeRow(.category(category), "folder") }
                }
                Section("Reading status") {
                    ForEach(ReadingState.allCases) { state in scopeRow(.state(state), state.symbol) }
                }
                Section("Collections") {
                    let names = Set(model.records.flatMap(\.metadata.collections)).sorted()
                    if names.isEmpty { Text("No collections").font(.callout).foregroundStyle(.tertiary) }
                    ForEach(names, id: \.self) { name in scopeRow(.collection(name), "folder") }
                }
                Section("Tags") {
                    let tags = Set(model.records.flatMap(\.metadata.tags)).sorted()
                    if tags.isEmpty { Text("No tags").font(.callout).foregroundStyle(.tertiary) }
                    ForEach(tags, id: \.self) { tag in scopeRow(.tag(tag), "tag") }
                }
            }.listStyle(.sidebar)
            Divider()
            Button { model.chooseLibrary() } label: {
                HStack {
                    Image(systemName: "externaldrive")
                    Text(store.root.lastPathComponent).lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }.padding(12).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.secondary).help("Choose library folder")
        }
    }

    private func scopeRow(_ scope: Scope, _ symbol: String) -> some View {
        Label(scope.name, systemImage: symbol)
            .badge(model.records.filter(scope.includes).count)
            .tag(scope)
    }

    private var catalog: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(model.scope?.name ?? "All Materials").font(.title2.bold()).lineLimit(1)
                    Spacer()
                    Menu {
                        Picker("Sort by", selection: $model.ordering) { ForEach(Ordering.allCases, id: \.self) { Text($0.rawValue) } }
                    } label: { Image(systemName: "arrow.up.arrow.down") }
                    .menuStyle(.borderlessButton).fixedSize().help("Sort materials")
                }
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search materials", text: $model.search).textFieldStyle(.plain)
                        .focused($searching).accessibilityIdentifier("catalogSearch")
                    if !model.search.isEmpty {
                        Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear search")
                    }
                }.padding(7).background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
            }.padding(14)
            Divider()
            if model.visible.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: model.records.isEmpty ? "tray" : "magnifyingglass").font(.title).foregroundStyle(.secondary)
                    Text(model.records.isEmpty ? "Your library is empty" : "No matching materials").font(.headline)
                    if model.records.isEmpty { Button("Import PDF…") { model.importPDF() } }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.visible, selection: Binding(get: { model.selectionIDs }, set: model.select)) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.displayTitle).font(.headline).lineLimit(2)
                        let byline = ([item.metadata[.collaboration]].filter { !$0.isEmpty } + item.metadata.authors).joined(separator: " · ")
                        if !byline.isEmpty { Text(byline).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                        HStack(spacing: 6) {
                            Image(systemName: item.reading.symbol)
                            Text(item.reading.rawValue).accessibilityIdentifier("rowReadingState")
                            if !item.metadata[.year].isEmpty { Text("·"); Text(item.metadata[.year]) }
                            Spacer()
                            if item.pdfPath != nil { Image(systemName: "paperclip") }
                        }.font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 5).tag(item.id)
                }.listStyle(.inset)
            }
            Divider()
            Text("\(model.visible.count) \(model.visible.count == 1 ? "material" : "materials")")
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 8)
        }
        .background { Button("Find") { searching = true }.keyboardShortcut("f").hidden() }
    }
}

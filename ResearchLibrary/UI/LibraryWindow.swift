import SwiftUI

struct LibraryWindow: View {
    @ObservedObject var model: Workspace
    @State private var sidebarScope: Scope? = .all
    @State private var listSelection = Set<UUID>()
    @FocusState private var searching: Bool
    @State private var visibility: NavigationSplitViewVisibility = .all

    var body: some View {
        Group {
            if let store = model.store {
                NavigationSplitView(columnVisibility: $visibility) {
                    sidebar(store: store)
                        .navigationSplitViewColumnWidth(min: 165, ideal: 190, max: 260)
                } content: {
                    catalog.navigationSplitViewColumnWidth(min: 230, ideal: 310, max: 560)
                } detail: {
                    if let item = model.selected, item.deleted {
                        ContentUnavailableView { Label("Recently Deleted", systemImage: "trash") } description: { ScientificTitle(value: item.displayTitle, size: 13) } actions: {
                            ManagementActions(model: model, items: model.visible.filter { model.selectionIDs.contains($0.id) })
                        }
                    } else if let item = model.selected {
                        MaterialDetail(model: model, item: item, url: store.pdfURL(for: item)).id(item.id)
                    } else {
                        ContentUnavailableView("Select a reference", systemImage: "doc.text.magnifyingglass",
                                               description: Text("Choose a material to view its PDF and details."))
                    }
                }
                .navigationSplitViewStyle(.balanced)
                .onAppear {
                    switch model.preferences.string(forKey: "libraryColumns") {
                    case "detail": visibility = .detailOnly
                    case "double": visibility = .doubleColumn
                    default: visibility = .all
                    }
                }
                .onChange(of: visibility) { _, value in
                    model.preferences.set(value == .detailOnly ? "detail" : value == .doubleColumn ? "double" : "all", forKey: "libraryColumns")
                }
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Menu {
                            Button("Rescan Library") { model.rescanLibrary() }
                            Button("Back Up or Restore Library…") { model.showRecovery = true }
                            Button("Register Research Directory…") { model.registerDirectory() }
                            Button("Rescan Research Directories") { model.scanDirectories() }.disabled(model.roots.isEmpty)
                            Button("Library Health…") { model.showHealth = true }
                        } label: { Label("Finder Directories", systemImage:"folder.badge.gearshape") }
                        .accessibilityIdentifier("finderDirectories")
                        Button("Connect Obsidian") { model.showConnection = true }.help("Connect Obsidian").accessibilityIdentifier("connectObsidian")
                        Menu { ExportActions(model: model) } label: { Label("Export BibTeX", systemImage: "square.and.arrow.up") }
                            .accessibilityIdentifier("exportMenu")
                        Button { model.edit() } label: { Label("New Reference", systemImage: "square.and.pencil") }
                            .help("New reference (⌘N)").accessibilityIdentifier("newReference")
                        Button { model.importFolder() } label: { Label("Import Directory", systemImage: "folder.badge.plus") }.accessibilityIdentifier("importFolder")
                        Button { model.importPDF() } label: { Label("Import PDF Files", systemImage: "square.and.arrow.down") }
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
                    if let icon = NSApp.applicationIconImage {
                        Image(nsImage: icon).resizable().interpolation(.high).frame(width: 84, height: 84)
                    } else {
                        Image(systemName: "books.vertical").font(.system(size: 48, weight: .light)).foregroundStyle(.tint)
                    }
                    VStack(spacing: 4) {
                        Text("Jungle").font(.largeTitle.weight(.semibold))
                        Text("Research Library").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    }
                    Text("Choose where to keep your references and PDF copies.")
                        .foregroundStyle(.secondary)
                    Button("Open or Create Permanent Library") { model.permanentLibrary() }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                    Button("Choose Library Folder…") { model.chooseLibrary() }
                        .buttonStyle(.bordered)
                    Button("Restore from Backup…") { model.showRecovery = true }
                    Button("Use a Temporary Library") { model.temporaryLibrary() }.buttonStyle(.link)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).disabled(model.busy)
            }
        }
        .onChange(of: model.busy) { _, busy in if !busy && model.pendingLink != nil { model.finishNavigation() } }
        .background(WindowPreferences(name: model.windowPreferenceName))
        .overlay(alignment: .bottomTrailing) {
            if model.busy { ProgressView().controlSize(.small).padding(10).background(.regularMaterial, in: Capsule()).padding(12) }
        }
        .sheet(isPresented: $model.showConnection) { ObsidianSetup(model: model) }
        .sheet(isPresented: $model.showRecovery) { RecoverySheet(model: model) }
        .alert("Allow online lookup for these materials?", isPresented: Binding(get: { !model.lookupGrant.isEmpty }, set: { if !$0 { model.lookupGrant = [] } }), presenting: model.lookupGrant) { items in
            Button("Allow for Selection") { model.setLookupPermission(items, true) }
            Button("Cancel", role: .cancel) {}
        } message: { items in Text("Future searches may send the query you see to public bibliography providers for these " + String(items.count) + " records. PDFs and local metadata stay on this Mac.") }
        .sheet(item:$model.searchRequest) { TextSearchSheet(model:model,request:$0) }
        .sheet(isPresented: $model.showHealth) { LibraryHealth(model:model) }
        .sheet(item:$model.versionsItem) { VersionsSheet(model:model,item:$0) }
        .sheet(item:$model.citationAudit) { CitationAuditSheet(model:model,items:$0.items) }
        .sheet(item: $model.identificationRequest) { IdentificationSheet(model:model, request:$0) }
        .sheet(item: $model.repair) { RepairSheet(model: model, request: $0) }
        .sheet(item: $model.batchCitation) { BatchCitationSheet(model: model, request: $0) }
        .sheet(item: $model.lookupItem) { item in
            CatalogLookupSheet(model: model, item: item)
        }
        .sheet(isPresented: $model.showTemplate) { TemplateSheet(model: model, text: model.templateText) }
        .sheet(item: $model.batch) { batch in BatchSheet(batch: batch, model: model) }
        .sheet(item: $model.editor) { session in
            MetadataEditor(model: model, session: session).interactiveDismissDisabled(model.busy)
        }
        .alert("Upgrade this library?", isPresented: Binding(get: { model.upgradeRequest != nil }, set: { if !$0 { model.upgradeRequest = nil } }),
               presenting: model.upgradeRequest) { request in
            Button("Cancel", role: .cancel) {}
            Button("Back Up and Upgrade") { model.approveUpgrade(request) }
        } message: { request in
            Text("\(request.url.path) uses schema v\(request.version). Jungle will save a verified database copy in Backups, then upgrade the catalog to v4.")
        }
        .confirmationDialog("Move \(model.trashConfirmation.count) selected materials to Recently Deleted?",
                            isPresented: Binding(get: { !model.trashConfirmation.isEmpty }, set: { if !$0 { model.trashConfirmation = [] } }),
                            titleVisibility: .visible, presenting: model.trashConfirmation) { items in
            Button("Move to Recently Deleted", role: .destructive) { model.manage(items, .trash) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("You can restore them from Recently Deleted in the sidebar.") }
        .confirmationDialog("Permanently delete \(model.purgeSelection.count) selected reference(s)?",
                            isPresented: Binding(get: { !model.purgeSelection.isEmpty }, set: { if !$0 { model.purgeSelection = [] } }),
                            titleVisibility: .visible, presenting: model.purgeSelection) { items in
            Button("Delete Permanently", role: .destructive) { model.manage(items, .purge) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Unreferenced managed PDF copies will also be deleted. This action cannot be undone.") }
        .alert("Jungle", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        } message: { Text(model.message ?? "") }
    }

    private func sidebar(store: LibraryStore) -> some View {
        VStack(spacing: 0) {
            List(selection: $sidebarScope) {
                Section("Library") {
                    scopeRow(.all, "books.vertical")
                    scopeRow(.unreviewed, "checklist")
                    scopeRow(.deleted, "trash")
                }
                Section("Workflow") {
                    scopeRow(.workflow(.analysis), "note.text")
                    scopeRow(.workflow(.reference), "books.vertical")
                }
                Section("Material types") {
                    let types = Set(model.records.filter(Scope.all.includes).map(\.metadata.typeName)).sorted()
                    ForEach(types, id: \.self) { name in scopeRow(.type(name), "doc.text") }
                }
                if !model.roots.isEmpty {
                    Section("Finder directories") {
                        ForEach(model.roots) { root in
                            DisclosureGroup {
                                OutlineGroup(CollectionBranch.roots(root.directories), children: \.children) { branch in
                                    scopeRow(.physical(root.id,branch.path), "folder", label: branch.name)
                                }
                            } label: { scopeRow(.physical(root.id,""),"folder",label:root.url.lastPathComponent) }
                        }
                    }
                }
                Section("Reading status") {
                    ForEach(ReadingState.allCases) { state in scopeRow(.state(state), state.symbol) }
                }
                Section("Collections") {
                    let paths = model.records.filter(Scope.all.includes).flatMap(\.metadata.collections)
                    let names = CollectionBranch.roots(paths)
                    if names.isEmpty { Text("No collections").font(.callout).foregroundStyle(.tertiary) }
                    OutlineGroup(names, children: \.children) { branch in
                        scopeRow(.collection(branch.path), "folder", label: branch.name)
                    }
                }
                Section("Tags") {
                    let tags = Set(model.records.filter(Scope.all.includes).flatMap(\.metadata.tags)).sorted()
                    if tags.isEmpty { Text("No tags").font(.callout).foregroundStyle(.tertiary) }
                    ForEach(tags, id: \.self) { tag in scopeRow(.tag(tag), "tag") }
                }
            }.listStyle(.sidebar)
            .onChange(of: model.scope, initial: true) { _, scope in sidebarScope = scope }
            .onChange(of: sidebarScope) { _, scope in
                Task { @MainActor in
                    if sidebarScope == scope, model.scope != scope { model.scope = scope }
                }
            }
            Divider()
            Button { model.chooseLibrary() } label: {
                HStack {
                    Image(systemName: "externaldrive")
                    VStack(alignment: .leading) { Text(LibraryLocation.requiresExplicitSelection(store.root) ? "Temporary library" : "Active library").font(.caption); Text((store.root.path as NSString).abbreviatingWithTildeInPath).font(.caption).lineLimit(2).truncationMode(.middle) }.help((store.root.path as NSString).abbreviatingWithTildeInPath)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }.padding(12).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.secondary).help("Choose library folder")
            if LibraryLocation.requiresExplicitSelection(store.root) {
                Button("Save as Permanent Library") { model.permanentLibrary() }
                    .controlSize(.small)
                    .padding(.bottom, 7)
            }
        }
    }

    private func scopeRow(_ scope: Scope, _ symbol: String, label: String? = nil) -> some View {
        Label {
            Text(label ?? scope.name).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        } icon: { Image(systemName: symbol) }
            .help(label ?? scope.name)
            .badge(model.scopeCounts[scope, default: 0])
            .tag(scope)
    }

    private var catalog: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(model.scope?.name ?? "All Materials").font(.title2.bold()).lineLimit(1)
                    Spacer()
                    if model.scope != .deleted { FilterMenu(model: model) }
                    Menu {
                        Picker("Sort by", selection: $model.ordering) { ForEach(Ordering.allCases, id: \.self) { Text($0.rawValue) } }
                    } label: { Image(systemName: "arrow.up.arrow.down") }
                    .menuStyle(.borderlessButton).fixedSize().help("Sort materials")
                }
                HStack(spacing: 6) {
                    Button { model.searchRequest = SearchRequest() } label: { Image(systemName:"text.magnifyingglass") }
                        .buttonStyle(.plain).help("Search full text (⇧⌘F)").accessibilityLabel("Search full text").accessibilityIdentifier("fullTextSearch")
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
                let trashedOnlyCount = model.scope != .deleted && !model.records.isEmpty && model.records.allSatisfy(\.deleted)
                    ? model.scopeCounts[.deleted, default: 0] : 0
                VStack(spacing: 10) {
                    if trashedOnlyCount > 0 {
                        Image(systemName: "trash").font(.title).foregroundStyle(.secondary)
                        Text("All \(trashedOnlyCount) \(trashedOnlyCount == 1 ? "material is" : "materials are") in Recently Deleted").font(.headline)
                        Text("Open Recently Deleted to inspect or restore them to your library.")
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("Open Recently Deleted") {
                            model.scope = .deleted
                            model.selectedID = model.visible.first?.id
                        }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("openRecentlyDeleted")
                    } else {
                        Image(systemName: model.records.isEmpty ? "tray" : "magnifyingglass").font(.title).foregroundStyle(.secondary)
                        Text(model.scope == .deleted ? "Recently Deleted is empty" : model.records.isEmpty ? "Your library is empty" : "No matching materials").font(.headline)
                        if model.filters != CatalogFilters() { Button("Clear Filters") { model.filters = CatalogFilters() } }
                        if model.records.isEmpty && model.scope != .deleted {
                            Button("Import PDF Files…") { model.importPDF() }
                            Button("Import Directory…") { model.importFolder() }
                            Text("Or drop files and folders here.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.padding(.horizontal, 16).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.visible, selection: $listSelection) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        ScientificTitle(value: item.displayTitle, size: 13).font(.headline).lineLimit(2)
                        let byline = ([item.metadata[.collaboration]].filter { !$0.isEmpty } + item.metadata.authors).joined(separator: " · ")
                        if !byline.isEmpty { Text(byline).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                        HStack(spacing: 6) {
                            Image(systemName: item.reading.symbol)
                            Text(item.reading.rawValue).accessibilityIdentifier("rowReadingState")
                            if !item.metadata[.year].isEmpty { Text("·"); Text(item.metadata[.year]) }
                            Spacer()
                            if item.usesFilename { Text("Unverified filename") }
                            if item.metadata.workflow == .reference {
                                let isMatching = model.matchingIDs.contains(item.id)
                                if isMatching {
                                    ProgressView().controlSize(.mini).help("Matching online bibliographic records…")
                                } else {
                                    let cite = BibTeX.assess(item)
                                    Image(systemName: cite.status.symbol)
                                        .foregroundStyle(citationRowColor(cite.status))
                                        .help("Citation: " + cite.summary)
                                }
                            }
                            if !model.matchingIDs.contains(item.id) && item.needsCitationDecision {
                                Image(systemName: "checklist").help(item.reviewReasons.joined(separator: " · "))
                            }
                            if item.pdfPath != nil || item.location != nil { Image(systemName: "paperclip") }
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 5).contentShape(Rectangle()).tag(item.id)
                }.listStyle(.inset)
                .environment(\.defaultMinListRowHeight, 64)
                .contextMenu(forSelectionType: UUID.self) { ids in
                    ManagementActions(model: model, items: model.visible.filter { ids.contains($0.id) })
                }
            }
            if let prog = model.matchingProgress {
                Divider()
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Matching \(prog.completed)/\(prog.total) · \(prog.autoAccepted) verified · \(prog.needsReview) review")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Button("Cancel") { model.cancelAutoMatch() }
                        .controlSize(.small)
                        .accessibilityIdentifier("cancelAutoMatch")
                }.padding(.horizontal, 14).padding(.vertical, 6).background(.quaternary.opacity(0.35))
            }
            Divider()
            HStack {
                Text("\(model.visible.count) \(model.visible.count == 1 ? "material" : "materials")")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if model.scope != .deleted {
                    if model.selectionIDs.count > 1 {
                        let chosen = model.visible.filter { model.selectionIDs.contains($0.id) }
                        Button("Auto-Match (\(chosen.count))…") {
                            model.batchCitation = BatchCitationRequest(items: chosen)
                        }
                        .controlSize(.small)
                        .accessibilityIdentifier("batchFindReferences")
                    } else {
                        if model.visible.contains(where: { !$0.deleted && $0.metadata.workflow == .reference && !PublicIdentifier.isInternalMetadata($0.metadata) && BibTeX.assess($0).status != .ready }) {
                            Button { model.batchCitation = BatchCitationRequest(items:model.visible) } label: {
                                ViewThatFits(in:.horizontal) {
                                    Text("Auto-Match…").fixedSize()
                                    Image(systemName:"text.magnifyingglass")
                                }
                            }.accessibilityLabel("Auto-Match…")
                            .controlSize(.small)
                            .help("Authorize public references and automatically resolve citations in this view")
                            .accessibilityIdentifier("scopeAutoMatch")
                        }
                    }
                }
                Menu("Import") {
                    Button("Register Research Directory…") { model.registerDirectory() }
                    Button("Rescan Research Directories") { model.scanDirectories() }.disabled(model.roots.isEmpty)
                    Button("Library Health…") { model.showHealth = true }
                    Divider()
                    Button("Import PDF Files…") { model.importPDF() }
                    Button("Import Directory…") { model.importFolder() }
                }.fixedSize().help("Choose files or a directory, or drop them onto the library window")
            }.padding(.horizontal, 14).padding(.vertical, 6)
        }
        .onChange(of: model.selectionIDs, initial: true) { _, ids in listSelection = ids }
        .onChange(of: listSelection) { _, ids in model.select(ids) }
        .background { Button("Filter Catalog") { searching = true }.keyboardShortcut("l").hidden() }
    }

    private func citationRowColor(_ status: CitationStatus) -> Color {
        switch status {
        case .ready: return .green
        case .matching: return .blue
        case .needsReview: return .orange
        case .lookupFailed: return .red
        case .notAuthorized, .notRequired: return .secondary
        }
    }
}

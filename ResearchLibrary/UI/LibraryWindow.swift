import SwiftUI

struct LibraryWindow: View {
    @ObservedObject var model: Workspace
    @SceneStorage("jungle.classificationTargets") private var classifying = false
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
                            Button("Add Folder…") { model.importFolder() }
                            Button("Rescan Research Directories") { model.scanDirectories() }.disabled(model.roots.isEmpty)
                            Button("Library Health…") { model.showHealth = true }
                        } label: { Label("Finder Directories", systemImage:"folder.badge.gearshape") }
                        .accessibilityIdentifier("finderDirectories")
                        Button("Connect Obsidian") { model.showConnection = true }.help("Connect Obsidian").accessibilityIdentifier("connectObsidian")
                        Menu { ExportActions(model: model) } label: { Label("Export BibTeX", systemImage: "square.and.arrow.up") }
                            .accessibilityIdentifier("exportMenu")
                        Button { model.edit() } label: { Label("New Reference", systemImage: "square.and.pencil") }
                            .help("New reference (⌘N)").accessibilityIdentifier("newReference")
                        Button { model.importFolder() } label: { Label("Add Folder", systemImage: "folder.badge.plus") }.accessibilityIdentifier("importFolder")
                        Button { model.importPDF() } label: { Label("Add PDF Files", systemImage: "square.and.arrow.down") }
                            .help("Add PDFs at their Finder locations (⌘I)").accessibilityIdentifier("importPDF")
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
            if let status = model.syncStatus { Text(status).font(.callout).padding(10).background(.regularMaterial, in: Capsule()).padding(12) }
            else if model.busy { ProgressView().controlSize(.small).padding(10).background(.regularMaterial, in: Capsule()).padding(12) }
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
        .sheet(item: $model.moveRequest) { MoveDestinationSheet(model: model, items: $0.items) }
        .sheet(item: $model.customTypeRequest) { CustomMaterialTypeSheet(model: model, request: $0) }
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
        let collectionRoots = CollectionBranch.roots(model.collectionPaths)
        let individualPaths = Set(model.roots.filter(\.isIndividual).map { ($0.baseURL.path as NSString).abbreviatingWithTildeInPath })
        return VStack(spacing: 0) {
            List(selection: $sidebarScope) {
                Section {
                    if model.isSidebarExpanded("section.library") {
                        scopeRow(.all, "books.vertical")

                        DisclosureGroup(isExpanded: model.sidebarExpansionBinding("section.collections")) {
                                ForEach(model.topFolders) { root in
                                    let subdirs = model.folderBranches(root)
                                    if subdirs.isEmpty {
                                        scopeRow(.physical(root.id, ""), "folder", label: root.url.lastPathComponent)
                                    } else {
                                        DisclosureGroup(isExpanded: model.sidebarExpansionBinding("finder." + root.id)) {
                                            ForEach(subdirs) { branch in
                                                SidebarFolderBranch(model: model, rootID: root.id, branch: branch)
                                            }
                                        } label: {
                                            SidebarScopeLabel(model: model, scope: .physical(root.id, ""), symbol: "folder", label: root.url.lastPathComponent)
                                        }
                                        .tag(Scope.physical(root.id, ""))
                                    }
                                }
                            ForEach(collectionRoots) { branch in
                                SidebarCollectionBranch(model: model, branch: branch)
                            }
                            if !individualPaths.isEmpty {
                                DisclosureGroup(isExpanded: model.sidebarExpansionBinding("section.individualFiles")) {
                                    ForEach(CollectionBranch.roots(Array(individualPaths))) { branch in
                                        SidebarIndividualBranch(model: model, branch: branch)
                                    }
                                } label: {
                                    Label("Individual Files", systemImage: "doc").accessibilityIdentifier("individualFilesHeading")
                                }
                            }
                            Button { model.importFolder() } label: {
                                Label("Add Folder…", systemImage: "folder.badge.plus")
                                    .font(.callout).foregroundStyle(.secondary)
                            }.buttonStyle(.plain)
                        } label: {
                            sidebarGroupHeader("Collections", symbol: "folder", key: "section.collections")
                        }
                        DisclosureGroup(isExpanded: $classifying) {
                            ForEach(MaterialType.allCases) { type in
                                Text(type.rawValue).font(.callout)
                                    .modifier(MaterialDrop(model: model, target: .type(type.rawValue)))
                                    .accessibilityIdentifier("dropType-" + type.rawValue)
                            }
                        } label: {
                            Label("Drop to classify", systemImage: "tag").font(.callout)
                        }
                    }
                } header: {
                    sidebarSectionHeader("Library", key: "section.library")
                }

                Section {
                    if model.isSidebarExpanded("section.maintenance") {
                        scopeRow(.unreviewed, "checklist")
                        Button { model.showHealth = true } label: {
                            Label("Library health", systemImage: "heart.text.square")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .badge(model.healthIssueCount)
                        .help("Inspect missing PDFs, directory scans, and linked Obsidian notes")
                        .accessibilityIdentifier("sidebarLibraryHealth")
                        scopeRow(.deleted, "trash")
                    }
                } header: {
                    sidebarSectionHeader("Maintenance", key: "section.maintenance")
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

    private func sidebarSectionHeader(_ title: String, key: String) -> some View {
        let expanded = model.isSidebarExpanded(key)
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                model.setSidebarExpanded(key, !expanded)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 10)
                    .accessibilityHidden(true)
                Text(title)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(expanded ? "expanded" : "collapsed")
        .accessibilityIdentifier("sidebarSection-" + key)
    }

    private func sidebarGroupHeader(_ title: String, symbol: String, key: String) -> some View {
        let expanded = model.isSidebarExpanded(key)
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                model.setSidebarExpanded(key, !expanded)
            }
        } label: {
            Label(title, systemImage: symbol)
                .font(.callout.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(expanded ? "expanded" : "collapsed")
        .accessibilityIdentifier("sidebarSection-" + key)
    }

    private func scopeRow(_ scope: Scope, _ symbol: String, label: String? = nil) -> some View {
        SidebarScopeRow(model: model, scope: scope, symbol: symbol, label: label)
    }

    private var catalog: some View {
        let isFiltered = !model.filters.isEmpty || !model.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        if let subtitle = model.scopeSubtitle {
                            Text(subtitle)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Text(model.scopeTitle)
                            .font(.title2.bold())
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(model.scope?.name ?? "All Materials")
                            .accessibilityIdentifier("activeScopeTitle")
                    }
                    Spacer(minLength: 4)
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
                if model.scope != .deleted {
                    ContextualFilterBar(model: model)
                }
            }.padding(.horizontal, 14).padding(.vertical, 12)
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
                        if isFiltered {
                            Text("No materials in \(model.scopeTitle) match the active filters.")
                                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button("Reset Filters") {
                                model.filters = CatalogFilters()
                                model.search = ""
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("emptyResetFilters")
                        }
                        if model.records.isEmpty && model.scope != .deleted {
                            Button("Add PDF Files…") { model.importPDF() }
                            Button("Add Folder…") { model.importFolder() }
                            Text("Or drop files and folders here.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.padding(.horizontal, 16).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.visible, selection: $listSelection) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        ScientificTitle(value: item.displayTitle, size: 13).font(.headline).lineLimit(2)
                        let byline = item.metadata.displayAuthors.joined(separator: " · ")
                        if !byline.isEmpty { Text(byline).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                        HStack(spacing: 5) {
                            Image(systemName: item.reading.symbol)
                            Text(item.reading.rawValue).accessibilityIdentifier("rowReadingState")
                            Text("·")
                            Text(item.metadata.typeName)
                                .foregroundStyle(item.metadata.kind == .unclassified ? .orange : .secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if item.metadata.workflow != .slides && !item.metadata[.year].isEmpty { Text("·"); Text(item.metadata[.year]) }
                            Spacer(minLength: 4)
                            if item.metadata.workflow != .slides && item.usesFilename { Text("Unverified filename").lineLimit(1) }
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
                    .padding(.vertical, 5).contentShape(Rectangle())
                    .draggable(model.dragPayload(item.id))
                    .tag(item.id)
                }.listStyle(.inset)
                .accessibilityIdentifier("catalogList")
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
                let totalInScope = model.scopedRecords.count
                let countText = isFiltered
                    ? "\(model.visible.count) of \(totalInScope) \(totalInScope == 1 ? "material" : "materials")"
                    : "\(model.visible.count) \(model.visible.count == 1 ? "material" : "materials")"
                Text(countText)
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("catalogCount")
                Spacer()
                if model.scope != .deleted {
                    if model.selectionIDs.count > 1 {
                        let chosen = model.visible.filter { model.selectionIDs.contains($0.id) }
                        let eligible = chosen.filter { $0.metadata.workflow == .reference && !PublicIdentifier.isInternalMetadata($0.metadata) && BibTeX.assess($0).status != .ready }
                        if !eligible.isEmpty {
                            Button("Auto-Match (\(eligible.count))…") {
                                model.batchCitation = BatchCitationRequest(items: eligible)
                            }
                            .controlSize(.small)
                            .accessibilityIdentifier("batchFindReferences")
                        }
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
                    Button("Rescan Research Directories") { model.scanDirectories() }.disabled(model.roots.isEmpty)
                    Button("Library Health…") { model.showHealth = true }
                    Divider()
                    Button("Add PDF Files…") { model.importPDF() }
                    Button("Add Folder…") { model.importFolder() }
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

private struct SidebarScopeLabel: View {
    @ObservedObject var model: Workspace
    let scope: Scope
    let symbol: String
    var label: String? = nil

    private var helpText: String {
        switch scope {
        case .physical(let id, _):
            guard let root = model.roots.first(where: { $0.id == id }) else { return "Move PDFs to folder" }
            let status = root.problem ?? (root.lastSync.map { "Last sync " + $0.formatted() } ?? "Awaiting first sync")
            return "Drop to move PDFs · " + (root.autoSync ? "Auto-sync on" : "Auto-sync off") + " · " + status
        case .collection: return "Drop to add to virtual collection"
        default: return label ?? scope.name
        }
    }

    var body: some View {
        Label {
            Text(label ?? scope.name)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
        }
        .modifier(MaterialDrop(model: model, target: scope))
        .contextMenu {
            if case .physical(let id, let path) = scope, let root = model.roots.first(where: { $0.id == id }) {
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([path.isEmpty ? root.url : root.url.appendingPathComponent(path)]) }
                Button("Sync Now") { model.syncNow(root, relative: path) }
                if path.isEmpty {
                    Toggle("Auto-sync Folder", isOn: Binding(get: { root.autoSync }, set: { _ in model.toggleSync(root) }))
                }
                Divider()
                Button("Remove Folder from Jungle") { model.removeFolder(id, relative: path) }
                    .disabled(model.busy)
            } else if case .collection = scope {
                Button("Sync Now") { model.syncCollection(scope) }.disabled(model.busy)
                Button("Remove Folder from Jungle") { model.removeCollection(scope) }.disabled(model.busy)
            } else if case .individualFolder(let path) = scope {
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                Button("Sync Now") { model.syncCollection(scope) }.disabled(model.busy)
                Button("Remove Folder from Jungle") { model.removeCollection(scope) }.disabled(model.busy)
            }
        }
        .help(helpText)
        .accessibilityIdentifier("sidebarScope-" + (label ?? scope.name))
        .badge(model.scopeCounts[scope, default: 0])
    }
}

private struct SidebarScopeRow: View {
    @ObservedObject var model: Workspace
    let scope: Scope
    let symbol: String
    var label: String? = nil

    var body: some View {
        SidebarScopeLabel(model: model, scope: scope, symbol: symbol, label: label)
            .tag(scope)
    }
}

private struct SidebarCollectionBranch: View {
    @ObservedObject var model: Workspace
    let branch: CollectionBranch

    var body: some View {
        if let children = branch.children, !children.isEmpty {
            DisclosureGroup(isExpanded: model.sidebarExpansionBinding("collection." + branch.path)) {
                ForEach(children) { child in
                    SidebarCollectionBranch(model: model, branch: child)
                }
            } label: {
                SidebarScopeLabel(model: model, scope: .collection(branch.path), symbol: "rectangle.stack", label: branch.name)
            }
            .tag(Scope.collection(branch.path))
        } else {
            SidebarScopeRow(model: model, scope: .collection(branch.path), symbol: "rectangle.stack", label: branch.name)
        }
    }
}

private struct SidebarIndividualBranch: View {
    @ObservedObject var model: Workspace
    let branch: CollectionBranch

    var body: some View {
        let path = branch.path.hasPrefix("~") ? (branch.path as NSString).expandingTildeInPath : "/" + branch.path
        let scope = Scope.individualFolder(path)
        if let children = branch.children, !children.isEmpty {
            DisclosureGroup(isExpanded: model.sidebarExpansionBinding("individual." + path)) {
                ForEach(children) { child in SidebarIndividualBranch(model: model, branch: child) }
            } label: { SidebarScopeLabel(model: model, scope: scope, symbol: "folder", label: branch.name) }
            .tag(scope)
        } else {
            SidebarScopeRow(model: model, scope: scope, symbol: "folder", label: branch.name)
        }
    }
}

private struct SidebarFolderBranch: View {
    @ObservedObject var model: Workspace
    let rootID: String
    let branch: CollectionBranch

    var body: some View {
        if let children = branch.children, !children.isEmpty {
            DisclosureGroup(isExpanded: model.sidebarExpansionBinding("finder." + rootID + "/" + branch.path)) {
                ForEach(children) { child in
                    SidebarFolderBranch(model: model, rootID: rootID, branch: child)
                }
            } label: {
                SidebarScopeLabel(model: model, scope: model.folderScope(rootID, path: branch.path), symbol: "folder", label: branch.name)
            }
            .tag(model.folderScope(rootID, path: branch.path))
        } else {
            SidebarScopeRow(model: model, scope: model.folderScope(rootID, path: branch.path), symbol: "folder", label: branch.name)
        }
    }
}

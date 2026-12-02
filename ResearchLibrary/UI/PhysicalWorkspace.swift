import SwiftUI
import UniformTypeIdentifiers

extension Workspace {
    func performIndexWork(_ operation: @escaping (LibraryStore) async throws -> Void) {
        guard let store, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await operation(store) } catch { message = error.localizedDescription }
            do {
                roots = try await store.researchRoots()
                noteMappings = try await store.mappings()
                scanIssues = try await store.issues()
                records = try await store.records()
                directorySync.configure(self)
            } catch { message = error.localizedDescription }
        }
    }
    func addSources(_ urls: [URL]) {
        performIndexWork { store in
            var selected: Scope?
            var failures = [String]()
            for url in urls {
                do {
                    if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                        let id = try await store.register(url)
                        _ = try await store.syncRoot(id)
                        if let folder = try await store.researchRoots().first(where: { $0.id == id }) {
                            selected = .physical(id, String(url.path.dropFirst(folder.url.path.count + 1)))
                        }
                    } else {
                        let draft = try await store.prepare(url, followOriginal: true)
                        _ = try await store.insert(draft.metadataForReview, reading: .unread, draft: draft, confirmed: false)
                    }
                } catch { failures.append(url.lastPathComponent + " — " + error.localizedDescription) }
            }
            self.noteProblems = try await store.reconcileNotes()
            self.scope = selected ?? .all
            if !failures.isEmpty { self.message = failures.joined(separator: "\n") }
        }
    }

    func syncCollection(_ scope: Scope) {
        let sources = folderRoots.filter { folder in
            guard case .collection(let name) = scope else { return false }
            return folder.collectionAliases.values.contains { PhysicalPath.contains(name, under: $0) || PhysicalPath.contains($0, under: name) }
        }
        if case .collection(let name) = scope, sources.isEmpty,
           records.contains(where: { scope.includes($0) && $0.pdfPath != nil && $0.location == nil }) {
            guard let url = directoryPanel("Sync Folder", message: "Choose the original Finder folder for these older imported copies. Jungle will match their filenames and PDF contents.", start: store?.root.deletingLastPathComponent()) else { return }
            performIndexWork { store in
                let id = try await store.connectCollection(name, to: url)
                _ = try await store.syncRoot(id)
                self.noteProblems = try await store.reconcileNotes(createMissing: false)
            }
            return
        }
        performIndexWork { store in
            let members = try await store.records().filter(scope.includes)
            let ids = Set(members.compactMap { $0.location?.inRegisteredFolder == true ? $0.location?.rootID : nil }).union(sources.map(\.id))
            for id in ids { _ = try await store.syncRoot(id) }
            self.noteProblems = try await store.reconcileNotes(createMissing: false)
        }
    }

    func removeCollection(_ scope: Scope) {
        performIndexWork { store in
            switch scope {
            case .collection(let path):
                try await store.removeCollectionBranch(path)
            case .individualFolder(let path):
                try await store.removeIndividualFolder(URL(fileURLWithPath: path))
            default: return
            }
            self.scope = .all
            let detached = Set(try await store.records().filter { $0.location?.inRegisteredFolder == false }.map(\.id))
            self.noteProblems.removeAll { detached.contains($0.id) }
        }
    }

    func removeFolder(_ rootID: String, relative: String) {
        performIndexWork { store in
            try await store.removeFolder(rootID: rootID, relative: relative)
            self.scope = .all
            let removedIDs = Set(try await store.records().filter { $0.location?.inRegisteredFolder == false }.map(\.id))
            self.noteProblems.removeAll { removedIDs.contains($0.id) }
        }
    }
    func toggleSync(_ root: ResearchRoot) {
        performIndexWork { store in
            try await store.setSetting("sync.enabled." + root.id, root.autoSync ? "0" : "1")
        }
    }

    func syncNow(_ root: ResearchRoot, relative: String = "") {
        performIndexWork { store in
            self.moveWarnings = try await store.recoverMoves()
            _ = try await store.syncRoot(root.id, paths: relative.isEmpty ? nil : [relative])
            let folder = relative.isEmpty ? root.url : root.url.appendingPathComponent(relative)
            for child in try await store.researchRoots() where child.id != root.id && ImportFiles.within(child.url, folder) {
                _ = try await store.syncRoot(child.id)
            }
            self.noteProblems = try await store.reconcileNotes()
        }
    }

    func scanDirectories() {
        performIndexWork { store in
            self.moveWarnings = try await store.recoverMoves()
            try await store.rescan()
            self.noteProblems = try await store.reconcileNotes()
        }
    }
    func directoryPanel(_ prompt: String, message: String, start: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = prompt
        panel.message = message
        panel.directoryURL = start
        return panel.runModal() == .OK ? panel.url?.standardizedFileURL : nil
    }
    func locateRoot(_ root: ResearchRoot) {
        guard
            let target = directoryPanel(
                "Relink Directory",
                message: "Select the moved directory or a restored copy with matching fingerprints.",
                start: root.url.deletingLastPathComponent())
        else { return }
        performIndexWork { store in
            try await store.locateRoot(root, at: target)
            try await store.rescan()
            self.noteProblems = try await store.reconcileNotes()
        }
    }
    func resolveIssue(_ issue: ScanIssue, _ decision: LibraryStore.Decision) {
        performIndexWork { store in
            try await store.resolve(issue, decision: decision)
            try await store.rescan()
            self.noteProblems = try await store.reconcileNotes()
        }
    }
    func relinkPDF(_ item: Material) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.prompt = item.location == nil ? "Index Matching Original" : "Relink PDF"
        panel.message = "Select the original Finder PDF. Jungle will verify its contents."
        panel.directoryURL = folderRoots.first?.url
        guard panel.runModal() == .OK, let url = panel.url else { return }
        performIndexWork { store in
            if item.location == nil {
                try await store.convertManaged(item, to: url)
            } else {
                try await store.relink(item, to: url)
            }
            try await store.rescan()
            self.noteProblems = try await store.reconcileNotes()
        }
    }
    func configureNotes(_ registered: ResearchRoot, automatic: Bool) {
        guard
            let vault = directoryPanel(
                "Select Vault", message: "Select the Obsidian vault root.",
                start: vaultURL ?? store?.root.deletingLastPathComponent()),
            let folder = directoryPanel(
                "Use Notes Folder",
                message:
                    "Select the research subtree inside this vault. The two editable templates will be installed in its Templates folder.",
                start: vault)
        else { return }
        performIndexWork { store in
            try await store.configureNotes(
                root: registered.id, vault: vault, folder: folder, automatic: automatic)
            self.noteProblems = try await store.reconcileNotes()
        }
    }
    func noteAction(_ item: Material, _ action: LibraryStore.NoteAction) {
        performIndexWork { store in
            try await store.associatedNote(item, action: action)
            self.noteProblems = try await store.reconcileNotes()
        }
    }
    func chooseNote(_ item: Material) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "md")!]
        panel.prompt = "Link and Add Identity"
        panel.message =
            "Choose an existing Markdown note. Linking adds the document UUID to its YAML properties."
        if panel.runModal() == .OK, let url = panel.url { noteAction(item, .link(url)) }
    }
    func navigate(_ url: URL) {
        guard let request = NoteFiles.recordID(url) else {
            message = "Unrecognized Jungle document link."
            return
        }
        pendingLink = request
        if !busy, store != nil {
            finishNavigation()
        } else if !busy, let id = request.catalog,
            let path = preferences.string(forKey: "catalog." + id),
            !LibraryLocation.requiresExplicitSelection(URL(fileURLWithPath:path))
        {
            open(URL(fileURLWithPath: path), remember: false)
        } else if !busy {
            message = "Choose the library containing the linked document."
        }
    }
    func finishNavigation() {
        guard !busy, upgradeRequest == nil, let link = pendingLink else { return }
        if let requested = link.catalog, requested != catalogID {
            if let path = preferences.string(forKey: "catalog." + requested), path != store?.root.path,
               !LibraryLocation.requiresExplicitSelection(URL(fileURLWithPath:path)) {
                open(URL(fileURLWithPath: path), remember: false)
            } else {
                message = "Choose the library containing the linked document."
            }
            return
        }
        if records.contains(where: { $0.id == link.id }) {
            reveal(link.id)
            showHealth = false
            NSApp.activate(ignoringOtherApps: true)
            pendingLink = nil
        } else {
            message = "This catalog does not contain the linked document. Choose its library."
        }
    }
}

struct LibraryHealth: View {
    @ObservedObject var model: Workspace
    @State private var automatic = false
    @State private var report: String?
    @State private var testing = false
    @State private var decision: ScanIssue?
    private var active: [Material] { model.records.filter { !$0.deleted } }
    private var missing: [Material] {
        active.filter {
            $0.location?.state == .missing || $0.location?.state == .superseded
                || ($0.pdfPath != nil && $0.location == nil
                    && model.store?.pdfURL(for: $0).map { !FileManager.default.fileExists(atPath: $0.path) }
                        != false)
        }
    }
    private var missingLegacyNotes: [Material] {
        active.filter { item in
            guard item.location == nil, !item.metadata[.notePath].isEmpty else { return false }
            let id = item.metadata[.vault]
            guard let vault = id.hasPrefix("/") ? id : model.preferences.string(forKey: "linkedVault." + id)
            else { return true }
            return (try? VaultNotes.existing(item.metadata[.notePath], in: URL(fileURLWithPath: vault)))
                == nil
        }
    }
    private func count(_ count: Int, _ label: String) -> String {
        String(count) + " " + label + (count == 1 ? "" : "s")
    }
    private var invalid: [Material] {
        active.filter { item in
            let value = item.metadata[.website]
            guard !value.isEmpty else { return false }
            guard let u = URL(string: value), ["http", "https"].contains(u.scheme?.lowercased()),
                u.host != nil
            else { return true }
            return false
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Library Health").font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    let indexed = active.filter { $0.location != nil }
                    Text(
                        [
                            count(indexed.count, "indexed PDF"),
                            count(active.filter { $0.location == nil && $0.pdfPath != nil }.count, "managed PDF"),
                            count(active.filter { !$0.metadata[.notePath].isEmpty }.count, "linked note"),
                        ].joined(separator: " · "))
                    Text(
                        [
                            count(missing.count, "missing PDF"),
                            count(
                                model.noteProblems.filter { $0.detail.contains("missing") }.count
                                    + missingLegacyNotes.count, "missing note"),
                            count(model.scanIssues.count, "file conflict"),
                            count(invalid.count, "invalid website"),
                            String(active.filter { !$0.reviewReasons.isEmpty }.count) + " awaiting review",
                        ].joined(separator: " · ")
                    ).foregroundStyle(.secondary)
                    let copies = Dictionary(
                        grouping: active.compactMap { $0.location?.hash ?? $0.hash }, by: { $0 }
                    ).values.filter { $0.count > 1 }
                    let pendingCopies = model.scanIssues.filter { $0.reason.hasPrefix("Identical bytes") }
                    Text(
                        "\(copies.count) confirmed duplicate groups · \(pendingCopies.count) copies awaiting a decision"
                    ).foregroundStyle(.secondary)
                    Divider()
                    HStack {
                        Button("Test Obsidian Connection") {
                            testing = true
                            Task { report = await model.testNoteConnection(); testing = false }
                        }.disabled(testing)
                        Button("Select Obsidian Vault…") { if model.chooseVault() != nil { report = nil } }
                        if testing { ProgressView().controlSize(.small) }
                    }
                    if let report {
                        Text(report).font(.callout).textSelection(.enabled)
                        let needsHandler = NoteFiles.declaredLinkSchemes.contains { scheme in
                            NSWorkspace.shared.urlForApplication(toOpen: URL(string: scheme + "://open")!)?.standardizedFileURL.path != Bundle.main.bundleURL.standardizedFileURL.path
                        }
                        if needsHandler {
                            Button("Use This App for Return Links…") {
                                let schemes = NoteFiles.declaredLinkSchemes
                                Task { @MainActor in
                                    var firstError: Error?
                                    for scheme in schemes {
                                        await withCheckedContinuation { continuation in
                                            NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: scheme) { error in
                                                if let error, firstError == nil { firstError = error }
                                                continuation.resume()
                                            }
                                        }
                                    }
                                    if let firstError { model.message = firstError.localizedDescription }
                                    self.report = await model.testNoteConnection()
                                }
                            }
                        }
                        Button("Copy Diagnostic Report") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(report, forType: .string) }
                    }
                    Toggle("Create missing notes when configuring a Finder root", isOn: $automatic)
                    ForEach(model.moveWarnings, id: \.self) { Text($0).foregroundStyle(.orange) }
                    ForEach(model.folderRoots) { root in
                        HStack {
                            Toggle("Auto-sync · " + root.url.lastPathComponent, isOn: Binding(get: { root.autoSync }, set: { _ in model.toggleSync(root) }))
                            Spacer()
                            Button("Sync Now") { model.syncNow(root) }
                        }
                        Text(root.lastSync.map { "Last successful sync " + $0.formatted() } ?? "Awaiting first sync").font(.caption).foregroundStyle(.secondary)
                        VStack(alignment: .leading) {
                            Text(root.url.path).textSelection(.enabled)
                            if let mapping = model.noteMappings[root.id] {
                                Text("Notes folder · " + mapping.folder.path).font(.caption).textSelection(.enabled)
                                Text(
                                    mapping.automatic
                                        ? "Automatic note creation enabled" : "Create notes individually"
                                ).font(.caption).foregroundStyle(.secondary)
                            }
                            if let problem = root.problem {
                                Text(problem).foregroundStyle(.orange)
                                Button("Locate Directory…") { model.locateRoot(root) }
                            }
                            HStack {
                                Button("Configure Notes Folder…") {
                                    model.configureNotes(root, automatic: automatic)
                                }
                                Button("Show Directory") {
                                    NSWorkspace.shared.activateFileViewerSelecting([root.url])
                                }
                                Button("Remove Folder from Jungle") { model.removeFolder(root.id, relative: "") }
                                    .disabled(model.busy)
                            }
                        }
                    }
                    ForEach(model.scanIssues) { issue in
                        VStack(alignment: .leading) {
                            Text(issue.relative).bold()
                            Text(issue.reason)
                            if issue.hash != nil { Button("Review File Decision…") { decision = issue } }
                        }
                    }
                    ForEach(missing) { item in
                        HStack {
                            ScientificTitle(value: item.displayTitle, size: 13)
                            Spacer()
                            Button("Relink PDF…") { model.relinkPDF(item) }.disabled(item.location == nil)
                        }
                    }
                    ForEach(missingLegacyNotes) { item in
                        Button { model.linkNote(item, create: false) } label: {
                            HStack(spacing: 4) {
                                Text("Relink note ·")
                                ScientificTitle(value: item.displayTitle, size: 13)
                            }
                        }
                    }
                    ForEach(model.noteProblems) { problem in
                        if let item = active.first(where: { $0.id == problem.id }) {
                            VStack(alignment: .leading) {
                                ScientificTitle(value: item.displayTitle, size: 13).font(.headline)
                                Text(problem.detail)
                                HStack {
                                    Button("Link Existing Note…") { model.chooseNote(item) }
                                    if problem.detail.hasPrefix("Review an existing note") {
                                        Button("Create Separate Note") { model.noteAction(item, .createSeparate) }
                                    }
                                    if !item.metadata[.notePath].isEmpty {
                                        Button("Clear Missing Link") {
                                            model.performIndexWork { store in
                                                try await store.clearMissingNote(item)
                                                self.model.noteProblems = try await store.reconcileNotes()
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    ForEach(invalid) { item in
                        Button {
                            model.showHealth = false
                            model.edit(item)
                        } label: {
                            HStack(spacing: 4) {
                                Text("Review website ·")
                                ScientificTitle(value: item.displayTitle, size: 13)
                            }
                        }
                    }
                    Button("Review Pending Metadata") {
                        model.showHealth = false
                        model.scope = .all
                        model.filters.attention = .title
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Button("Add Folder…") { model.importFolder() }
                Button("Rescan") { model.scanDirectories() }.disabled(model.roots.isEmpty)
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                Button("Done") { model.showHealth = false }.keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(minWidth: 510, idealWidth: 650, minHeight: 370, idealHeight: 500)
            .disabled(model.busy)
            .confirmationDialog(
                "Choose how to catalog this file",
                isPresented: Binding(get: { decision != nil }, set: { if !$0 { decision = nil } }),
                presenting: decision
            ) { issue in
                Button("Register Separate Record") { model.resolveIssue(issue, .separate) }
                if model.records.contains(where: {
                    $0.location?.rootID == issue.root && $0.location?.relative == issue.relative
                        && $0.location?.state == .changed
                }) {
                    Button("Accept New Bytes for Existing Record") { model.resolveIssue(issue, .accept) }
                } else {
                    Button("Ignore This Copy") { model.resolveIssue(issue, .ignore) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { issue in
                Text(issue.relative + "\n" + issue.reason)
            }
    }
}

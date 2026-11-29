import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum Scope: Hashable {
    case workflow(Workflow), physical(String, String), all, unreviewed, deleted, type(String), category(Category), state(ReadingState), collection(String), tag(String)
    var name: String {
        switch self {
        case .workflow(let value): return value.rawValue
        case .physical(_, let path): return path.isEmpty ? "Research directory" : (path as NSString).lastPathComponent
        case .deleted: return "Recently Deleted"
        case .all: return "All Materials"
        case .unreviewed: return "Needs review"
        case .type(let name): return name
        case .category(let category): return category.rawValue
        case .state(let value): return value.rawValue
        case .collection(let value), .tag(let value): return value
        }
    }
    func includes(_ record: Material) -> Bool {
        if record.deleted { return self == .deleted }
        switch self {
        case .workflow(let value): return record.metadata.workflow == value
        case .physical(let root, let path):
            guard let location=record.location, location.rootID==root else { return false }
            return path.isEmpty || location.relative.hasPrefix(path + "/")
        case .deleted: return false
        case .all: return true
        case .unreviewed: return !record.reviewReasons.isEmpty
        case .type(let name): return record.metadata.typeName == name
        case .category(let category): return record.metadata.category == category
        case .state(let state): return record.reading == state
        case .collection(let value): return record.metadata.collections.contains { $0 == value || $0.hasPrefix(value + "/") }
        case .tag(let value): return record.metadata.tags.contains(value)
        }
    }
}

enum Ordering: String, CaseIterable {
    case recent = "Recently added", title = "Title", year = "Publication year"
}

struct EditorSession: Identifiable {
    let id = UUID()
    var matches: [UUID] = []
    var record: Material?
    var draft: ImportDraft?
    var savedEvidence: Extraction?
    var evidence: Extraction? { draft?.extraction ?? savedEvidence }
    var metadata: Metadata { record?.metadata ?? draft?.extraction.metadata ?? Metadata() }
}

@MainActor
final class Workspace: ObservableObject {
    @Published var store: LibraryStore?
    @Published var records: [Material] = [] { didSet { rebuildCounts() } }
    private(set) var scopeCounts: [Scope: Int] = [:]
    private func rebuildCounts() {
        var counts = [Scope: Int]()
        for item in records {
            if item.deleted { counts[.deleted, default: 0] += 1; continue }
            var scopes: Set<Scope> = [.all, .workflow(item.metadata.workflow), .type(item.metadata.typeName), .category(item.metadata.category), .state(item.reading)]
            if !item.reviewReasons.isEmpty { scopes.insert(.unreviewed) }
            if let location = item.location {
                scopes.insert(.physical(location.rootID,""))
                var folder = ""
                for part in location.relative.split(separator:"/").dropLast() {
                    folder = folder.isEmpty ? String(part) : folder + "/" + part
                    scopes.insert(.physical(location.rootID,folder))
                }
            }
            scopes.formUnion(item.metadata.tags.map(Scope.tag))
            for path in item.metadata.collections {
                var parent = ""
                for part in path.split(separator: "/") {
                    parent = parent.isEmpty ? String(part) : parent + "/" + part
                    scopes.insert(.collection(parent))
                }
            }
            for scope in scopes { counts[scope, default: 0] += 1 }
        }
        scopeCounts = counts
    }
    var windowPreferenceName: String {
        #if DEBUG
        if let suite = ProcessInfo.processInfo.environment["RESEARCHLIBRARY_TEST_PREFERENCES"] { return suite }
        if NSClassFromString("XCTestCase") != nil { return "ResearchLibrary.HostedTests." + String(ProcessInfo.processInfo.processIdentifier) }
        #endif
        return "ResearchLibrary.Main"
    }
    private struct Selection: Equatable {
        var primary: UUID?
        var ids: Set<UUID> = []
    }
    @Published private var selection = Selection()
    var selectedID: UUID? {
        get { selection.primary }
        set { select(newValue.map { [$0] } ?? []) }
    }
    var selectionIDs: Set<UUID> { selection.ids }
    func select(_ ids: Set<UUID>) {
        guard ids != selection.ids else { return }
        let primary = ids.subtracting(selection.ids).first ?? selection.primary.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
        selection = Selection(primary: primary, ids: ids)
    }
    @Published var roots: [ResearchRoot] = []
    @Published var noteMappings: [String:NoteMapping] = [:]
    @Published var scanIssues: [ScanIssue] = []
    @Published var noteProblems: [NoteProblem] = []
    @Published var showHealth = false
    @Published var showConnection = false
    @Published var showRecovery = false
    @Published var connection: ObsidianConnection?
    @Published var lookupGrant: [Material] = []
    var pendingLink: (id: UUID, catalog: String?)?
    var catalogID: String?
    @Published var repair: RepairRequest?
    @Published var batchCitation: BatchCitationRequest?
    var editorSection = "Reference"
    @Published var lookupItem: Material?
    @Published var showTemplate = false
    @Published var scope: Scope? = .all
    @Published var search = ""
    @Published var filters = CatalogFilters()
    @Published var ordering = Ordering.recent
    @Published var editor: EditorSession?
    @Published var lastBatch: BatchImport?
    @Published var batch: BatchImport?
    @Published var busy = false
    struct UpgradeRequest {
        let url: URL
        let remember: Bool
        let version: String
    }
    @Published var upgradeRequest: UpgradeRequest?
    @Published var purgeSelection: [Material] = []
    @Published var message: String?
    @Published var editingError: String?
    private var started = false
    private let defaultsKey = "libraryLocation"
    var preferences: UserDefaults {
        #if DEBUG
        if let suite = ProcessInfo.processInfo.environment["RESEARCHLIBRARY_TEST_PREFERENCES"],
           let preferences = UserDefaults(suiteName: suite) { return preferences }
        if NSClassFromString("XCTestCase") != nil, let isolated = UserDefaults(suiteName: windowPreferenceName) { return isolated }
        #endif
        return .standard
    }
    var selected: Material? { visible.first { $0.id == selectedID } }
    var visible: [Material] {
        let filtered = records.filter { (scope ?? .all).includes($0) && (scope == .deleted || filters.includes($0)) && $0.matches(search) }
        switch ordering {
        case .recent: return filtered
        case .title: return filtered.sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }
        case .year: return filtered.sorted { (Int($0.metadata[.year]) ?? 0) > (Int($1.metadata[.year]) ?? 0) }
        }
    }

    func start() {
        guard !started else { return }
        started = true
        guard !busy else { return }
        if CommandLine.arguments.contains("--temporary-library") { temporaryLibrary(); return }
        #if DEBUG
        if ProcessInfo.processInfo.environment["RESEARCHLIBRARY_TEST_PREFERENCES"] == nil,
           NSClassFromString("XCTestCase") != nil || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        #endif
        if let path = preferences.string(forKey: defaultsKey) {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("library.sqlite").path) {
                open(url, remember: false)
            } else {
                message = "The last library is unavailable. Reconnect the volume or choose a library folder."
            }
        }
    }

    func temporaryLibrary() {
        guard batch == nil, editor == nil, !busy else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ResearchLibrary-Validation-" + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            open(url, remember: false, allowCreate: true)
        } catch { message = error.localizedDescription }
    }

    func chooseLibrary() {
        guard batch == nil, editor == nil, !busy else { return }
        let panel = NSOpenPanel()
        panel.directoryURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["RESEARCHLIBRARY_TEST_DIRECTORY"] {
            panel.directoryURL = URL(fileURLWithPath: path)
        }
        #endif
        panel.prompt = "Choose Library"
        panel.message = "Select an existing library or create an empty folder for a new one."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url, remember: true, allowCreate: preferences.string(forKey: "identity." + url.standardizedFileURL.path) == nil && preferences.string(forKey: defaultsKey) != url.path)
    }

    func approveUpgrade(_ request: UpgradeRequest) {
        upgradeRequest = nil
        open(request.url, remember: request.remember, allowUpgrade: true)
    }
    func open(_ url: URL, remember: Bool, allowUpgrade: Bool = false, allowCreate: Bool = false) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let expected = preferences.string(forKey: "identity." + url.standardizedFileURL.path) ?? pendingLink?.catalog
                let library = try await Task.detached(priority: .userInitiated) { try LibraryStore(root: url, allowUpgrade: allowUpgrade, allowCreate: allowCreate, expectedID: expected) }.value
                try await library.rescan()
                let noteResults = try await library.reconcileNotes()
                let contents = try await library.records()
                roots = try await library.researchRoots()
                noteMappings = try await library.mappings()
                scanIssues = try await library.issues()
                noteProblems = noteResults
                catalogID = try await library.setting("catalog_id")
                connection = try await library.obsidianConnection()
                lastBatch = nil
                store = library
                records = contents
                search = ""
                filters = CatalogFilters()
                scope = .all
                selectedID = visible.first?.id
                message = await library.cleanupWarning
                if remember { preferences.set(library.root.path, forKey: defaultsKey) }
                if let catalogID {
                    preferences.set(library.root.path, forKey: "catalog."+catalogID)
                    preferences.set(catalogID, forKey: "identity." + url.standardizedFileURL.path)
                }

            } catch LibraryError.upgradeRequired(let version) {
                upgradeRequest = UpgradeRequest(url: url, remember: remember, version: version)
            } catch { pendingLink = nil; message = error.localizedDescription }
        }
    }

    func importPDF() {
        guard let store, !busy, editor == nil, batch == nil else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.pdf]
        panel.prompt = "Review PDF"
        panel.message = roots.isEmpty ? "Choose a PDF to copy into your library." : "Select PDFs to index. For external files, choose a Finder destination next."
        #if DEBUG
        if ProcessInfo.processInfo.environment["RESEARCHLIBRARY_TEST_DIRECTORY"] != nil {
            panel.directoryURL = store.root.deletingLastPathComponent()
        }
        #endif
        guard panel.runModal() == .OK else { return }
        if !roots.isEmpty { physicalImport(panel.urls); return }
        if panel.urls.count > 1 { beginBatch(panel.urls); return }
        guard let url = panel.url else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let draft = try await store.prepare(url)
                editingError = nil
                editor = try await EditorSession(matches: store.potentialMatches(draft.extraction.metadata), draft: draft)
            } catch { await report(error) }
        }
    }

    func importFolder() {
        guard let store, batch == nil, editor == nil, !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Preview Import"
        panel.directoryURL = store.root.deletingLastPathComponent()
        if panel.runModal() == .OK { beginBatch(panel.urls) }
    }

    func beginBatch(_ sources: [URL]) {
        guard let store, batch == nil, editor == nil, !busy, !sources.isEmpty else { return }
        if !roots.isEmpty { physicalImport(sources); return }
        batch = BatchImport(store: store, sources: sources)
    }

    func closeBatch(review: Bool) {
        guard let batch, !batch.working, let store else { return }
        if batch.phase == .done { lastBatch = batch }
        self.batch = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                records = try await store.records()
                if review {
                    filters = CatalogFilters()
                    scope = .unreviewed
                    search = ""
                    selectedID = batch.outcomes.first { $0.status == .imported }?.record
                }
            } catch { message = error.localizedDescription }
        }
    }

    func edit(_ record: Material? = nil, section: String = "Reference") {
        editingError = nil
        guard !busy, batch == nil, record?.deleted != true else { return }
        editorSection = section
        let matches = record.map { item in records.filter { other in
            other.id != item.id && [Field.doi, .arxiv].contains { key in
                guard let id = item.metadata.identifier(key) else { return false }
                return id == other.metadata.identifier(key)
            }
        }.map(\.id) } ?? []
        guard let record, !record.verified, let url = store?.pdfURL(for: record) else {
            editor = EditorSession(matches: matches, record: record)
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                let evidence = try await Task.detached(priority: .userInitiated) { try PDFExtraction.inspect(url) }.value
                editor = EditorSession(matches: matches, record: record, savedEvidence: evidence)
            } catch {
                editor = EditorSession(matches: matches, record: record)
                editingError = "PDF preview unavailable. " + error.localizedDescription
            }
        }
    }

    func reveal(_ id: UUID) {
        if !visible.contains(where: { $0.id == id }) {
            filters = CatalogFilters()
            scope = records.first(where: { $0.id == id })?.deleted == true ? .deleted : .all
            search = ""
        }
        selectedID = id
    }

    private func report(_ error: Error) async {
        if case LibraryError.duplicate(let existing) = error {
            editor = nil
            if let store, let latest = try? await store.records() { records = latest }
            reveal(existing)
        }
        message = error.localizedDescription
    }

    func save(_ session: EditorSession, _ metadata: Metadata, _ reading: ReadingState, generatedCitation: Bool = false) {
        guard let store, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let id: UUID
                if let original = session.record {
                    try await store.update(original, metadata: metadata, reading: reading, catalogOrigins: generatedCitation ? ["bibtex": .generated, "citationKey": .generated] : [:])
                    id = original.id
                } else {
                    id = try await store.insert(metadata, reading: reading, draft: session.draft)
                }
                editor = nil
                records = try await store.records()
                if scope == .unreviewed, session.record != nil, !visible.contains(where: { $0.id == id }) {
                    selectedID = visible.first?.id
                } else { reveal(id) }
            } catch LibraryError.duplicate(let id) { await report(LibraryError.duplicate(id)) }
            catch {
                if let latest = try? await store.records() { records = latest }
                if editor != nil { editingError = error.localizedDescription }
                else { message = error.localizedDescription }
            }
        }
    }

    func manage(_ items: [Material], _ operation: CatalogOperation) {
        guard let store, !items.isEmpty, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await store.manage(items, operation: operation) }
            catch { message = error.localizedDescription }
            do {
                records = try await store.records()
                selectedID = visible.first?.id
            } catch { message = error.localizedDescription }
        }
    }

    func changeState(_ record: Material, to state: ReadingState) {
        guard let store, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await store.update(record, metadata: record.metadata, reading: state, confirmReview: false)
                records = try await store.records()
            } catch {
                if let latest = try? await store.records() { records = latest }
                message = error.localizedDescription
            }
        }
    }
}

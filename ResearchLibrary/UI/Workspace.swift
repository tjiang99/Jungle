import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum Scope: Hashable {
    case individualFolder(String)
    case workflow(Workflow), physical(String, String), all, unreviewed, deleted, type(String), category(Category), state(ReadingState), collection(String), tag(String)
    var name: String {
        switch self {
        case .individualFolder(let path): return (path as NSString).lastPathComponent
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
        includes(record, matchingIDs: [])
    }
    func includes(_ record: Material, matchingIDs: Set<UUID>) -> Bool {
        if record.deleted { return self == .deleted }
        switch self {
        case .individualFolder(let path):
            guard let loc = record.location, loc.inRegisteredFolder, ResearchRoot.isIndividual(loc.rootID) else { return false }
            return ImportFiles.within(loc.rootURL, URL(fileURLWithPath: path))
        case .workflow(let value): return record.metadata.workflow == value
        case .physical(let root, let path):
            guard let location = record.location, location.rootID == root, location.inRegisteredFolder else { return false }
            return path.isEmpty || location.relative.hasPrefix(path + "/")
        case .deleted: return false
        case .all: return true
        case .unreviewed:
            if matchingIDs.contains(record.id) { return false }
            return record.needsCitationDecision
        case .type(let name): return record.metadata.typeName == name
        case .category(let category): return record.metadata.category == category
        case .state(let state): return record.reading == state
        case .collection(let value): return record.collectionPaths.contains { $0 == value || $0.hasPrefix(value + "/") }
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
    var metadata: Metadata { record?.metadata ?? draft?.metadataForReview ?? Metadata() }
}

struct MatchingProgress: Equatable {
    var completed: Int
    var total: Int
    var autoAccepted: Int
    var needsReview: Int
    var failed: Int
}

struct CustomTypeRequest: Identifiable {
    let id = UUID()
    let items: [Material]
}

@MainActor
final class Workspace: ObservableObject {
    static let sidebarCollapsedDefaultsKey = "sidebarCollapsedKeys"

    let directorySync = DirectorySync()
    let dragSession = UUID()
    @Published var syncStatus: String?
    @Published var moveWarnings: [String] = []
    @Published var moveRequest: CustomTypeRequest?
    @Published var versionsItem: Material?
    @Published var citationAudit: IdentificationRequest?
    @Published var identificationRequest: IdentificationRequest?
    @Published var customTypeRequest: CustomTypeRequest?
    @Published private(set) var collapsedSidebarKeys: Set<String> = []
    @Published var store: LibraryStore?
    @Published var records: [Material] = [] { didSet { rebuildCounts(); refreshTextIndex() } }
    @Published var textIndex: FullTextIndex?
    @Published var indexCoverage: IndexCoverage?
    @Published var indexRevision = 0
    @Published var indexing = false
    @Published var indexError: String?
    @Published var searchRequest: SearchRequest?
    @Published var readerTarget: ReaderTarget?
    var indexTask: Task<Void, Never>?
    @Published var matchingIDs: Set<UUID> = [] { didSet { rebuildCounts() } }
    @Published var matchingProgress: MatchingProgress?
    private var matchingTask: Task<Void, Never>?
    private var matchingRun: UUID?
    private(set) var scopeCounts: [Scope: Int] = [:]

    private func rebuildCounts() {
        var counts = [Scope: Int]()
        let folders = folderRoots
        for item in records {
            if item.deleted { counts[.deleted, default: 0] += 1; continue }
            var scopes: Set<Scope> = [.all, .workflow(item.metadata.workflow), .type(item.metadata.typeName), .category(item.metadata.category), .state(item.reading)]
            if !matchingIDs.contains(item.id) && item.needsCitationDecision { scopes.insert(.unreviewed) }
            if let location = item.location, location.inRegisteredFolder {
                if ResearchRoot.isIndividual(location.rootID) {
                    var directory = location.rootURL.standardizedFileURL
                    while directory.path != "/" && !directory.path.isEmpty {
                        scopes.insert(.individualFolder(directory.path))
                        directory.deleteLastPathComponent()
                    }
                }
                scopes.insert(.physical(location.rootID, ""))
                var folder = ""
                for part in location.relative.split(separator: "/").dropLast() {
                    folder = folder.isEmpty ? String(part) : folder + "/" + part
                    scopes.insert(.physical(location.rootID, folder))
                }
                let file = location.rootURL.appendingPathComponent(location.relative)
                for outer in folders where outer.id != location.rootID && outer.includes(file) {
                    scopes.insert(.physical(outer.id, ""))
                    var relative = String(file.deletingLastPathComponent().path.dropFirst(outer.url.path.count + 1))
                    while !relative.isEmpty {
                        scopes.insert(.physical(outer.id, relative))
                        relative = (relative as NSString).deletingLastPathComponent
                    }
                }
            }
            scopes.formUnion(item.metadata.tags.map(Scope.tag))
            for path in item.collectionPaths {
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
        if let suite = ProcessInfo.processInfo.environment["RESEARCHLIBRARY_TEST_PREFERENCES"] { return suite }
        if NSClassFromString("XCTestCase") != nil { return "ResearchLibrary.HostedTests." + String(ProcessInfo.processInfo.processIdentifier) }
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, version.contains("-") {
            return "ResearchLibrary.Experimental." + version
        }
        return Bundle.main.bundleIdentifier == "org.researchlibrary.ResearchLibrary" ? "ResearchLibrary.Main" : (Bundle.main.bundleIdentifier ?? "ResearchLibrary.Local")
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
        if let target = readerTarget, !ids.contains(target.document) { readerTarget = nil }
        let primary = ids.subtracting(selection.ids).first ?? selection.primary.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
        selection = Selection(primary: primary, ids: ids)
    }

    @Published var roots: [ResearchRoot] = [] { didSet { if roots != oldValue { rebuildCounts() } } }
    var folderRoots: [ResearchRoot] { roots.filter { !$0.isIndividual } }

    var topFolders: [ResearchRoot] {
        folderRoots.filter { child in child.collectionAliases[""] == nil && !folderRoots.contains { $0.id != child.id && $0.includes(child.url) } }
    }

    var collectionPaths: [String] {
        var paths = records.filter(Scope.all.includes).flatMap(\.collectionPaths)
        for folder in folderRoots {
            for (relative, name) in folder.collectionAliases {
                paths.append(name)
                for directory in folder.directories where directory != relative && PhysicalPath.contains(directory, under: relative) {
                    paths.append(name + "/" + (relative.isEmpty ? directory : String(directory.dropFirst(relative.count + 1))))
                }
            }
        }
        return paths
    }

    func folderBranches(_ root: ResearchRoot) -> [CollectionBranch] {
        var paths = root.directories
        for nested in folderRoots where nested.id != root.id && root.includes(nested.url) {
            let prefix = String(nested.url.path.dropFirst(root.url.path.count + 1))
            paths.append(prefix)
            paths += nested.directories.filter { !$0.isEmpty }.map { prefix + "/" + $0 }
        }
        return CollectionBranch.roots(paths)
    }

    func folderScope(_ rootID: String, path: String) -> Scope {
        guard let root = roots.first(where: { $0.id == rootID }) else { return .physical(rootID, path) }
        let url = root.url.appendingPathComponent(path)
        let owner = folderRoots.filter { $0.includes(url) }.max { $0.url.path.count < $1.url.path.count } ?? root
        return .physical(owner.id, String(url.path.dropFirst(owner.url.path.count + 1)))
    }
    @Published var noteMappings: [String: NoteMapping] = [:]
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
    @Published var trashConfirmation: [Material] = []
    @Published var message: String?
    @Published var editingError: String?
    private var started = false
    private let defaultsKey = "libraryLocation"

    init() {
        collapsedSidebarKeys = Set(preferences.stringArray(forKey: Self.sidebarCollapsedDefaultsKey) ?? [])
    }

    func isSidebarExpanded(_ key: String) -> Bool {
        !collapsedSidebarKeys.contains(key)
    }

    func setSidebarExpanded(_ key: String, _ expanded: Bool) {
        if expanded {
            collapsedSidebarKeys.remove(key)
        } else {
            collapsedSidebarKeys.insert(key)
        }
        preferences.set(Array(collapsedSidebarKeys).sorted(), forKey: Self.sidebarCollapsedDefaultsKey)
    }

    func sidebarExpansionBinding(_ key: String) -> Binding<Bool> {
        Binding(
            get: { self.isSidebarExpanded(key) },
            set: { self.setSidebarExpanded(key, $0) }
        )
    }

    /// Isolated preferences: honors RESEARCHLIBRARY_TEST_PREFERENCES in both Debug and Release builds,
    /// isolates hosted XCTest runs, and isolates experimental pre-release builds (e.g. 0.4.4-gemini)
    /// so experimental or test builds never clobber the stable v0.4.2 libraryLocation preference.
    private var preferenceSuite: String? {
        if let suite = ProcessInfo.processInfo.environment["RESEARCHLIBRARY_TEST_PREFERENCES"] { return suite }
        if NSClassFromString("XCTestCase") != nil { return windowPreferenceName }
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           version.contains("-") { return "org.researchlibrary.ResearchLibrary.experimental" }
        return nil
    }

    var preferences: UserDefaults {
        preferenceSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    var selected: Material? { visible.first { $0.id == selectedID } }

    var scopedRecords: [Material] {
        let active = scope ?? .all
        if active == .all { return records.filter { !$0.deleted } }
        if case .physical(let id, let path) = active, let root = folderRoots.first(where: { $0.id == id }) {
            let folder = path.isEmpty ? root.url : root.url.appendingPathComponent(path)
            return records.filter {
                guard !$0.deleted, let location = $0.location, location.inRegisteredFolder else { return false }
                let file = location.rootURL.appendingPathComponent(location.relative)
                return root.includes(file) && ImportFiles.within(file, folder)
            }
        }
        return records.filter { active.includes($0, matchingIDs: matchingIDs) }
    }

    var scopeTitle: String {
        switch scope ?? .all {
        case .physical(let rootID, let path):
            if path.isEmpty {
                return roots.first(where: { $0.id == rootID })?.url.lastPathComponent ?? "Finder folder"
            }
            return (path as NSString).lastPathComponent
        case .collection(let path):
            return path.split(separator: "/").last.map(String.init) ?? path
        case let other:
            return other.name
        }
    }

    var scopeSubtitle: String? {
        switch scope ?? .all {
        case .all:
            return nil
        case .unreviewed, .deleted:
            return "Maintenance"
        case .collection(let path):
            let parts = path.split(separator: "/").map(String.init)
            if parts.count > 1 {
                return "Collections › " + parts.dropLast().joined(separator: " / ")
            }
            return "Collection"
        case .physical(let rootID, let path):
            let rootName = roots.first(where: { $0.id == rootID })?.url.lastPathComponent ?? "Finder folder"
            if path.isEmpty { return "Finder folder" }
            let parts = path.split(separator: "/").map(String.init)
            let parent = parts.dropLast().joined(separator: " / ")
            return "Finder › " + (parent.isEmpty ? rootName : rootName + " / " + parent)
        default:
            return nil
        }
    }

    var scopedTypeCounts: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for item in scopedRecords {
            counts[item.metadata.typeName, default: 0] += 1
        }
        if let active = filters.type, counts[active] == nil {
            counts[active] = 0
        }
        return counts.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { ($0, counts[$0, default: 0]) }
    }

    var scopedReadingCounts: [(state: ReadingState, count: Int)] {
        var counts: [ReadingState: Int] = [:]
        for item in scopedRecords {
            counts[item.reading, default: 0] += 1
        }
        return ReadingState.allCases.map { ($0, counts[$0, default: 0]) }
    }

    var scopedTagCounts: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for item in scopedRecords {
            for tag in item.metadata.tags {
                counts[tag, default: 0] += 1
            }
        }
        if let active = filters.tag, counts[active] == nil {
            counts[active] = 0
        }
        return counts.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { ($0, counts[$0, default: 0]) }
    }

    var scopedAttentionCounts: [(attention: LibraryAttention, count: Int)] {
        let missing = indexCoverage?.unavailableIDs ?? []
        let notes = Set(noteProblems.map(\.id))
        let base = scopedRecords
        return LibraryAttention.allCases.map { check in
            (check, base.filter { check.includes($0, missingPDFs: missing, noteIssues: notes) }.count)
        }
    }

    var customMaterialTypes: [String] {
        let standard = Set(MaterialType.allCases.map(\.rawValue))
        return Set(records.filter { !$0.deleted }.map(\.metadata.typeName))
            .subtracting(standard)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var healthIssueCount: Int {
        moveWarnings.count + roots.filter { $0.problem != nil }.count + scanIssues.count + noteProblems.count + (indexCoverage?.unavailableIDs.count ?? 0)
    }

    var visible: [Material] {
        let base = scopedRecords
        if filters == CatalogFilters(), search.isEmpty, ordering == .recent {
            return base
        }
        let missing = indexCoverage?.unavailableIDs ?? []
        let notes = filters.attention == .note ? Set(noteProblems.map(\.id)) : []
        let filtered = base.filter { (scope == .deleted || filters.includes($0, missingPDFs: missing, noteIssues: notes)) && $0.matches(search) }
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
        if ProcessInfo.processInfo.environment["RESEARCHLIBRARY_TEST_PREFERENCES"] == nil,
           NSClassFromString("XCTestCase") != nil || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        let launchArgPath = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[defaultsKey] as? String
        if let path = launchArgPath ?? preferences.string(forKey: defaultsKey) ?? preferences.string(forKey:"lastChosenTemporary") {
            let url = URL(fileURLWithPath: path)
            if launchArgPath == nil && LibraryLocation.requiresExplicitSelection(url) {
                message = "The last library was in a temporary or acceptance folder. Choose a permanent library or restore a backup. You can reopen the temporary copy explicitly."
                return
            }
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("library.sqlite").path) {
                open(url, remember: false)
            } else {
                message = "The last library at \(path) is unavailable. Reconnect the volume, choose a library folder, or restore a backup. Your saved library path was kept intact."
            }
        }
    }

    func permanentLibrary() {
        guard !busy, editor == nil, batch == nil else { return }
        if let store, LibraryLocation.requiresExplicitSelection(store.root) {
            busy = true
            Task {
                do {
                    let url = try await store.savePermanentCopy()
                    busy = false
                    open(url,remember:true)
                } catch { busy = false; message = error.localizedDescription }
            }
        } else {
            let url = LibraryLocation.standard
            do {
                try LibraryLocation.prepareStandard()
                open(url,remember:true,allowCreate:preferences.string(forKey:"identity."+url.standardizedFileURL.path) == nil && preferences.string(forKey:defaultsKey) != url.path)
            } catch { message = error.localizedDescription }
        }
    }

    func temporaryLibrary() {
        guard batch == nil, editor == nil, !busy else { return }
        var parent = FileManager.default.temporaryDirectory
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["RESEARCHLIBRARY_TEST_PREFERENCES"] != nil, let scratch = environment["RESEARCHLIBRARY_TEST_SCRATCH_PARENT"] {
            parent = URL(fileURLWithPath: scratch, isDirectory: true)
        }
        #endif
        let url = parent.appendingPathComponent("ResearchLibrary-Validation-" + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            open(url, remember: false, allowCreate: true, isTemporary: true)
        } catch { message = error.localizedDescription }
    }

    func chooseLibrary() {
        guard batch == nil, editor == nil, !busy else { return }
        let panel = NSOpenPanel()
        panel.directoryURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        if let path = ProcessInfo.processInfo.environment["RESEARCHLIBRARY_TEST_DIRECTORY"] {
            panel.directoryURL = URL(fileURLWithPath: path)
        }
        panel.prompt = "Choose Library"
        panel.message = "Select an existing library or create an empty folder for a new one."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url, remember: true, allowCreate: preferences.string(forKey: "identity." + url.standardizedFileURL.path) == nil && preferences.string(forKey: defaultsKey) != url.path)
    }

    func approveUpgrade(_ request: UpgradeRequest) {
        upgradeRequest = nil
        open(request.url, remember: request.remember, allowUpgrade: true)
    }

    func open(_ url: URL, remember: Bool, allowUpgrade: Bool = false, allowCreate: Bool = false, isTemporary: Bool = false) {
        if LibraryBackup.isRecoveryLocation(url) {
            showRecovery = true
            message = "Choose a backup and restore it as a new working library."
            return
        }
        let onTemporaryVolume = LibraryLocation.requiresExplicitSelection(url)
        cancelAutoMatch()
        busy = true
        Task {
            defer { busy = false }
            do {
                let expected = isTemporary ? nil : (preferences.string(forKey: "identity." + url.standardizedFileURL.path) ?? pendingLink?.catalog)
                let suite = preferenceSuite
                let library = try await Task.detached(priority: .userInitiated) {
                    try LibraryStore(root: url, allowUpgrade: allowUpgrade, allowCreate: allowCreate, expectedID: expected, reviewSuite: suite)
                }.value
                let recovered = try await library.recoverMoves()
                let noteResults = try await library.reconcileNotes(createMissing:false)
                let contents = try await library.records()
                let snapshot = try await library.catalogCountSnapshot()
                roots = try await library.researchRoots()
                noteMappings = try await library.mappings()
                scanIssues = try await library.issues()
                noteProblems = noteResults
                let openedCatalogID = try await library.setting("catalog_id")
                catalogID = openedCatalogID
                connection = try await library.obsidianConnection()
                lastBatch = nil
                readerTarget = nil
                directorySync.stop()
                syncStatus = nil
                moveWarnings = recovered
                store = library
                directorySync.configure(self)
                records = contents
                search = ""
                filters = CatalogFilters()
                scope = .all
                selectedID = visible.first?.id

                // Catalog integrity check: surface unexpected emptiness or all-trashed state immediately,
                // and avoid silently replacing a previously remembered populated library with an unexpectedly empty one.
                let prefPrevCount = openedCatalogID.map { preferences.integer(forKey: "lastActiveCount." + $0) } ?? 0
                let priorKnownCount = max(snapshot.previousActive, prefPrevCount)
                var warning = await library.cleanupWarning
                var allowRemember = remember && !isTemporary && !onTemporaryVolume

                if snapshot.active == 0 && snapshot.deleted > 0 {
                    warning = "All \(snapshot.deleted) record(s) in this library are currently in Recently Deleted. Open Recently Deleted in the sidebar to restore them."
                } else if snapshot.active == 0 && snapshot.deleted == 0 && priorKnownCount > 0 {
                    warning = "Warning: This library previously held \(priorKnownCount) active record(s) and is now empty. Use File → Back Up or Restore Library to restore a verified snapshot."
                    if let currentRemembered = preferences.string(forKey: defaultsKey),
                       currentRemembered != library.root.path {
                        allowRemember = false
                    }
                } else if !isTemporary && !onTemporaryVolume, let id = openedCatalogID, snapshot.active > 0 {
                    preferences.set(snapshot.active, forKey: "lastActiveCount." + id)
                }

                message = warning
                if allowRemember {
                    preferences.set(library.root.path, forKey: defaultsKey)
                    preferences.removeObject(forKey:"lastChosenTemporary")
                } else if remember && onTemporaryVolume && !isTemporary {
                    preferences.set(library.root.path, forKey:"lastChosenTemporary")
                }
                if !isTemporary && !onTemporaryVolume && (!remember || allowRemember), let id = openedCatalogID {
                    preferences.set(library.root.path, forKey: "catalog." + id)
                    preferences.set(id, forKey: "identity." + url.standardizedFileURL.path)
                }
            } catch LibraryError.upgradeRequired(let version) {
                upgradeRequest = UpgradeRequest(url: url, remember: remember, version: version)
            } catch {
                pendingLink = nil
                message = error.localizedDescription
            }
        }
    }

    func importPDF() {
        guard let store, !busy, editor == nil, batch == nil else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.pdf]
        panel.prompt = "Review PDF"
        panel.message = "Add PDFs at their current Finder locations. Jungle will follow the selected files."
        if ProcessInfo.processInfo.environment["RESEARCHLIBRARY_TEST_DIRECTORY"] != nil {
            panel.directoryURL = store.root.deletingLastPathComponent()
        }
        guard panel.runModal() == .OK else { return }
        if panel.urls.count > 1 { beginBatch(panel.urls); return }
        guard let url = panel.url else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let draft = try await store.prepare(url, followOriginal: true)
                if draft.extraction.metadata.workflow == .slides {
                    let id = try await store.insert(draft.extraction.metadata, reading: .unread, draft: draft, confirmed: false)
                    records = try await store.records()
                    roots = try await store.researchRoots()
                    directorySync.configure(self)
                    reveal(id)
                    return
                }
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
        panel.prompt = "Add Folder"
        panel.message = "Add these folders to Collections and sync their PDFs in place."
        panel.directoryURL = store.root.deletingLastPathComponent()
        if panel.runModal() == .OK { addSources(panel.urls) }
    }

    func beginBatch(_ sources: [URL]) {
        guard let store, batch == nil, editor == nil, !busy, !sources.isEmpty else { return }
        if sources.contains(where: { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }) {
            addSources(sources)
        } else {
            batch = BatchImport(store: store, sources: sources, followOriginal: true)
        }
    }

    func closeBatch(review: Bool) {
        guard let batch, !batch.working, let store else { return }
        let importedIDs = Set(batch.outcomes.compactMap { $0.status == .imported ? $0.record : nil })
        let shouldAutoMatch = batch.autoMatchReferences && !importedIDs.isEmpty
        if batch.phase == .done { lastBatch = batch }
        self.batch = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                records = try await store.records()
                roots = try await store.researchRoots()
                directorySync.configure(self)
                if review {
                    filters = CatalogFilters()
                    scope = .all
                    search = ""
                    selectedID = batch.outcomes.first { $0.status == .imported }?.record
                }
                if shouldAutoMatch {
                    let targets = records.filter { importedIDs.contains($0.id) && $0.metadata.workflow == .reference && $0.metadata.publicLookupAllowed == true }
                    if !targets.isEmpty { startAutoMatch(targets) }
                }
            } catch { message = error.localizedDescription }
        }
    }

    func edit(_ record: Material? = nil, section: String = "Reference") {
        editingError = nil
        guard !busy, batch == nil, record?.deleted != true else { return }
        editorSection = record?.metadata.workflow == .slides ? "Reference" : section
        let matches = record.map { item in records.filter { other in
            other.id != item.id && [Field.doi, .arxiv].contains { key in
                guard let id = item.metadata.identifier(key) else { return false }
                return id == other.metadata.identifier(key)
            }
        }.map(\.id) } ?? []
        guard let record, !record.verified, !record.approvedAsIs, record.metadata.workflow != .slides, let url = store?.pdfURL(for: record) else {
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

    func save(_ session: EditorSession, _ metadata: Metadata, _ reading: ReadingState, generatedCitation: Bool = false, autoMatchAfterSave: Bool = false) {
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
                roots = try await store.researchRoots()
                directorySync.configure(self)
                if let catalogID {
                    let activeCount = records.filter { !$0.deleted }.count
                    if activeCount > 0 { preferences.set(activeCount, forKey: "lastActiveCount." + catalogID) }
                }
                if scope == .unreviewed, session.record != nil, !visible.contains(where: { $0.id == id }) {
                    selectedID = visible.first?.id
                } else { reveal(id) }
                if autoMatchAfterSave,
                   let saved = records.first(where: { $0.id == id }),
                   saved.metadata.workflow == .reference,
                   saved.metadata.publicLookupAllowed == true,
                   saved.metadata[.bibtex].isEmpty {
                    startAutoMatch([saved])
                }
            } catch LibraryError.duplicate(let id) { await report(LibraryError.duplicate(id)) }
            catch {
                if let latest = try? await store.records() { records = latest }
                if editor != nil { editingError = error.localizedDescription }
                else { message = error.localizedDescription }
            }
        }
    }

    func requestTrash(_ items: [Material]) {
        guard !items.isEmpty, !busy else { return }
        // Guard against accidental bulk deletion of 3+ records (e.g. Cmd+A followed by Cmd+Delete).
        if items.count >= 3 {
            trashConfirmation = items
        } else {
            manage(items, .trash)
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

    func changeMaterialType(_ items: [Material], to rawType: String) {
        guard let store, !items.isEmpty, !busy else { return }
        let cleaned = rawType.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await store.setMaterialType(items, to: cleaned)
                records = try await store.records()
                if let current = selectedID, !visible.contains(where: { $0.id == current }) {
                    selectedID = visible.first?.id
                }
            } catch {
                if let latest = try? await store.records() { records = latest }
                message = error.localizedDescription
            }
        }
    }

    func toggleLocalApproval(for item: Material) {
        guard let store, !busy, item.canApproveAsIs, !matchingIDs.contains(item.id) else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await store.setLocalApproval(!item.approvedAsIs, for: item)
                records = try await store.records()
                if selectedID == item.id && !visible.contains(where: { $0.id == item.id }) {
                    selectedID = visible.first?.id
                }
            } catch {
                if let latest = try? await store.records() { records = latest }
                message = error.localizedDescription
            }
        }
    }

    // MARK: - Asynchronous Background Automatic Bibliographic Matching

    func startAutoMatch(_ items: [Material]) {
        guard let store else { return }
        let eligible = items.filter { $0.canAutoMatch && $0.metadata.publicLookupAllowed == true }
        guard !eligible.isEmpty else {
            message = "No authorized unverified reference materials to match in this selection."
            return
        }
        cancelAutoMatch()
        let run = UUID()
        matchingRun = run
        matchingIDs = Set(eligible.map(\.id))
        matchingProgress = MatchingProgress(completed: 0, total: eligible.count, autoAccepted: 0, needsReview: 0, failed: 0)
        matchingTask = Task {
            let catalog = PublicCatalog()
            var completed = 0, accepted = 0, review = 0, failed = 0
            for item in eligible {
                if Task.isCancelled { break }
                var attemptedRevision = item.revision
                do {
                    guard let latest = try await store.records().first(where: { $0.id == item.id && !$0.deleted }) else {
                        matchingIDs.remove(item.id)
                        continue
                    }
                    try Task.checkCancellation()
                    attemptedRevision = latest.revision
                    let decision = try await AutoMatchEngine.match(item: latest, pdfURL: store.pdfURL(for: latest), catalog: catalog)
                    try Task.checkCancellation()
                    try await store.applyAutoMatch(decision, to: latest)
                    switch decision {
                    case .autoAccept: accepted += 1
                    case .needsReview: review += 1
                    case .lookupFailed: failed += 1
                    case .preserved, .notAuthorized, .notRequired: break
                    }
                    let refreshed = try await store.records()
                    try Task.checkCancellation()
                    records = refreshed
                } catch is CancellationError {
                    break
                } catch {
                    guard matchingRun == run, !Task.isCancelled else { break }
                    failed += 1
                    if let latest = try? await store.records().first(where: { $0.id == item.id && !$0.deleted && $0.revision == attemptedRevision }) {
                        try? await store.recordLookupDiagnostic(.lookupFailed, reason: "Matching interrupted", detail: error.localizedDescription, for: latest)
                        if let refreshed = try? await store.records(), matchingRun == run { records = refreshed }
                    }
                }
                guard matchingRun == run else { return }
                completed += 1
                matchingIDs.remove(item.id)
                matchingProgress = MatchingProgress(completed: completed, total: eligible.count, autoAccepted: accepted, needsReview: review, failed: failed)
            }
            guard matchingRun == run else { return }
            matchingRun = nil
            matchingIDs.removeAll()
            matchingProgress = nil
            matchingTask = nil
        }
    }

    func cancelAutoMatch() {
        matchingRun = nil
        matchingTask?.cancel()
        matchingTask = nil
        matchingIDs.removeAll()
        matchingProgress = nil
    }

    func authorizeAndAutoMatch(_ items: [Material]) {
        guard let store, !busy else { return }
        let refs = items.filter(\.canAutoMatch)
        guard !refs.isEmpty else {
            message = "Select at least one Reference material to authorize for public lookup."
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await store.setPublicLookup(refs, allowed: true)
                records = try await store.records()
                let updatedTargets = records.filter { r in refs.contains(where: { $0.id == r.id }) }
                startAutoMatch(updatedTargets)
            } catch {
                message = error.localizedDescription
            }
        }
    }

    func acceptPendingCandidate(_ candidate: PendingMatchCandidate, for item: Material) {
        guard let store, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                _ = try await store.lookupEvidence(for: item)
                let completed = try await PublicCatalog().complete(candidate.toProposalStub())
                let latest = try await store.records().first(where: { $0.id == item.id }) ?? item
                var selected = completed.defaults(for: latest.metadata)
                if !completed.metadata[.bibtex].isEmpty && latest.metadata[.bibtex].isEmpty { selected.insert("bibtex") }
                try await store.applyCatalog(completed, selected: selected, to: latest)
                records = try await store.records()
            } catch {
                message = error.localizedDescription
            }
        }
    }

    func rejectPendingMatch(for item: Material) {
        guard let store, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await store.rejectPendingMatch(for: item)
                records = try await store.records()
            } catch {
                message = error.localizedDescription
            }
        }
    }

    func exportCitationAcceptanceReport() {
        guard let store, !busy else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Citation Acceptance Report.md"
        panel.directoryURL = store.root.appendingPathComponent("Exports", isDirectory: true)
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        guard panel.runModal() == .OK, let target = panel.url else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let rows = try await store.citationAcceptanceReport()
                let markdown = LibraryStore.formatAcceptanceMarkdown(rows, sourceLabel: store.root.path)
                try markdown.write(to: target, atomically: true, encoding: .utf8)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
                let jsonURL = target.deletingPathExtension().appendingPathExtension("json")
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(rows).write(to: jsonURL, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: jsonURL.path)
                message = "Saved private citation acceptance report for \(rows.count) records (Markdown and JSON)."
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

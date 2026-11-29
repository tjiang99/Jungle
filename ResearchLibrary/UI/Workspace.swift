import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum Scope: Hashable {
    case all, state(ReadingState), collection(String), tag(String)
    var name: String {
        switch self {
        case .all: return "All Materials"
        case .state(let value): return value.rawValue
        case .collection(let value), .tag(let value): return value
        }
    }
    func includes(_ record: Material) -> Bool {
        switch self {
        case .all: return true
        case .state(let state): return record.reading == state
        case .collection(let value): return record.metadata.collections.contains(value)
        case .tag(let value): return record.metadata.tags.contains(value)
        }
    }
}

enum Ordering: String, CaseIterable {
    case recent = "Recently added", title = "Title", year = "Publication year"
}

struct EditorSession: Identifiable {
    let id = UUID()
    var record: Material?
    var draft: ImportDraft?
    var metadata: Metadata { record?.metadata ?? draft?.extraction.metadata ?? Metadata() }
}

@MainActor
final class Workspace: ObservableObject {
    @Published var store: LibraryStore?
    @Published var records: [Material] = []
    @Published var selectedID: UUID?
    @Published var scope: Scope? = .all
    @Published var search = ""
    @Published var ordering = Ordering.recent
    @Published var editor: EditorSession?
    @Published var busy = false
    @Published var message: String?
    @Published var editingError: String?
    private var started = false
    private let defaultsKey = "libraryLocation"
    private var preferences: UserDefaults {
        #if DEBUG
        if let suite = ProcessInfo.processInfo.environment["RESEARCHLIBRARY_TEST_PREFERENCES"],
           let preferences = UserDefaults(suiteName: suite) { return preferences }
        #endif
        return .standard
    }
    var selected: Material? { visible.first { $0.id == selectedID } }
    var visible: [Material] {
        let filtered = records.filter { (scope ?? .all).includes($0) && $0.matches(search) }
        switch ordering {
        case .recent: return filtered
        case .title: return filtered.sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }
        case .year: return filtered.sorted { (Int($0.metadata[.year]) ?? 0) > (Int($1.metadata[.year]) ?? 0) }
        }
    }

    func start() {
        guard !started else { return }
        started = true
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

    func chooseLibrary() {
        let panel = NSOpenPanel()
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
        open(url, remember: true)
    }

    private func open(_ url: URL, remember: Bool) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let library = try await Task.detached { try LibraryStore(root: url) }.value
                let contents = try await library.records()
                store = library
                records = contents
                search = ""
                scope = .all
                selectedID = contents.first?.id
                if remember { preferences.set(library.root.path, forKey: defaultsKey) }
            } catch { message = error.localizedDescription }
        }
    }

    func importPDF() {
        guard let store, !busy, editor == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.prompt = "Review PDF"
        panel.message = "Choose a PDF to copy into your library."
        #if DEBUG
        if ProcessInfo.processInfo.environment["RESEARCHLIBRARY_TEST_DIRECTORY"] != nil {
            panel.directoryURL = store.root.deletingLastPathComponent()
        }
        #endif
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let draft = try await store.prepare(url)
                editingError = nil
                editor = EditorSession(draft: draft)
            } catch { await report(error) }
        }
    }

    func edit(_ record: Material? = nil) {
        editingError = nil
        editor = EditorSession(record: record)
    }

    private func reveal(_ id: UUID) {
        if !visible.contains(where: { $0.id == id }) {
            scope = .all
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

    func save(_ session: EditorSession, _ metadata: Metadata, _ reading: ReadingState) {
        guard let store, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let id: UUID
                if let original = session.record {
                    try await store.update(original, metadata: metadata, reading: reading)
                    id = original.id
                } else {
                    id = try await store.insert(metadata, reading: reading, draft: session.draft)
                }
                editor = nil
                records = try await store.records()
                reveal(id)
            } catch LibraryError.duplicate(let id) { await report(LibraryError.duplicate(id)) }
            catch {
                if let latest = try? await store.records() { records = latest }
                if editor != nil { editingError = error.localizedDescription }
                else { message = error.localizedDescription }
            }
        }
    }

    func changeState(_ record: Material, to state: ReadingState) {
        guard let store, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await store.update(record, metadata: record.metadata, reading: state)
                records = try await store.records()
            } catch {
                if let latest = try? await store.records() { records = latest }
                message = error.localizedDescription
            }
        }
    }
}

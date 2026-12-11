import SwiftUI

struct ImportOutcome: Identifiable {
    enum Status: String { case imported = "Imported", exact = "Exact duplicate", failed = "Failed" }
    let id = UUID()
    let url: URL
    let status: Status
    var record: UUID?
    var potential: [UUID] = []
    var reason = ""
}

@MainActor
final class BatchImport: ObservableObject, Identifiable {
    enum Phase { case discovering, preview, importing, done }
    let id = UUID()
    let store: LibraryStore
    @Published private(set) var phase: Phase = .discovering
    @Published private(set) var discovery = Discovery()
    @Published private(set) var outcomes: [ImportOutcome] = []
    @Published private(set) var current = ""
    @Published private(set) var cancelled = false
    @Published private(set) var diagnostics: ImportDiagnostics?
    @Published var preserveFolders = false
    @Published var autoMatchReferences = false
    @Published var reportError: String?
    @Published private(set) var elapsed: TimeInterval = 0
    private var task: Task<Void, Never>?
    private var started = Date()
    private let followOriginal: Bool
    var working: Bool { phase == .discovering || phase == .importing }
    var slidesOnly: Bool { !discovery.files.isEmpty && discovery.files.allSatisfy(PDFExtraction.isSlideSource) }

    init(store: LibraryStore, sources: [URL], followOriginal: Bool = false) {
        self.store = store
        self.followOriginal = followOriginal
        task = Task {
            let scan = Task.detached(priority: .userInitiated) { try ImportFiles.discover(sources, library: store.root) }
            do {
                discovery = try await withTaskCancellationHandler(operation: { try await scan.value }, onCancel: { scan.cancel() })
                try Task.checkCancellation()
                phase = .preview
            } catch { finish() }
        }
    }
    func cancel() {
        cancelled = true
        task?.cancel()
        if phase == .preview { finish() }
    }
    private func finish() {
        elapsed = Date().timeIntervalSince(started)
        current = ""
        phase = .done
    }

    func run() {
        guard phase == .preview else { return }
        phase = .importing
        started = Date()
        task = Task(priority: .userInitiated) {
            for url in discovery.files {
                if Task.isCancelled { break }
                current = url.lastPathComponent
                do {
                    let draft = try await store.prepare(url, followOriginal: followOriginal)
                    var values = draft.extraction.metadata
                    if preserveFolders, let name = discovery.collections[url] { values.collections = [name] }
                    if autoMatchReferences && values.workflow == .reference && !PublicIdentifier.isInternalMetadata(values) {
                        values.publicLookupAllowed = true
                    }
                    let matches = try await store.potentialMatches(values)
                    try Task.checkCancellation()
                    let id = try await store.insert(values, reading: .unread, draft: draft, confirmed: false)
                    outcomes.append(ImportOutcome(url: url, status: .imported, record: id, potential: matches))
                } catch LibraryError.duplicate(let id) {
                    do {
                        if preserveFolders, let name = discovery.collections[url] { try await store.addCollection(name, to: id) }
                        outcomes.append(ImportOutcome(url: url, status: .exact, record: id))
                    } catch { outcomes.append(ImportOutcome(url: url, status: .failed, reason: error.localizedDescription)) }
                } catch is CancellationError { break }
                catch { outcomes.append(ImportOutcome(url: url, status: .failed, reason: error.localizedDescription)) }
            }
            elapsed = Date().timeIntervalSince(started)
            do {
                diagnostics = try await ImportDiagnostics(discovery: discovery, outcomes: outcomes, records: store.records(), elapsed: elapsed, cancelled: cancelled)
            } catch { reportError = error.localizedDescription }
            finish()
        }
    }

    func saveReport() {
        guard let diagnostics else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Import diagnostics.json"
        panel.directoryURL = store.root.appendingPathComponent("Exports")
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try diagnostics.json().write(to: url, options: .atomic) }
        catch { reportError = error.localizedDescription }
    }
}

struct BatchSheet: View {
    @ObservedObject var batch: BatchImport
    @ObservedObject var model: Workspace
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(batch.phase == .done ? "Import results" : "Import materials").font(.title2.bold())
            Text(status).foregroundStyle(.secondary)
            if batch.phase == .preview && !batch.discovery.collections.isEmpty {
                Toggle("Preserve folders as nested collections", isOn: $batch.preserveFolders)
            }
            if batch.phase == .preview && !batch.discovery.files.isEmpty && !batch.slidesOnly {
                Toggle("Authorize public lookup & auto-match imported Reference materials (Analysis notes and slides stay local)", isOn: $batch.autoMatchReferences)
                    .accessibilityIdentifier("batchAutoMatchToggle")
            }
            if batch.phase == .importing {
                ProgressView(value: Double(batch.outcomes.count), total: Double(max(1, batch.discovery.files.count)))
                Text(batch.current).lineLimit(1).font(.caption)
            } else if batch.phase == .discovering { ProgressView().controlSize(.small) }
            if batch.phase == .done {
                List(batch.outcomes) { entry in
                    VStack(alignment: .leading) {
                        Text(entry.url.lastPathComponent)
                        Text([entry.status.rawValue, entry.potential.isEmpty ? "" : "Possible identifier match", entry.reason].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                List(batch.discovery.files, id: \.self) { url in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(url.lastPathComponent)
                        if let path = batch.discovery.collections[url] {
                            Text(path).font(.caption).foregroundStyle(.secondary)
                        }
                    }.help(url.path)
                }
            }
            if batch.discovery.skippedLinks > 0 { Text("Skipped symbolic links: \(batch.discovery.skippedLinks)").font(.caption) }
            if !batch.discovery.unreadable.isEmpty {
                DisclosureGroup("Unreadable locations (\(batch.discovery.unreadable.count))") {
                    ScrollView { Text(batch.discovery.unreadable.map(\.path).joined(separator: "\n")).textSelection(.enabled) }.frame(maxHeight: 70)
                }
            }
            if let d = batch.diagnostics {
                Text("\(d.successful) imported · \(d.failed) failed · \(d.exactDuplicates) exact duplicates · \(d.potentialDuplicates) possible matches")
                    .font(.callout)
                DisclosureGroup("Diagnostic details") {
                    ScrollView {
                        Text((try? String(decoding: d.json(), as: UTF8.self)) ?? "").font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: 110)
                }
            }
            if let error = batch.reportError { Text(error).foregroundStyle(.red) }
            HStack {
                if batch.diagnostics != nil { Button("Save Report…") { batch.saveReport() } }
                if batch.phase == .done && !batch.slidesOnly {
                    Button("Review imported materials") { model.closeBatch(review: true) }
                        .disabled(!batch.outcomes.contains { $0.status == .imported })
                }
                Spacer()
                if batch.working {
                    Button(batch.cancelled ? "Cancelling…" : "Cancel") { batch.cancel() }.disabled(batch.cancelled)
                } else {
                    Button(batch.phase == .preview ? "Cancel" : "Done") { model.closeBatch(review: false) }
                    if batch.phase == .preview {
                        Button(batch.slidesOnly ? "Add Slides" : "Import for Review") { batch.run() }.buttonStyle(.borderedProminent)
                            .disabled(batch.discovery.files.isEmpty).accessibilityIdentifier("startBatch")
                    }
                }
            }
        }.padding(18).frame(minWidth: 450, idealWidth: 640, maxWidth: .infinity, minHeight: 330, idealHeight: 460, maxHeight: .infinity).interactiveDismissDisabled()
    }
    private var status: String {
        switch batch.phase {
        case .discovering: return "Finding PDFs…"
        case .preview: return batch.slidesOnly ? "\(batch.discovery.files.count) slide decks found." : "\(batch.discovery.files.count) PDFs found."
        case .importing: return "\(batch.outcomes.count) of \(batch.discovery.files.count) processed"
        case .done: return "\(batch.cancelled ? "Cancelled. " : "")\(batch.outcomes.count) of \(batch.discovery.files.count) processed"
        }
    }
}

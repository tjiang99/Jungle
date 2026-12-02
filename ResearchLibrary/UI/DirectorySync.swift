import CoreServices
import Darwin
import Foundation

private final class EventSink {
    let receive: ([(String, FSEventStreamEventFlags)]) -> Void
    init(_ receive: @escaping ([(String, FSEventStreamEventFlags)]) -> Void) { self.receive = receive }
}

/// FSEvents supplies hints. SQLite and the current filesystem remain authoritative.
@MainActor
final class DirectorySync {
    private var stream: FSEventStreamRef?
    private var watched: [String: String] = [:]
    private var removedFolders: [String: Set<String>] = [:]
    private var queued: [String: Set<String>] = [:]
    private var lastFull = [String: Date]()
    private var timer: Task<Void, Never>?
    private var periodic: Task<Void, Never>?
    private var worker: Task<Void, Never>?
    private weak var workspace: Workspace?
    private var generation = UUID()

    func stop() {
        generation = UUID()
        timer?.cancel(); periodic?.cancel(); worker?.cancel()
        timer = nil; periodic = nil; worker = nil
        if let stream {
            FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream)
        }
        stream = nil; watched = [:]; removedFolders = [:]; queued = [:]; lastFull = [:]
    }

    // Foundation can shorten /private/tmp and /private/var while FSEvents emits
    // kernel paths. Resolve the watched root once, including volume aliases.
    private func watchPath(_ url: URL) -> String {
        guard let resolved = realpath(url.path, nil) else { return url.path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    func configure(_ model: Workspace) {
        let enabled = model.roots.filter(\.autoSync)
        let next = Dictionary(uniqueKeysWithValues: enabled.map { ($0.id, watchPath($0.url)) })
        let exclusions = Dictionary(uniqueKeysWithValues: enabled.map { ($0.id, $0.removedFolders) })
        guard next != watched || exclusions != removedFolders else { return }
        stop()
        model.syncStatus = nil
        workspace = model
        watched = next
        removedFolders = exclusions
        guard !next.isEmpty else { return }
        let epoch = generation
        let box = EventSink { [weak self] changes in
            Task { @MainActor in
                guard let self, self.generation == epoch else { return }
                self.receive(changes)
            }
        }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(box).toOpaque(),
            retain: { info in
                _ = Unmanaged<EventSink>.fromOpaque(info!).retain()
                return info
            }, release: { info in Unmanaged<EventSink>.fromOpaque(info!).release() }, copyDescription: nil)
        let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        stream = FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
            guard let info else { return }
            let paths = unsafeBitCast(paths, to: NSArray.self)
            let events = (0..<count).compactMap { i in (paths[i] as? String).map { ($0, flags[i]) } }
            Unmanaged<EventSink>.fromOpaque(info).takeUnretainedValue().receive(events)
        }, &context, Array(Set(enabled.map { watchPath($0.baseURL) })) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.6, flags)
        withExtendedLifetime(box) {}
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            if !FSEventStreamStart(stream) { FSEventStreamInvalidate(stream); FSEventStreamRelease(stream); self.stream = nil }
        }
        enqueueFull()
        periodic = Task { [weak self, weak model] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled, let self, let model else { return }
                // Retry unavailable roots each minute. A periodic full pass also repairs lost notifications.
                for root in model.roots where root.autoSync && (self.stream == nil || root.problem != nil || Date().timeIntervalSince(self.lastFull[root.id] ?? .distantPast) >= 300) {
                    self.enqueue(root.id, [""])
                }
            }
        }
    }

    private func enqueueFull() { for id in watched.keys { enqueue(id, [""]) } }

    private func receive(_ events: [(String, FSEventStreamEventFlags)]) {
        let dropped = UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount)
        for (raw, flags) in events {
            var path = raw
            if path.hasPrefix("/System/Volumes/Data/") { path = String(path.dropFirst("/System/Volumes/Data".count)) }
            if path.hasPrefix("/tmp/") || path.hasPrefix("/var/") { path = "/private" + path }
            if flags & dropped != 0 { enqueueFull(); continue }
            for (id, root) in watched where path == root || path.hasPrefix(root + "/") {
                if ResearchRoot.isIndividual(id) { enqueue(id, [""]); continue }
                let relative = String(path.dropFirst(min(path.count,root.count+1)))
                if removedFolders[id]?.contains(where: { PhysicalPath.contains(relative, under: $0) }) == true { continue }
                if relative.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { continue }
                if flags & UInt32(kFSEventStreamEventFlagItemIsDir) == 0 && !relative.lowercased().hasSuffix(".pdf") { continue }
                enqueue(id, [relative])
            }
        }
    }

    private func enqueue(_ id: String, _ paths: Set<String>) {
        guard watched[id] != nil, !paths.isEmpty else { return }
        queued[id, default: []].formUnion(paths)
        if queued[id]!.contains("") || queued[id]!.count > 512 { queued[id] = [""] }
        schedule()
    }
    private func schedule() {
        guard timer == nil, worker == nil, !queued.isEmpty else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.7))
            guard !Task.isCancelled, let self else { return }
            self.timer = nil
            self.flush()
        }
    }
    private func flush() {
        guard let model = workspace, let store = model.store else { return }
        guard !model.busy else { schedule(); return }
        let batch = queued, epoch = generation
        queued = [:]
        model.syncStatus = "Syncing folders…"
        worker = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.generation == epoch {
                    self.worker = nil
                    model.syncStatus = nil
                    self.schedule()
                }
            }
            do {
                let previous = Dictionary(uniqueKeysWithValues: model.records.map { ($0.id, $0.location) })
                let recovery = try await store.recoverMoves()
                for (id, paths) in batch {
                    try Task.checkCancellation()
                    let retry = try await store.syncRoot(id, paths: paths, automatic: true)
                    if paths.contains("") { self.lastFull[id] = Date() }
                    self.enqueue(id, retry)
                }
                let roots = try await store.researchRoots(), issues = try await store.issues()
                var items = try await store.records()
                let fullPass = batch.values.contains { $0.contains("") }
                let changed = Set(items.filter { previous[$0.id] != .some($0.location) }.map(\.id))
                var notes = model.noteProblems
                if fullPass || !changed.isEmpty {
                    let updated = try await store.reconcileNotes(createMissing: false, only: fullPass ? nil : changed)
                    notes = fullPass ? updated : notes.filter { !changed.contains($0.id) } + updated
                    items = try await store.records()
                }
                guard model.store === store, self.generation == epoch, !Task.isCancelled else { return }
                if model.busy {
                    for (id, paths) in batch { self.enqueue(id, paths) }
                    return
                }
                model.scanIssues = issues; model.noteProblems = notes
                if model.records != items { model.records = items }
                model.moveWarnings = recovery
                model.roots = roots
                let authorized = items.filter { item in
                    previous[item.id] != .some(item.location) && item.location?.inRegisteredFolder != false && !item.deleted && item.metadata.publicLookupAllowed == true &&
                    item.metadata.workflow == .reference && !PublicIdentifier.isInternalMetadata(item.metadata) && BibTeX.assess(item).status != .ready
                }
                if !authorized.isEmpty && model.matchingProgress == nil { model.startAutoMatch(authorized) }
                self.configure(model)
            } catch is CancellationError {} catch {
                if model.store === store { model.message = error.localizedDescription }
            }
        }
    }
}

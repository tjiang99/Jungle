import Darwin
import Foundation

enum FileState: String { case present, missing, changed, superseded }

struct IndexedLocation: Equatable {
    let rootID: String
    let rootURL: URL
    let relative: String
    let hash: String
    let fileID: String
    let stamp: String
    let state: FileState
    var inRegisteredFolder = true
}

struct ResearchRoot: Identifiable, Hashable {
    let id: String
    let url: URL
    let fileID: String
    let bookmark: Data?
    let directories: [String]
    let problem: String?
    var autoSync = true
    var lastSync: Date?
    var removedFolders: Set<String> = []
    var collectionAliases: [String: String] = [:]
    static func isIndividual(_ id: String) -> Bool { id.hasPrefix("file.v1.") }
    var isIndividual: Bool { Self.isIndividual(id) }
    var baseURL: URL { isIndividual ? url.deletingLastPathComponent() : url }

    func includes(_ relative: String) -> Bool {
        !removedFolders.contains { PhysicalPath.contains(relative, under: $0) }
    }

    func includes(_ file: URL) -> Bool {
        ImportFiles.within(file, url) && includes(String(file.standardizedFileURL.path.dropFirst(url.path.count + 1)))
    }
}

struct ScanIssue: Identifiable {
    let root: String
    let relative: String
    let reason: String
    let hash: String?
    var id: String { root + "/" + relative }
}

enum PhysicalPath {
    static func contains(_ relative: String, under folder: String) -> Bool {
        folder.isEmpty || relative == folder || relative.hasPrefix(folder + "/")
    }

    static func child(_ relative: String, in root: URL) throws -> URL {
        let parts = relative.components(separatedBy: "/")
        guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.hasPrefix(".") })
        else {
            throw LibraryError.message("Choose a visible relative path inside the registered directory.")
        }
        let url = root.appendingPathComponent(relative).standardizedFileURL
        guard url.resolvingSymlinksInPath().standardizedFileURL.path == url.path,
            ImportFiles.within(url, root)
        else {
            throw LibraryError.message(
                "A symbolic link or path outside the registered directory cannot be used.")
        }
        return url
    }
    static func file(_ relative: String, in root: URL) throws -> URL {
        let url = try child(relative, in: root)
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw LibraryError.message("The file is unavailable.")
        }
        return url
    }
    static func info(_ url: URL, directory: Bool = false) throws -> (id: String, stamp: String) {
        var s = stat()
        guard lstat(url.path, &s) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard (s.st_mode & S_IFMT) == (directory ? S_IFDIR : S_IFREG) else {
            throw LibraryError.message("Unexpected filesystem object.")
        }
        return (
            "\(s.st_dev):\(s.st_ino):\(s.st_birthtimespec.tv_sec):\(s.st_birthtimespec.tv_nsec)",
            "\(s.st_size):\(s.st_mtimespec.tv_sec):\(s.st_mtimespec.tv_nsec):\(s.st_ctimespec.tv_sec):\(s.st_ctimespec.tv_nsec)"
        )
    }
}

extension LibraryStore {
    private func removedFoldersByRoot() throws -> [String: Set<String>] {
        let prefix = "sync.removedFolders.v1."
        let pairs = try db.rows("SELECT key,value FROM catalog_settings WHERE key GLOB ?", [prefix + "*"]) {
            (String($0.text(0)!.dropFirst(prefix.count)), try JSONDecoder().decode(Set<String>.self, from: Data($0.text(1)!.utf8)))
        }
        return Dictionary(uniqueKeysWithValues: pairs)
    }

    private func saveRemovedFolders(_ paths: Set<String>, rootID: String) throws {
        try setSetting("sync.removedFolders.v1." + rootID, String(decoding: JSONEncoder().encode(paths.sorted()), as: UTF8.self))
    }

    func researchRoots(includeRemoved: Bool = false) throws -> [ResearchRoot] {
        let removed = try removedFoldersByRoot()
        let roots = try db.rows(
            """
            SELECT id,path,file_id,bookmark,directories,problem,
            (SELECT value FROM catalog_settings WHERE key='sync.enabled.'||id),
            (SELECT value FROM catalog_settings WHERE key='sync.success.'||id),
            (SELECT value FROM catalog_settings WHERE key='collection.alias.v1.'||id)
            FROM research_roots ORDER BY path
            """
        ) { row in
            let excluded = removed[row.text(0)!] ?? []
            let directories = try JSONDecoder().decode([String].self, from: Data((row.text(4) ?? "[]").utf8))
            return ResearchRoot(
                id: row.text(0)!, url: URL(fileURLWithPath: row.text(1)!), fileID: row.text(2)!,
                bookmark: row.text(3).flatMap { Data(base64Encoded: $0) },
                directories: directories.filter { path in !excluded.contains { PhysicalPath.contains(path, under: $0) } },
                problem: row.text(5), autoSync: row.text(6) != "0",
                lastSync: row.text(7).flatMap(Double.init).map(Date.init(timeIntervalSince1970:)), removedFolders: excluded,
                collectionAliases: try JSONDecoder().decode([String:String].self, from: Data((row.text(8) ?? "{}").utf8)))
        }
        if includeRemoved { return roots }
        let occupied = try Set(db.rows("SELECT DISTINCT root FROM indexed_files WHERE root GLOB 'file.v1.*' AND state<>'superseded'") { $0.text(0)! })
        return roots.filter { $0.includes("") && (!$0.isIndividual || occupied.contains($0.id)) }
    }
    func indexedLocations() throws -> [UUID: IndexedLocation] {
        let removed = try removedFoldersByRoot()
        let pairs = try db.rows(
            """
            SELECT i.document,i.root,r.path,i.relative,i.hash,i.file_id,i.stamp,i.state
            FROM indexed_files i JOIN research_roots r ON r.id=i.root
            """
        ) { row -> (UUID, IndexedLocation) in
            guard let id = UUID(uuidString: row.text(0) ?? ""),
                let state = FileState(rawValue: row.text(7) ?? "")
            else {
                throw LibraryError.message("Unrecognized indexed document identity.")
            }
            let rootID = row.text(1)!
            let storedURL = URL(fileURLWithPath: row.text(2)!)
            let relative = row.text(3)!
            let excluded = removed[rootID]?.contains { PhysicalPath.contains(relative, under: $0) } ?? false
            return (
                id,
                IndexedLocation(
                    rootID: rootID, rootURL: ResearchRoot.isIndividual(rootID) ? storedURL.deletingLastPathComponent() : storedURL, relative: relative,
                    hash: row.text(4)!, fileID: row.text(5)!, stamp: row.text(6)!, state: state,
                    inRegisteredFolder: !excluded)
            )
        }
        return Dictionary(uniqueKeysWithValues: pairs)
    }
    func issues() throws -> [ScanIssue] {
        try db.rows("SELECT root,relative,reason,hash FROM scan_issues ORDER BY relative") {
            ScanIssue(root: $0.text(0)!, relative: $0.text(1)!, reason: $0.text(2)!, hash: $0.text(3))
        }
    }
    func setting(_ key: String) throws -> String? {
        try db.rows("SELECT value FROM catalog_settings WHERE key=?", [key]) { $0.text(0)! }.first
    }
    func setSetting(_ key: String, _ value: String) throws {
        try db.execute("INSERT OR REPLACE INTO catalog_settings VALUES (?,?)", [key, value])
    }

    func removeFolder(rootID: String, relative: String) throws {
        try db.withWriter {
            guard let registered = try researchRoots().first(where: { $0.id == rootID }),
                  relative.isEmpty || registered.directories.contains(relative) else {
                throw LibraryError.message("The folder is no longer in Collections.")
            }
            guard try !pendingMoves().contains(where: {
                ($0.sourceRoot == rootID && PhysicalPath.contains($0.source, under: relative)) ||
                ($0.destinationRoot == rootID && PhysicalPath.contains($0.destination, under: relative))
            }) else { throw LibraryError.message("Finish the pending PDF move before removing this folder.") }
            try saveRemovedFolders(registered.removedFolders.union([relative]), rootID: rootID)
            if !registered.collectionAliases.isEmpty {
                try saveCollectionAliases(registered.collectionAliases.filter { !PhysicalPath.contains($0.key, under: relative) }, for: rootID)
            }
            if !registered.isIndividual {
                let folder = relative.isEmpty ? registered.url : registered.url.appendingPathComponent(relative)
                for child in try researchRoots() where child.id != rootID && ImportFiles.within(child.url, folder) {
                    try removeFolder(rootID: child.id, relative: "")
                }
            }
            for issue in try issues() where issue.root == rootID && PhysicalPath.contains(issue.relative, under: relative) {
                try db.execute("DELETE FROM scan_issues WHERE root=? AND relative=?", [rootID, issue.relative])
            }
        }
    }
    @discardableResult func register(_ picked: URL) throws -> String {
        let url = picked.standardizedFileURL
        let info = try PhysicalPath.info(url, directory: true)
        guard url.resolvingSymlinksInPath().path == url.path,
            !ImportFiles.within(url, root), !ImportFiles.within(root, url)
        else {
            throw LibraryError.message("Choose a physical directory separate from the catalog.")
        }
        return try db.withWriter {
            let roots = try researchRoots(includeRemoved: true)
            for existing in roots where !existing.isIndividual {
                if let vault = try mapping(existing.id)?.vault,
                    ImportFiles.within(url, vault) || ImportFiles.within(vault, url)
                {
                    throw LibraryError.message(
                        "Keep registered Finder roots separate from the configured vault.")
                }
            }
            for existing in roots.sorted(by: { $0.url.path.count > $1.url.path.count }) where !existing.isIndividual {
                if existing.fileID == info.id {
                    if !existing.includes("") {
                        try saveRemovedFolders(existing.removedFolders.subtracting([""]), rootID: existing.id)
                        try setSetting("sync.enabled." + existing.id, "1")
                        _ = try rootLocation(existing)
                    }
                    return existing.id
                }
                if existing.includes(""), ImportFiles.within(url, existing.url) {
                    let path = String(url.path.dropFirst(existing.url.path.count + 1))
                    if existing.includes(path) { return existing.id }
                    var remaining = existing.removedFolders
                    if remaining.remove(path) != nil && !remaining.contains(where: { PhysicalPath.contains(path, under: $0) }) {
                        try saveRemovedFolders(remaining, rootID: existing.id)
                        return existing.id
                    }
                }
                if existing.url.path == url.path {
                    throw LibraryError.message("A different folder now occupies this path. Use Locate Directory in Library Health to verify it.")
                }
            }
            let id = UUID().uuidString
            let bookmark = try url.bookmarkData(
                options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            try db.execute(
                "INSERT INTO research_roots(id,path,file_id,bookmark) VALUES (?,?,?,?)",
                [id, url.path, info.id, bookmark.base64EncodedString()])
            return id
        }
    }

    func rootLocation(_ root: ResearchRoot) throws -> URL {
        if root.isIndividual { return root.baseURL }
        if (try? PhysicalPath.info(root.url, directory: true).id) == root.fileID { return root.url }
        var stale = false
        if let data = root.bookmark,
            let target = try? URL(
                resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
                relativeTo: nil, bookmarkDataIsStale: &stale),
            (try? PhysicalPath.info(target, directory: true).id) == root.fileID,
            target.standardizedFileURL.path == target.resolvingSymlinksInPath().path
        {
            guard !ImportFiles.within(target, self.root), !ImportFiles.within(self.root, target) else {
                throw LibraryError.message("The moved directory overlaps the catalog.")
            }
            for other in try researchRoots() where !other.isIndividual {
                if let vault = try mapping(other.id)?.vault,
                    ImportFiles.within(target, vault) || ImportFiles.within(vault, target)
                {
                    throw LibraryError.message("The moved directory overlaps a linked vault.")
                }
            }
            try db.execute("UPDATE research_roots SET path=? WHERE id=?", [target.path, root.id])
            return target
        }
        throw LibraryError.message(
            "Registered directory unavailable or replaced. Reconnect or locate the original directory.")
    }

    func rescan() throws {
        for registered in try researchRoots() {
            _ = try syncRoot(registered.id)
        }
    }

    /// nil is a full reconciliation; event paths cover only a file or the affected subtree.
    @discardableResult
    func syncRoot(_ id: String, paths: Set<String>? = nil, automatic: Bool = false) throws -> Set<String> {
        try Task.checkCancellation()
        guard let registered = try researchRoots().first(where: { $0.id == id }),
              !automatic || registered.autoSync else { return [] }
        do {
            let retry: Set<String>
            if registered.isIndividual {
                let current = try followIndividual(registered)
                retry = try scan(current, paths: [current.url.lastPathComponent], automatic: automatic)
            } else {
                try followPickedFiles(in: registered, paths: paths)
                retry = try scan(registered, paths: paths, automatic: automatic)
            }
            if retry.isEmpty {
                try setSetting("sync.success." + id, String(Date().timeIntervalSince1970))
            }
            return retry
        } catch is CancellationError { throw CancellationError() }
        catch {
            try db.execute("UPDATE research_roots SET problem=? WHERE id=?", [error.localizedDescription, id])
            return []
        }
    }

    private func scan(_ registered: ResearchRoot, paths: Set<String>?, automatic: Bool) throws -> Set<String> {
        let folder = try rootLocation(registered)
        guard !ImportFiles.isIndexArtifact(folder, under: folder) else { throw LibraryError.message("The registered directory now contains a vault or a catalog. Check the directory mapping.") }
        let changes = paths?.filter { registered.includes($0) && !$0.split(separator: "/").contains(where: { $0.hasPrefix(".") }) }
        if changes?.isEmpty == true { return [] }
        let full = changes == nil || changes!.contains("")
        func covered(_ relative: String) -> Bool {
            full || changes!.contains { relative == $0 || relative.hasPrefix($0 + "/") }
        }
        var inputs: [URL] = []
        if full { inputs = [folder] }
        else {
            for path in changes! {
                guard let url = try? PhysicalPath.child(path, in: folder) else { continue }
                if ImportFiles.isIndexArtifact(url, under: folder) { continue }
                var st = stat()
                if lstat(url.path, &st) == 0 {
                    if !registered.isIndividual || (st.st_mode & S_IFMT) == S_IFREG { inputs.append(url) }
                }
                else if errno != ENOENT && errno != ENOTDIR { throw POSIXError(.EACCES) }
            }
        }
        var excluded = Set(registered.removedFolders.map { folder.appendingPathComponent($0) })
        if !registered.isIndividual {
            let nested = try researchRoots(includeRemoved: true).filter { !$0.isIndividual && $0.id != registered.id && ImportFiles.within($0.url, folder) }
            excluded.formUnion(nested.map(\.url))
        }
        let scan = try ImportFiles.discover(inputs, library: root, indexRoot: folder, excluding: excluded)
        if let unreadable = scan.unreadable.first {
            throw LibraryError.message("Could not read " + unreadable.path + ". Check access and sync again.")
        }
        var directories = Set(scan.directories.map {
            String($0.path.dropFirst(folder.path.count)).trimmingCharacters(
                in: CharacterSet(charactersIn: "/"))
        })
        if !full { directories.formUnion(registered.directories.filter { !covered($0) && !excluded.contains(folder.appendingPathComponent($0)) }) }
        let files = scan.files.map { String($0.path.dropFirst(folder.path.count + 1)) }
        for relative in files + Array(directories) {
            var parent = (relative as NSString).deletingLastPathComponent
            while !parent.isEmpty { directories.insert(parent); parent = (parent as NSString).deletingLastPathComponent }
        }
        let seen = Set(files)
        var retry = Set<String>()
        // Serialize the reconciliation with all catalog writers. A failed snapshot rolls back
        // missing-state changes, conflict decisions and inserts together.
        try db.transaction {
            guard try removedFoldersByRoot()[registered.id, default: []] == registered.removedFolders else { return }
            let initial = try indexedLocations().filter {
                let loc = $0.value
                return loc.rootID == registered.id && loc.inRegisteredFolder && loc.state != .superseded &&
                    !excluded.contains(where: { ImportFiles.within(folder.appendingPathComponent(loc.relative), $0) })
            }
            let reservations = try pendingMoves()
            let reserved = Set(reservations.filter { $0.destinationRoot == registered.id }.map(\.destination))
                .union(reservations.filter { $0.sourceRoot == registered.id }.map(\.source))
            let byPath = Dictionary(uniqueKeysWithValues: initial.map { ($0.value.relative, $0.key) })
            for (id, location) in initial where covered(location.relative) && !reserved.contains(location.relative) && !seen.contains(location.relative) {
                try db.execute("UPDATE indexed_files SET state='missing' WHERE document=?", [id.uuidString])
            }
            if full { try db.execute("DELETE FROM scan_issues WHERE root=?", [registered.id]) }
            else {
                for issue in try issues() where issue.root == registered.id && covered(issue.relative) {
                    try db.execute("DELETE FROM scan_issues WHERE root=? AND relative=?", [registered.id, issue.relative])
                }
            }
            let fsIDs = try files.map { try PhysicalPath.info(PhysicalPath.file($0, in: folder)).id }
            let frequency = Dictionary(grouping: fsIDs, by: { $0 }).mapValues(\.count)
            for (path, fsID) in zip(files, fsIDs) {
                try Task.checkCancellation()
                if reserved.contains(path) { continue }
                do {
                    let url = try PhysicalPath.file(path, in: folder)
                    let info = try PhysicalPath.info(url)
                    guard info.id == fsID else {
                        throw LibraryError.message("File moved while scanning. Rescan.")
                    }
                    let existing = byPath[path].flatMap { initial[$0] }
                    if let existing, existing.state == .present, existing.stamp == info.stamp,
                        existing.fileID == info.id
                    {
                        continue
                    }
                    let key = registered.id + "/" + path
                    if automatic {
                        let stamp = info.id + ":" + info.stamp
                        if pendingStability[key]?.stamp != stamp {
                            pendingStability[key] = (stamp, Date())
                        }
                        if let observed = pendingStability[key], Date().timeIntervalSince(observed.date) < 1.5 {
                            retry.insert(path)
                            continue
                        }
                    }
                    let handle = try FileHandle(forReadingFrom: url)
                    defer { try? handle.close() }
                    let size = try handle.seekToEnd()
                    try handle.seek(toOffset: size > 4096 ? size - 4096 : 0)
                    let tail = try handle.read(upToCount: 4096) ?? Data()
                    let end = tail.lastIndex { ![0, 9, 10, 12, 13, 32].contains($0) }
                    guard let end, tail[...end].suffix(5).elementsEqual("%%EOF".utf8) else {
                        pendingStability.removeValue(forKey: key)
                        try issue(registered.id, path, "Waiting for a complete PDF. Sync Now can retry this file.", nil)
                        continue
                    }
                    pendingStability.removeValue(forKey: key)
                    if reservations.contains(where: { $0.sourceID == info.id || $0.stageID == info.id }) { continue }
                    let hash = try PDFExtraction.hash(url)
                    guard info == (try PhysicalPath.info(url)) else {
                        throw LibraryError.message("File changed during fingerprinting. Rescan.")
                    }
                    if let id = byPath[path], let existing {
                        if hash == existing.hash {
                            try attach(id, registered.id, path, hash, info)
                        } else {
                            try db.execute(
                                "UPDATE indexed_files SET state='changed' WHERE document=?", [id.uuidString])
                            try issue(
                                registered.id, path,
                                "File contents changed. Keep a separate revision or explicitly accept these bytes.",
                                hash)
                        }
                        continue
                    }
                    let ignored = try db.rows(
                        "SELECT 1 FROM ignored_files WHERE root=? AND relative=? AND hash=?",
                        [registered.id, path, hash]
                    ) { _ in true }
                    if !ignored.isEmpty { continue }
                    if try setting("sync.excluded." + info.id) == hash { continue }
                    let moved = initial.filter {
                        guard !seen.contains($0.value.relative), $0.value.fileID == info.id, $0.value.hash == hash,
                              let old = try? PhysicalPath.child($0.value.relative, in: folder) else { return false }
                        var st = stat()
                        return lstat(old.path, &st) != 0 && (errno == ENOENT || errno == ENOTDIR)
                    }
                    if moved.count == 1, frequency[info.id] == 1, let id = moved.first?.key {
                        try attach(id, registered.id, path, hash, info)
                        continue
                    }
                    let matches = try db.rows(
                        "SELECT document FROM indexed_files WHERE hash=? UNION SELECT id FROM materials WHERE sha256=?",
                        [hash, hash]
                    ) { $0.text(0)! }
                    if !matches.isEmpty {
                        let known = try indexedLocations()
                        let candidates = matches.compactMap { UUID(uuidString:$0) }.compactMap { id in known[id].map { (id,$0) } }
                        if !registered.isIndividual, let individual = candidates.first(where: { _, old in
                            (ResearchRoot.isIndividual(old.rootID) || !old.inRegisteredFolder) && old.state != .superseded && old.fileID == info.id &&
                            old.rootURL.appendingPathComponent(old.relative).path == url.path
                        }) {
                            try attach(individual.0, registered.id, path, hash, info)
                            continue
                        }
                        if candidates.isEmpty, matches.count == 1, let id = UUID(uuidString: matches[0]),
                           try db.rows("SELECT 1 FROM materials WHERE id=? AND deleted=0 AND original_name=? AND sha256=?",
                                       [id.uuidString, url.lastPathComponent, hash], map: { _ in true }).first == true {
                            try attach(id, registered.id, path, hash, info)
                            continue
                        }
                        var sourceStat = stat()
                        let sameFile = candidates.filter { $0.1.inRegisteredFolder && $0.1.fileID == info.id && $0.1.state != .superseded }
                        if sameFile.count == 1, let (id,old) = sameFile.first, old.rootID != registered.id,
                           lstat(url.path,&sourceStat) == 0, sourceStat.st_nlink == 1,
                           let oldRoot = try researchRoots().first(where:{ $0.id == old.rootID }),
                           (try? PhysicalPath.info(oldRoot.url,directory:true).id) == oldRoot.fileID,
                           let oldURL = try? PhysicalPath.child(old.relative,in:oldRoot.url),
                           lstat(oldURL.path,&sourceStat) != 0, errno == ENOENT {
                            try attach(id,registered.id,path,hash,info)
                            continue
                        }
                        // Two simultaneously present files in different directories have distinct physical identities.
                        if candidates.count == matches.count, !candidates.isEmpty, candidates.allSatisfy({ _,old in
                            guard old.inRegisteredFolder, old.state == .present, let original = try? PhysicalPath.file(old.relative,in:old.rootURL),
                                  original.deletingLastPathComponent() != url.deletingLastPathComponent(),
                                  let current = try? PhysicalPath.info(original) else { return false }
                            return current.id == old.fileID && current.stamp == old.stamp
                        }) {
                            let metadata = try PDFExtraction.inspect(url).metadata
                            guard info == (try PhysicalPath.info(url)) else { throw LibraryError.message("PDF changed during extraction. Rescan.") }
                            _ = try insertIndexed(metadata,registered.id,path,hash,info)
                            continue
                        }
                        try issue(
                            registered.id, path,
                            "Identical bytes already cataloged. Review the physical copy or relink a missing record.",
                            hash)
                        continue
                    }
                    let metadata = try PDFExtraction.inspect(url).metadata
                    let noteID = metadata[.noteID]
                    let related = try db.rows(
                        "SELECT id FROM materials WHERE doi_key=? OR arxiv_key=? OR (? != '' AND json_extract(metadata_json,'$.fields.noteID')=? COLLATE NOCASE) LIMIT 1",
                        [metadata.identifier(.doi), metadata.identifier(.arxiv), noteID, noteID]
                    ) { _ in true }
                    if !related.isEmpty {
                        try issue(
                            registered.id, path,
                            "Related identifier with different bytes. Review as a separate version.", hash)
                        continue
                    }
                    guard info == (try PhysicalPath.info(url)) else {
                        throw LibraryError.message("File changed during extraction. Rescan.")
                    }
                    _ = try insertIndexed(metadata, registered.id, path, hash, info)
                } catch is CancellationError { throw CancellationError() } catch {
                    try issue(registered.id, path, error.localizedDescription, nil)
                }
            }
            try db.execute(
                "UPDATE research_roots SET directories=?, problem=NULL WHERE id=?",
                [String(decoding: try JSONEncoder().encode(directories.sorted()), as: UTF8.self), registered.id])
        }
        return retry
    }

    func issue(_ root: String, _ path: String, _ reason: String, _ hash: String?) throws {
        try db.execute(
            "INSERT OR REPLACE INTO scan_issues VALUES (?,?,?,?)", [root, path, reason, hash])
    }
    func queueNoteMove(_ id: UUID, oldPDF: URL) throws {
        try db.execute("""
            INSERT OR IGNORE INTO catalog_settings(key,value)
            SELECT ?,? FROM materials WHERE id=? AND length(json_extract(metadata_json,'$.fields.notePath'))>0
            """, ["note.move." + id.uuidString, oldPDF.absoluteString, id.uuidString])
    }
    func attach(
        _ id: UUID, _ root: String, _ path: String, _ hash: String, _ info: (id: String, stamp: String)
    ) throws {
        guard let storedPath = try db.rows("SELECT path FROM research_roots WHERE id=?", [root], map: { $0.text(0)! }).first else {
            throw LibraryError.message("The source is no longer in Collections.")
        }
        let storedURL = URL(fileURLWithPath: storedPath)
        let url = ResearchRoot.isIndividual(root) ? storedURL : storedURL.appendingPathComponent(path)
        if let prior = try db.rows("SELECT r.path,i.relative,i.root FROM indexed_files i JOIN research_roots r ON r.id=i.root WHERE i.document=? AND (i.root<>? OR i.relative<>?)", [id.uuidString,root,path], map: { row in
            let stored = URL(fileURLWithPath: row.text(0)!)
            return ResearchRoot.isIndividual(row.text(2)!) ? stored : stored.appendingPathComponent(row.text(1)!)
        }).first, prior.path != url.path {
            try queueNoteMove(id, oldPDF: prior)
        }
        try db.execute(
            "INSERT INTO indexed_files VALUES (?,?,?,?,?,?,'present') ON CONFLICT(document) DO UPDATE SET root=excluded.root,relative=excluded.relative,hash=excluded.hash,file_id=excluded.file_id,stamp=excluded.stamp,state='present'",
            [id.uuidString, root, path, hash, info.id, info.stamp])
        if ResearchRoot.isIndividual(root) {
            let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            try db.execute("UPDATE research_roots SET file_id=?,bookmark=? WHERE id=?", [info.id,bookmark.base64EncodedString(),root])
        } else if try setting("pickedFile.v1." + id.uuidString) != nil {
            try bookmarkPickedFile(id, at: url)
        }
    }
    private func insertIndexed(
        _ metadata: Metadata, _ root: String, _ path: String, _ hash: String,
        _ info: (id: String, stamp: String)
    ) throws -> UUID {
        var values = metadata
        values.pendingFields = values.populatedKeys
        let id = UUID()
        let now = String(Date().timeIntervalSince1970)
        try db.execute("SAVEPOINT new_indexed_document")
        do {
            try db.execute(
                "INSERT INTO materials(id,metadata_json,reading,imported,modified,revision,verified,original_name,doi_key,arxiv_key) VALUES (?,?,'Unread',?,?,1,0,?,?,?)",
                [
                    id.uuidString, String(decoding: try JSONEncoder().encode(values), as: UTF8.self), now,
                    now, (path as NSString).lastPathComponent, values.identifier(.doi),
                    values.identifier(.arxiv),
                ])
            try attach(id, root, path, hash, info)
            try db.execute("RELEASE new_indexed_document")
            return id
        } catch {
            try db.execute("ROLLBACK TO new_indexed_document")
            try db.execute("RELEASE new_indexed_document")
            throw error
        }
    }
    enum Decision { case separate, accept, ignore }
    func resolve(_ issue: ScanIssue, decision: Decision) throws {
        guard let root = try researchRoots().first(where: { $0.id == issue.root && $0.includes(issue.relative) }),
            let expected = issue.hash
        else {
            throw LibraryError.message("Rescan after repairing the source.")
        }
        let url = try PhysicalPath.file(issue.relative, in: rootLocation(root))
        try db.transaction {
            let info = try PhysicalPath.info(url)
            guard try PDFExtraction.hash(url) == expected,
                try db.rows(
                    "SELECT hash FROM scan_issues WHERE root=? AND relative=?", [root.id, issue.relative],
                    map: { $0.text(0) }) == [expected]
            else {
                throw LibraryError.message("The conflict changed. Rescan before resolving it.")
            }
            let older = try indexedLocations().first {
                $0.value.rootID == root.id && $0.value.relative == issue.relative
                    && $0.value.state == .changed
            }
            switch decision {
            case .ignore:
                guard older == nil else {
                    throw LibraryError.message("Select how to handle the changed revision.")
                }
                try db.execute(
                    "INSERT OR REPLACE INTO ignored_files VALUES (?,?,?)",
                    [root.id, issue.relative, expected])
            case .accept:
                guard let older else { throw LibraryError.message("No existing record at this path.") }
                try attach(older.key, root.id, issue.relative, expected, info)
            case .separate:
                let values = try PDFExtraction.inspect(url).metadata
                if let older {
                    try db.execute(
                        "UPDATE indexed_files SET state='superseded' WHERE document=?", [older.key.uuidString])
                }
                _ = try insertIndexed(values, root.id, issue.relative, expected, info)
            }
            guard info == (try PhysicalPath.info(url)) else {
                throw LibraryError.message("The source changed during the decision.")
            }
            try db.execute(
                "DELETE FROM scan_issues WHERE root=? AND relative=?", [root.id, issue.relative])
        }
    }

    func relink(_ item: Material, to url: URL) throws {
        guard url.pathExtension.lowercased() == "pdf", !ImportFiles.within(url, root),
              url.standardizedFileURL.path == url.resolvingSymlinksInPath().path else {
            throw LibraryError.message("Select the original Finder PDF.")
        }
        try db.transaction {
            guard let current = try indexedLocations()[item.id], current == item.location,
                [.missing, .superseded].contains(current.state)
            else { throw LibraryError.message("Rescan before relinking a missing file.") }
            let info = try PhysicalPath.info(url)
            guard try PDFExtraction.hash(url) == current.hash, info == (try PhysicalPath.info(url))
            else {
                throw LibraryError.message(
                    "This file has different bytes. Add it as a separate version.")
            }
            let (id, path) = try sourceTarget(for: url, identity: info.id)
            try attach(item.id, id, path, current.hash, info)
            try bookmarkPickedFile(item.id, at: url)
            try db.execute("DELETE FROM scan_issues WHERE root=? AND relative=?", [id, path])
        }
    }
}

extension LibraryStore {
    func importPhysical(_ sources: [URL], destination: URL?) throws {
        let roots = try researchRoots()
        // Registered inputs are indexed in place by the following rescan. Walking
        // them as external sources would offer to copy their removed subfolders.
        let externalSources = sources.filter { source in !roots.contains { $0.includes(source) } }
        let scan = try ImportFiles.discover(externalSources, library: root)
        if !scan.unreadable.isEmpty {
            throw LibraryError.message("Some import sources are unreadable. Check access and try again.")
        }
        for url in scan.files {
            if roots.contains(where: { $0.includes(url) }) { continue }
            guard let destination,
                let targetRoot = roots.first(where: { $0.includes(destination) })
            else {
                throw LibraryError.message("Choose a destination in a registered Finder directory.")
            }
            let base = try rootLocation(targetRoot)
            var directory = destination.standardizedFileURL
            guard directory.path == directory.resolvingSymlinksInPath().path,
                ImportFiles.within(directory, base)
            else { throw LibraryError.message("The destination changed.") }
            if let suffix = scan.collections[url] {
                directory = try PhysicalPath.child(suffix, in: directory)
            }
            guard targetRoot.includes(directory) else { throw LibraryError.message("The destination folder was removed from Jungle.") }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let target = try PhysicalPath.child(url.lastPathComponent, in: directory)
            if FileManager.default.fileExists(atPath: target.path) {
                if try PDFExtraction.hash(target) == PDFExtraction.hash(url) { continue }
                throw LibraryError.message(
                    "A different file already exists at " + target.path + ". Choose another destination.")
            }
            let temp = try FileManager.default.url(
                for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: directory, create: true
            )
            defer { try? FileManager.default.removeItem(at: temp) }
            let stage = try StagedPDF(in: temp)
            _ = try stage.copy(from: url)
            _ = try PDFExtraction.inspect(stage.url)
            guard link(stage.url.path, target.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
    }
}

extension LibraryStore {
    // The original managed copy stays recorded and is recoverable under the old hash.
    func convertManaged(_ item: Material, to url: URL) throws {
        guard item.location == nil, let hash = item.hash, url.pathExtension.lowercased() == "pdf",
              url.standardizedFileURL.path == url.resolvingSymlinksInPath().path, !ImportFiles.within(url, root)
        else {
            throw LibraryError.message("Select the original Finder PDF.")
        }
        try db.transaction {
            guard
                try db.rows(
                    "SELECT 1 FROM materials WHERE id=? AND revision=? AND sha256=? AND deleted=0",
                    [item.id.uuidString, String(item.revision), hash], map: { _ in true }) == [true],
                try indexedLocations()[item.id] == nil
            else { throw LibraryError.message("The record changed. Refresh before conversion.") }
            let info = try PhysicalPath.info(url)
            guard try PDFExtraction.hash(url) == hash, info == (try PhysicalPath.info(url)) else {
                throw LibraryError.message("The selected original differs from the managed copy.")
            }
            let (id, relative) = try sourceTarget(for: url, identity: info.id)
            try attach(item.id, id, relative, hash, info)
            try bookmarkPickedFile(item.id, at: url)
            try db.execute("UPDATE materials SET revision=revision+1 WHERE id=?", [item.id.uuidString])
        }
    }
}

extension LibraryStore {
    func locateRoot(_ registered: ResearchRoot, at selected: URL) throws {
        let folder = selected.standardizedFileURL
        guard folder.path == folder.resolvingSymlinksInPath().path,
            !ImportFiles.within(folder, root), !ImportFiles.within(root, folder)
        else {
            throw LibraryError.message("Select a separate Finder research directory.")
        }
        try db.transaction {
            let all = try researchRoots()
            guard let current = all.first(where: { $0.id == registered.id }), current == registered else {
                throw LibraryError.message("Refresh the directory list before relinking.")
            }
            for other in all where !other.isIndividual {
                if let vault = try mapping(other.id)?.vault,
                    ImportFiles.within(folder, vault) || ImportFiles.within(vault, folder)
                {
                    throw LibraryError.message("Select a directory separate from the configured vault.")
                }
            }
            let info = try PhysicalPath.info(folder, directory: true)
            if info.id != current.fileID {
                let known = try indexedLocations().values.filter {
                    $0.rootID == current.id && $0.state != .superseded
                }
                guard !known.isEmpty else {
                    throw LibraryError.message("No known fingerprints can verify this replacement directory.")
                }
                for loc in known {
                    guard try PDFExtraction.hash(PhysicalPath.file(loc.relative, in: folder)) == loc.hash
                    else {
                        throw LibraryError.message(
                            "The selected directory does not match every cataloged file. Relink individual files instead."
                        )
                    }
                }
            }
            let bookmark = try folder.bookmarkData(
                options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            try db.execute(
                "UPDATE research_roots SET path=?, file_id=?, bookmark=?, problem=NULL WHERE id=?",
                [folder.path, info.id, bookmark.base64EncodedString(), current.id])
        }
    }
}

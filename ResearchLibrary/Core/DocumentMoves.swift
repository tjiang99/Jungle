import Darwin
import Foundation

/// A durable intent is committed before touching either PDF. Recovery accepts only
/// the recorded file identity and SHA-256, never an unrelated file at the same path.
struct PDFMove: Codable {
    let document: UUID
    let sourceRoot: String?
    let source: String
    let sourceID: String
    let hash: String
    let destinationRoot: String
    let destination: String
    let parentID: String
    var stageName: String
    var stageID: String?
    var key: String { "move.v1." + document.uuidString }
}

extension LibraryStore {
    func pendingMoves() throws -> [PDFMove] {
        try db.rows("SELECT value FROM catalog_settings WHERE key LIKE 'move.v1.%' ORDER BY key") {
            try JSONDecoder().decode(PDFMove.self, from: Data(($0.text(0) ?? "").utf8))
        }
    }

    private func saveMove(_ move: PDFMove) throws {
        try setSetting(move.key, String(decoding: JSONEncoder().encode(move), as: UTF8.self))
    }

    private func movePaths(_ m: PDFMove) throws -> (URL, URL) {
        guard m.stageName.hasPrefix(".jungle-moving-"),
              UUID(uuidString: String(m.stageName.dropFirst(".jungle-moving-".count))) != nil else {
            throw LibraryError.message("Invalid private staging name.")
        }
        let roots = try researchRoots()
        guard let dest = roots.first(where: { $0.id == m.destinationRoot && $0.includes(m.destination) }) else { throw LibraryError.message("Destination root unavailable.") }
        let base = try rootLocation(dest)
        let target = try PhysicalPath.child(m.destination, in: base)
        guard try PhysicalPath.info(target.deletingLastPathComponent(), directory: true).id == m.parentID,
              !ImportFiles.isIndexArtifact(target, under: base) else { throw LibraryError.message("The destination folder changed. Reconnect it and sync again.") }
        if let sourceRoot = m.sourceRoot {
            guard let src = roots.first(where: { $0.id == sourceRoot && $0.includes(m.source) }) else { throw LibraryError.message("Source root unavailable.") }
            return (try PhysicalPath.child(m.source, in: rootLocation(src)), target)
        }
        guard m.source == "PDFs/" + m.hash + ".pdf" else { throw LibraryError.message("Invalid managed PDF path.") }
        return (try PhysicalPath.child(m.source, in: root), target)
    }

    private func existsForMove(_ url: URL) throws -> Bool {
        var st = stat()
        if lstat(url.path, &st) == 0 { return true }
        if errno == ENOENT { return false }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    private func verify(_ url: URL, identity: String, hash: String) throws {
        let before = try PhysicalPath.info(url)
        guard before.id == identity, try PDFExtraction.hash(url) == hash,
              try PhysicalPath.info(url) == before else {
            throw LibraryError.message("The PDF changed at \(url.lastPathComponent). Both paths were left for review.")
        }
    }

    /// Check the entire selection before publishing any intent. Same-folder items are no-ops.
    func planMoves(_ items: [Material], to rootID: String, directory: String) throws -> [PDFMove] {
        guard let dest = try researchRoots().first(where: { !$0.isIndividual && $0.id == rootID && $0.includes(directory) }) else { throw LibraryError.message("Select a destination folder in Collections.") }
        let folder = try rootLocation(dest)
        let parent = directory.isEmpty ? folder : try PhysicalPath.child(directory, in: folder)
        let parentID = try PhysicalPath.info(parent, directory: true).id
        guard access(parent.path, W_OK | X_OK) == 0, !ImportFiles.isIndexArtifact(parent, under: folder) else { throw LibraryError.message("The destination is unavailable or not writable.") }
        let current = Dictionary(uniqueKeysWithValues: try records().map { ($0.id, $0) })
        let pending = try pendingMoves()
        let siblings = try FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey], options: [.skipsHiddenFiles])
            .filter { $0.pathExtension.lowercased() == "pdf" }
        var checkedHashes = [URL: String]()
        var inventories = [URL: [NoteFiles.Entry]]()
        var names = Set<String>()
        var moves: [PDFMove] = []
        for selected in items {
            guard current[selected.id]?.location?.inRegisteredFolder != false else {
                throw LibraryError.message("Register the source folder again before moving its PDF in Jungle.")
            }
            guard let item = current[selected.id], !item.deleted, item.revision == selected.revision,
                  let source = pdfURL(for: item), let hash = item.location?.hash ?? item.hash,
                  let relative = item.location?.relative ?? item.pdfPath else {
                throw LibraryError.message("There is no current, available PDF for \(selected.displayTitle). Sync the folder and retry.")
            }
            guard !pending.contains(where: { $0.document == item.id }) else { throw LibraryError.message("This document already has a pending move. Use Sync Now to recover it.") }
            let name = item.location == nil ? (item.originalName ?? source.lastPathComponent) : source.lastPathComponent
            guard (name as NSString).lastPathComponent == name, !name.hasPrefix("."), (name as NSString).pathExtension.lowercased() == "pdf" else { throw LibraryError.message("Invalid destination filename.") }
            let target = directory.isEmpty ? name : directory + "/" + name
            let url = try PhysicalPath.child(target, in: folder)
            guard names.insert(target.precomposedStringWithCanonicalMapping.lowercased()).inserted else { throw LibraryError.message("Two selected PDFs have the same destination filename: \(name).") }
            if url.path == source.path { continue }
            guard !(try existsForMove(url)),
                  !current.values.contains(where: { $0.location?.rootID == rootID && $0.location?.relative == target && $0.location?.state != .superseded }),
                  !pending.contains(where: { $0.destinationRoot == rootID && $0.destination == target })
            else { throw LibraryError.message("A file or catalog record already occupies \(name). Nothing will be overwritten.") }
            guard !moves.contains(where: { $0.hash == hash }) else {
                throw LibraryError.message("Two selected PDFs have identical contents. Move them separately after review.")
            }
            guard !current.values.contains(where: {
                guard $0.id != item.id, let other = $0.location, other.rootID == rootID, other.hash == hash, other.state == .present else { return false }
                return (other.relative as NSString).deletingLastPathComponent == directory
            }) else { throw LibraryError.message("The destination already contains a cataloged copy of \(name).") }
            let bytes = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize
            for other in siblings {
                let info = try other.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true, bytes == info.fileSize else { continue }
                if checkedHashes[other] == nil { checkedHashes[other] = try PDFExtraction.hash(other) }
                if checkedHashes[other] == hash {
                    throw LibraryError.message("The destination already contains the same PDF under " + other.lastPathComponent + ".")
                }
            }
            if !item.metadata[.notePath].isEmpty {
                guard item.metadata[.vault].hasPrefix("/") else { throw LibraryError.message("Reconnect this document’s Obsidian note before moving its PDF.") }
                let vault = URL(fileURLWithPath: item.metadata[.vault])
                if inventories[vault] == nil { inventories[vault] = try NoteFiles.inventory(vault) }
                let entries = inventories[vault] ?? []
                let matches = entries.filter { $0.id == item.id }
                let legacy = matches.isEmpty && entries.contains { $0.id == nil && $0.relative == item.metadata[.notePath] }
                guard matches.count == 1 || legacy else { throw LibraryError.message("Resolve the missing or ambiguous note for " + item.displayTitle + " in Library health before moving its PDF.") }
            }
            guard access(source.deletingLastPathComponent().path, W_OK | X_OK) == 0 else { throw LibraryError.message("The source folder is not writable.") }
            let identity = try PhysicalPath.info(source).id
            try verify(source, identity: identity, hash: hash)
            moves.append(PDFMove(document: item.id, sourceRoot: item.location?.rootID, source: relative, sourceID: identity, hash: hash, destinationRoot: rootID, destination: target, parentID: parentID, stageName: ".jungle-moving-" + UUID().uuidString))
        }
        return moves
    }

    func beginMove(_ move: PDFMove) throws {
        try db.transaction {
            guard try setting(move.key) == nil,
                  try db.rows("""
                      SELECT 1 FROM materials m LEFT JOIN indexed_files i ON i.document=m.id
                      WHERE m.id=? AND m.deleted=0 AND i.root IS ?
                      AND coalesce(i.relative,m.pdf_path)=? AND coalesce(i.hash,m.sha256)=?
                      """, [move.document.uuidString, move.sourceRoot, move.source, move.hash], map: { _ in true }).first == true
            else { throw LibraryError.message("Move selection changed.") }
            let (src, dst) = try movePaths(move)
            try verify(src, identity: move.sourceID, hash: move.hash)
            guard !(try existsForMove(dst)) else { throw LibraryError.message("Destination already exists.") }
            try saveMove(move)
        }
    }

    func finishMove(_ id: UUID) throws {
        guard var move = try pendingMoves().first(where: { $0.document == id }) else { return }
        let (source, target) = try movePaths(move)
        let parent = target.deletingLastPathComponent()
        var stage = parent.appendingPathComponent(move.stageName)
        let crossVolume = move.sourceID.split(separator: ":").first != move.parentID.split(separator: ":").first
        // Persist the staging inode in a separate commit. An interruption during
        // copying can then safely rewrite this private file and verify it again.
        if crossVolume && move.stageID == nil {
            try db.transaction {
                guard let latest = try pendingMoves().first(where: { $0.document == id }) else { return }
                move = latest
                stage = parent.appendingPathComponent(move.stageName)
                if move.stageID != nil { return }
                if try existsForMove(stage) {
                    move.stageName = ".jungle-moving-" + UUID().uuidString
                    stage = parent.appendingPathComponent(move.stageName)
                }
                try verify(source, identity: move.sourceID, hash: move.hash)
                let fd = Darwin.open(stage.path, O_RDWR | O_EXCL | O_CREAT | O_NOFOLLOW, 0o600)
                guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                defer { close(fd) }
                move.stageID = try PhysicalPath.info(stage).id
                try saveMove(move)
            }
        }
        try db.transaction {
            guard try setting(move.key) != nil else { return }
            _ = try movePaths(move)
            let identity = move.stageID ?? move.sourceID
            if !(try existsForMove(target)) {
                try verify(source, identity: move.sourceID, hash: move.hash)
                if crossVolume {
                    guard try PhysicalPath.info(stage).id == identity else { throw LibraryError.message("The private move staging file changed.") }
                    var st = stat()
                    guard lstat(stage.path, &st) == 0, st.st_nlink == 1 else { throw LibraryError.message("The private staging path is no longer exclusive.") }
                    let input = try FileHandle(forReadingFrom: source)
                    defer { try? input.close() }
                    let fd = Darwin.open(stage.path, O_WRONLY | O_NOFOLLOW)
                    guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                    let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                    defer { try? output.close() }
                    var opened = stat()
                    guard fstat(fd, &opened) == 0, opened.st_ino == st.st_ino, opened.st_dev == st.st_dev,
                          opened.st_nlink == 1 else { throw LibraryError.message("Staging file changed before copying.") }
                    try output.truncate(atOffset: 0)
                    guard fcopyfile(input.fileDescriptor, fd, nil, copyfile_flags_t(COPYFILE_DATA | COPYFILE_XATTR | COPYFILE_ACL)) == 0 else {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                    var sourceAttributes = stat()
                    guard fstat(input.fileDescriptor, &sourceAttributes) == 0,
                          fchmod(fd, sourceAttributes.st_mode & 0o777) == 0 else {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                    try output.synchronize()
                    try verify(stage, identity: identity, hash: move.hash)
                }
                let candidate = crossVolume ? stage : source
                let result = !crossVolume && move.sourceRoot == nil
                    ? link(candidate.path, target.path)
                    : renamex_np(candidate.path, target.path, UInt32(RENAME_EXCL))
                guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            }
            try verify(target, identity: identity, hash: move.hash)
            if !crossVolume, move.sourceRoot != nil, try existsForMove(source) {
                throw LibraryError.message("Both paths exist. Inspect the two files before retrying.")
            }
            if crossVolume, move.sourceRoot != nil, try existsForMove(source) {
                try verify(source, identity: move.sourceID, hash: move.hash)
                guard unlink(source.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            }
            try attach(id, move.destinationRoot, move.destination, move.hash, PhysicalPath.info(target))
            if move.sourceRoot == nil {
                try db.execute("INSERT OR IGNORE INTO pending_pdf_removal VALUES (?)", [move.hash])
            }
            try db.execute("UPDATE materials SET pdf_path=NULL,sha256=NULL,revision=revision+1,modified=? WHERE id=?", [String(Date().timeIntervalSince1970),id.uuidString])
            try db.execute("DELETE FROM scan_issues WHERE root=? AND relative=?", [move.destinationRoot,move.destination])
            try db.execute("DELETE FROM catalog_settings WHERE key=?", [move.key])
            if move.sourceRoot == nil { try queueNoteMove(id, oldPDF: source) }
        }
        try Self.finishRemovals(root: root, db: db)
    }

    func recoverMoves() throws -> [String] {
        var errors: [String] = []
        for move in try pendingMoves() {
            do { try finishMove(move.document) } catch { errors.append((move.destination as NSString).lastPathComponent + ": " + error.localizedDescription) }
        }
        return errors
    }
}

import Foundation

extension LibraryStore {
    func saveCollectionAliases(_ aliases: [String:String], for id: String) throws {
        try setSetting("collection.alias.v1." + id, String(decoding: JSONEncoder().encode(aliases), as: UTF8.self))
    }

    func connectCollection(_ name: String, to url: URL) throws -> String {
        try db.transaction {
            let id = try register(url)
            guard let folder = try researchRoots().first(where: { $0.id == id }) else {
                throw LibraryError.message("The source folder is unavailable.")
            }
            let relative = String(url.standardizedFileURL.path.dropFirst(folder.url.path.count + 1))
            var aliases = folder.collectionAliases
            aliases[relative] = name
            try saveCollectionAliases(aliases, for: id)
            return id
        }
    }
    func bookmarkPickedFile(_ id: UUID, at url: URL) throws {
        let data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        try setSetting("pickedFile.v1." + id.uuidString, data.base64EncodedString())
    }

    func sourceTarget(for url: URL, identity: String) throws -> (id: String, relative: String) {
        let owners = try researchRoots().filter { !$0.isIndividual && $0.includes(url) }
        if let folder = owners.max(by: { $0.url.path.count < $1.url.path.count }) {
            return (folder.id, String(url.path.dropFirst(folder.url.path.count + 1)))
        }
        return try (individualRoot(for: url, identity: identity), url.lastPathComponent)
    }

    private func individualRoot(for url: URL, identity: String) throws -> String {
        if let id = try db.rows("SELECT id FROM research_roots WHERE path=?", [url.path], map: { $0.text(0)! }).first {
            guard ResearchRoot.isIndividual(id) else { throw LibraryError.message("A collection folder previously occupied this path.") }
            try db.execute("DELETE FROM catalog_settings WHERE key=?", ["sync.removedFolders.v1." + id])
            return id
        }
        let id = "file.v1." + UUID().uuidString
        let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        try db.execute("INSERT INTO research_roots(id,path,file_id,bookmark) VALUES(?,?,?,?)", [id,url.path,identity,bookmark.base64EncodedString()])
        return id
    }

    func followPickedFiles(in folder: ResearchRoot, paths: Set<String>?) throws {
        let entries = try db.rows("""
            SELECT i.document,i.relative,i.hash,i.file_id,c.value FROM indexed_files i JOIN catalog_settings c
            ON c.key='pickedFile.v1.'||i.document WHERE i.root=? AND i.state<>'superseded'
            """, [folder.id]) { ($0.text(0)!, $0.text(1)!, $0.text(2)!, $0.text(3)!, $0.text(4)!) }
        for (document, relative, hash, fileID, raw) in entries where folder.includes(relative) {
            if let paths, !paths.contains(where: { PhysicalPath.contains(relative, under: $0) }) { continue }
            let old = folder.url.appendingPathComponent(relative)
            if (try? PhysicalPath.info(old).id) == fileID { continue }
            var stale = false
            guard let data = Data(base64Encoded: raw), let id = UUID(uuidString: document),
                  let target = try? URL(resolvingBookmarkData: data, options: [.withoutUI,.withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale).standardizedFileURL,
                  target.path != old.path, target.pathExtension.lowercased() == "pdf", target.path == target.resolvingSymlinksInPath().path,
                  !ImportFiles.within(target, root), let info = try? PhysicalPath.info(target), info.id == fileID else { continue }
            try db.withWriter {
                guard try setting("move.v1." + document) == nil,
                      let loc = try indexedLocations()[id], loc.inRegisteredFolder, loc.rootID == folder.id, loc.relative == relative else { return }
                let (dst, path) = try sourceTarget(for: target, identity: fileID)
                let digest = try PDFExtraction.hash(target)
                guard try PhysicalPath.info(target) == info else { throw LibraryError.message("PDF changed during synchronization.") }
                try attach(id, dst, path, hash, info)
                if digest != hash {
                    try db.execute("UPDATE indexed_files SET state='changed' WHERE document=?", [document])
                    try issue(dst, path, "The moved PDF has new contents. Review the revision.", digest)
                }
            }
        }
    }

    /// Called inside the same writer transaction that saves the reviewed metadata.
    func addReviewedSource(_ url: URL, draft: ImportDraft, metadataJSON: String, metadata: Metadata,
                           reading: ReadingState, verified: Bool) throws -> UUID {
        let info = try PhysicalPath.info(url)
        guard url.pathExtension.lowercased() == "pdf", info.id == draft.sourceID,
              try PDFExtraction.hash(url) == draft.hash, try PhysicalPath.info(url) == info else {
            throw LibraryError.message("The original PDF changed. Reopen it for review.")
        }
        let (rootID, relative) = try sourceTarget(for: url, identity: info.id)
        let locations = try indexedLocations()
        let atPath = locations.first { _, loc in
            loc.state != .superseded && loc.rootURL.appendingPathComponent(loc.relative).path == url.path
        }
        if let (id, loc) = atPath {
            guard loc.hash == draft.hash else { throw LibraryError.message("This PDF has changed. Use Sync Now and review its revision in Library Health.") }
            guard try pendingMoves().allSatisfy({ $0.document != id }) else { throw LibraryError.message("Finish the pending PDF move first.") }
            try attach(id, rootID, relative, draft.hash, info)
            try bookmarkPickedFile(id, at: url)
            return id
        }
        // Older managed imports have a verified digest and a filename, but no original path.
        let prior = try db.rows("""
            SELECT id FROM materials WHERE sha256=? AND original_name=? AND deleted=0
            AND NOT EXISTS (SELECT 1 FROM indexed_files WHERE document=materials.id)
            """, [draft.hash,url.lastPathComponent]) { UUID(uuidString: $0.text(0)!)! }.first
        if let prior {
            try attach(prior, rootID, relative, draft.hash, info)
            try bookmarkPickedFile(prior, at: url)
            return prior
        }
        try checkCitation(metadata, excluding: nil)
        let id = UUID(), now = String(Date().timeIntervalSince1970)
        try db.execute("""
            INSERT INTO materials(id,metadata_json,reading,imported,modified,revision,verified,original_name,doi_key,arxiv_key)
            VALUES(?,?,?,?,?,1,?,?,?,?)
            """, [id.uuidString,metadataJSON,reading.rawValue,now,now,verified ? "1" : "0",url.lastPathComponent,
                  metadata.identifier(.doi),metadata.identifier(.arxiv)])
        try attach(id, rootID, relative, draft.hash, info)
        try bookmarkPickedFile(id, at: url)
        try recordCatalogCounts(event: "insert")
        return id
    }

    /// The bookmark tracks the selected file across Finder renames and same-volume moves.
    /// A file at the previous path is still subject to the regular hash/revision decision.
    func followIndividual(_ source: ResearchRoot) throws -> ResearchRoot {
        if (try? PhysicalPath.info(source.url).id) == source.fileID { return source }
        var stale = false
        guard let data = source.bookmark,
              let resolved = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
                                      relativeTo: nil, bookmarkDataIsStale: &stale) else { return source }
        let url = resolved.standardizedFileURL
        guard url.path != source.url.path, url.pathExtension.lowercased() == "pdf",
              url.path == url.resolvingSymlinksInPath().path, !ImportFiles.within(url, root),
              (try? PhysicalPath.info(url).id) == source.fileID else { return source }
        return try db.transaction {
            guard try !pendingMoves().contains(where: { $0.sourceRoot == source.id }),
                  let current = try researchRoots().first(where: { $0.id == source.id }),
                  current.url == source.url else { return source }
            for (id, loc) in try indexedLocations() where loc.rootID == source.id && loc.state != .superseded {
                try queueNoteMove(id, oldPDF: source.url)
            }
            let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            try db.execute("UPDATE research_roots SET path=?,bookmark=? WHERE id=?", [url.path,bookmark.base64EncodedString(),source.id])
            try db.execute("UPDATE indexed_files SET relative=? WHERE root=? AND state<>'superseded'", [url.lastPathComponent,source.id])
            try db.execute("DELETE FROM scan_issues WHERE root=?", [source.id])
            guard let updated = try researchRoots().first(where: { $0.id == source.id }) else {
                throw LibraryError.message("The source changed during synchronization.")
            }
            return updated
        }
    }

    func removeCollectionBranch(_ path: String) throws {
        guard !path.isEmpty else { return }
        try db.transaction {
            for root in try researchRoots() {
                for (relative, name) in root.collectionAliases {
                    if PhysicalPath.contains(name, under: path) {
                        try removeFolder(rootID: root.id, relative: relative)
                    } else if PhysicalPath.contains(path, under: name) {
                        let child = String(path.dropFirst(name.count + 1))
                        let target = relative.isEmpty ? child : relative + "/" + child
                        if root.directories.contains(target) { try removeFolder(rootID: root.id, relative: target) }
                    }
                }
            }
            for item in try records() {
                let remaining = item.metadata.collections.filter { !PhysicalPath.contains($0, under: path) }
                guard remaining != item.metadata.collections else { continue }
                let json = String(decoding: try JSONEncoder().encode(remaining), as: UTF8.self)
                try db.execute("""
                    UPDATE materials SET metadata_json=json_set(metadata_json,'$.collections',json(?)),
                    revision=revision+1,modified=? WHERE id=?
                    """, [json,String(Date().timeIntervalSince1970),item.id.uuidString])
            }
        }
    }

    func removeIndividualFolder(_ folder: URL) throws {
        try db.transaction {
            for source in try researchRoots() where source.isIndividual && ImportFiles.within(source.url, folder) {
                try removeFolder(rootID: source.id, relative: "")
            }
        }
    }
}

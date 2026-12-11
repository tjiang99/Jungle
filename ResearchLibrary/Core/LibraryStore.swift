import Foundation

final class ImportDraft {
    let snapshot: StagedPDF
    var staged: URL { snapshot.url }
    let originalName: String
    let hash: String
    let extraction: Extraction
    let sourceURL: URL?
    let sourceID: String?

    var metadataForReview: Metadata {
        var metadata = extraction.metadata
        if metadata.workflow == .reference && !metadata[.abstract].isEmpty {
            // Saving the import does not certify a PDF's flattened mathematical abstract.
            metadata.pendingFields = (metadata.pendingFields ?? []).union([Field.abstract.rawValue])
        }
        return metadata
    }

    init(snapshot: StagedPDF, originalName: String, hash: String, extraction: Extraction, sourceURL: URL? = nil, sourceID: String? = nil) {
        self.snapshot = snapshot
        self.originalName = originalName
        self.hash = hash
        self.extraction = extraction
        self.sourceURL = sourceURL
        self.sourceID = sourceID
    }


}

actor LibraryStore {
    nonisolated let root: URL
    var pendingStability: [String: (stamp: String, date: Date)] = [:]
    private var slideCovers: [String: Metadata] = [:]
    private let reviewPreferences: UserDefaults
    private let approvalKey: String?
    let db: SQLite
    private(set) var cleanupWarning: String?
    private static let columns = "id, metadata_json, reading, imported, modified, revision, verified, pdf_path, sha256, original_name"

    init(root selected: URL, allowUpgrade: Bool = true, allowCreate: Bool = true, expectedID: String? = nil,
         reviewSuite: String? = nil) throws {
        reviewPreferences = reviewSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        let files = FileManager.default
        root = selected.resolvingSymlinksInPath().standardizedFileURL
        let database = root.appendingPathComponent("library.sqlite")
        let children = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let create = !children.contains { $0.lastPathComponent == "library.sqlite" }
        if create && (!allowCreate || expectedID != nil) {
            throw LibraryError.message("This catalog is unavailable. Reconnect it or use Restore from Backup.")
        }
        if create && children.contains(where: { $0.lastPathComponent != ".DS_Store" }) {
            throw LibraryError.message("Choose an empty folder for a new library, or one containing an existing Jungle / ResearchLibrary database.")
        }
        for name in ["PDFs", "Exports", "Backups", "library.sqlite", "library.sqlite-journal", "library.sqlite-wal", "library.sqlite-shm"] {
            let url = root.appendingPathComponent(name)
            if (try? files.destinationOfSymbolicLink(atPath: url.path)) != nil {
                throw LibraryError.message("The library contains a symbolic link at \(name). Choose a self-contained library folder.")
            }
        }
        db = try SQLite(at: database, create: create)
        if let expectedID {
            guard try db.rows("SELECT value FROM catalog_settings WHERE key='catalog_id'", map: { $0.text(0) }) == [expectedID] else {
                throw LibraryError.message("This folder contains a different library. Open its correct location or restore a backup.")
            }
        }
        try db.migrate(create: create, allowUpgrade: allowUpgrade)
        approvalKey = try db.rows("SELECT value FROM catalog_settings WHERE key='catalog_id'") {
            $0.text(0)
        }.compactMap { $0 }.first.map { "approvedAsIs.v1." + $0 }
        for name in ["PDFs", "Exports", "Backups"] {
            try files.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try StagedPDF.recover(in: root.appendingPathComponent("PDFs"), db: db)
        do { try Self.finishRemovals(root: root, db: db) }
        catch { cleanupWarning = error.localizedDescription }
    }

    func records() throws -> [Material] {
        let locations = try indexedLocations()
        let aliases = try researchRoots().flatMap { folder in
            folder.collectionAliases.map { (folder.url.appendingPathComponent($0.key), $0.value) }
        }
        var records = try db.rows("SELECT \(Self.columns),deleted FROM materials ORDER BY imported DESC, id") { row in
            var item = try Self.decode(row)
            item.location = locations[item.id]
            if let loc = item.location, loc.inRegisteredFolder, !aliases.isEmpty {
                let directory = loc.rootURL.appendingPathComponent(loc.relative).deletingLastPathComponent()
                item.sourceCollections = aliases.compactMap { base, name in
                    guard ImportFiles.within(directory, base) else { return nil }
                    let suffix = directory.path.dropFirst(base.path.count + 1)
                    return suffix.isEmpty ? name : name + "/" + suffix
                }.sorted()
            }
            return item
        }
        for i in records.indices {
            let item = records[i]
            guard item.needsSlideCover else { continue }
            guard let hash = item.location?.hash ?? item.hash else {
                records[i].showSlideCover(nil)
                continue
            }
            // Read older records without writing new metadata to the catalog.
            if !Task.isCancelled, slideCovers[hash] == nil, let url = pdfURL(for: item),
               let cover = try? PDFExtraction.inspect(url, slides: true).metadata,
               pdfURL(for: item) == url {
                slideCovers[hash] = cover
            }
            records[i].showSlideCover(slideCovers[hash])
        }
        if let approvalKey, let approvals = reviewPreferences.dictionary(forKey: approvalKey) as? [String: String] {
            for i in records.indices {
                guard let fingerprint = approvals[records[i].id.uuidString], records[i].canApproveAsIs else { continue }
                records[i].approvedAsIs = try fingerprint == records[i].reviewFingerprint()
            }
        }
        return records
    }

    func setLocalApproval(_ approved: Bool, for item: Material) throws {
        guard let approvalKey, let current = try records().first(where: { $0.id == item.id }),
              current.revision == item.revision, current.canApproveAsIs,
              try current.reviewFingerprint() == item.reviewFingerprint() else {
            throw LibraryError.message("The reference changed. Select it again to review the current version.")
        }
        var approvals = reviewPreferences.dictionary(forKey: approvalKey) as? [String: String] ?? [:]
        approvals[item.id.uuidString] = approved ? try current.reviewFingerprint() : nil
        if approvals.isEmpty { reviewPreferences.removeObject(forKey: approvalKey) }
        else { reviewPreferences.set(approvals, forKey: approvalKey) }
    }

    private static func decode(_ row: Statement) throws -> Material {
        guard let id = UUID(uuidString: row.text(0) ?? ""), let raw = row.text(1),
              let state = ReadingState(rawValue: row.text(2) ?? ""),
              let created = Double(row.text(3) ?? ""), let updated = Double(row.text(4) ?? ""),
              let revision = Int(row.text(5) ?? "") else { throw LibraryError.message("A library record could not be decoded.") }
        var metadata = try JSONDecoder().decode(Metadata.self, from: Data(raw.utf8))
        if metadata.pendingFields == nil && row.text(6) != "1" { metadata.pendingFields = metadata.populatedKeys }
        return Material(id: id, metadata: metadata, reading: state, imported: Date(timeIntervalSince1970: created),
                        modified: Date(timeIntervalSince1970: updated), revision: revision, verified: row.text(6) == "1",
                        pdfPath: row.text(7), hash: row.text(8), originalName: row.text(9), deleted: row.text(10) == "1")
    }

    private func checkDuplicate(_ hash: String) throws {
        if let id = try db.rows("SELECT id FROM materials WHERE sha256 = ?", [hash], map: { UUID(uuidString: $0.text(0) ?? "") }).first,
           let id { throw LibraryError.duplicate(id) }
    }

    func prepare(_ source: URL, followOriginal: Bool = false) throws -> ImportDraft {
        let sourceFile = source.resolvingSymlinksInPath()
        guard try sourceFile.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw LibraryError.message("Choose a regular PDF file.")
        }
        guard source.standardizedFileURL.path == sourceFile.standardizedFileURL.path,
              !ImportFiles.within(sourceFile, root) else { throw LibraryError.message("Choose a source outside the managed library, without symbolic links.") }
        guard try followOriginal || !researchRoots().contains(where: { $0.includes(sourceFile) }) else {
            throw LibraryError.message("This PDF is inside a registered Finder directory. Rescan its root to index it in place.")
        }
        let info = try PhysicalPath.info(sourceFile)
        if followOriginal, let existing = try indexedLocations().first(where: { _, loc in
            loc.inRegisteredFolder && loc.state == .present && loc.fileID == info.id && loc.stamp == info.stamp &&
            loc.rootURL.appendingPathComponent(loc.relative).path == sourceFile.path
        }) {
            try bookmarkPickedFile(existing.key, at: sourceFile)
            throw LibraryError.duplicate(existing.key)
        }
        if !followOriginal { try checkDuplicate(PDFExtraction.hash(sourceFile)) }
        let snapshot = try StagedPDF(in: root.appendingPathComponent("PDFs"))
        let hash = try snapshot.copy(from: sourceFile)
        if !followOriginal { try checkDuplicate(hash) }
        try Task.checkCancellation()
        let extraction = try PDFExtraction.inspect(snapshot.url, originalName: source.lastPathComponent, slides: PDFExtraction.isSlideSource(sourceFile))
        try Task.checkCancellation()
        guard try PhysicalPath.info(sourceFile) == info else { throw LibraryError.message("The source changed during review. Choose the PDF again.") }
        return ImportDraft(snapshot: snapshot, originalName: source.lastPathComponent, hash: hash, extraction: extraction,
                           sourceURL: followOriginal ? sourceFile : nil, sourceID: followOriginal ? info.id : nil)
    }

    func potentialMatches(_ metadata: Metadata, excluding id: UUID? = nil) throws -> [UUID] {
        try db.rows("SELECT id FROM materials WHERE (doi_key=? OR arxiv_key=?) AND id != ? AND deleted=0",
                    [metadata.identifier(.doi), metadata.identifier(.arxiv), id?.uuidString ?? ""]) { UUID(uuidString: $0.text(0) ?? "") }.compactMap { $0 }
    }

    nonisolated func pdfURL(for material: Material) -> URL? {
        if let location = material.location {
            guard location.state == .present else { return nil }
            guard let url = try? PhysicalPath.file(location.relative, in: location.rootURL),
                  let info = try? PhysicalPath.info(url), info.id == location.fileID, info.stamp == location.stamp else { return nil }
            return url
        }
        guard let hash = material.hash, hash.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil,
              let relative = material.pdfPath, relative == "PDFs/\(hash).pdf" else { return nil }
        let url = root.appendingPathComponent(relative)
        guard url.resolvingSymlinksInPath().standardizedFileURL.path == url.standardizedFileURL.path else { return nil }
        return url
    }

    func insert(_ metadata: Metadata, reading: ReadingState, draft: ImportDraft? = nil, confirmed: Bool = true) throws -> UUID {
        // Recovery needs the locked staging name until SQLite has finished committing.
        defer { withExtendedLifetime(draft) {} }
        var reviewed = metadata
        reviewed.review(changesFrom: draft?.extraction.metadata ?? Metadata())
        reviewed.pendingFields = confirmed ? (metadata.pendingFields ?? []) : reviewed.populatedKeys
        let json = String(decoding: try JSONEncoder().encode(reviewed), as: UTF8.self)
        let id = UUID()
        let now = String(Date().timeIntervalSince1970)
        var published: URL?
        return try db.transaction(onRollback: {
            if let published {
                do { try FileManager.default.removeItem(at: published) }
                catch { draft?.snapshot.retainForRecovery = true }
            }
        }) {
            var relative: String?
            if let draft {
                guard draft.staged.deletingLastPathComponent().standardizedFileURL.path == root.appendingPathComponent("PDFs").path else {
                    throw LibraryError.message("This import belongs to another library.")
                }
                if let source = draft.sourceURL {
                    return try addReviewedSource(source, draft: draft, metadataJSON: json, metadata: reviewed, reading: reading,
                                                 verified: confirmed && reviewed.pendingFields?.isEmpty == true)
                }
                try checkDuplicate(draft.hash)
                let path = "PDFs/\(draft.hash).pdf"
                relative = path
                let destination = root.appendingPathComponent(path)
                if FileManager.default.fileExists(atPath: destination.path) {
                    guard destination.resolvingSymlinksInPath().standardizedFileURL.path == destination.path,
                          try PDFExtraction.hash(destination) == draft.hash else {
                        throw LibraryError.message("A different file already occupies this managed path.")
                    }
                } else {
                    guard link(draft.staged.path, destination.path) == 0 else {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                    published = destination
                }
            }
            try checkCitation(reviewed, excluding: nil)
            try db.execute("INSERT INTO materials (\(Self.columns),doi_key,arxiv_key) VALUES (?,?,?,?,?,1,?,?,?,?,?,?)",
                           [id.uuidString, json, reading.rawValue, now, now, confirmed && reviewed.pendingFields?.isEmpty == true ? "1" : "0", relative, draft?.hash, draft?.originalName, reviewed.identifier(.doi), reviewed.identifier(.arxiv)])
            try recordCatalogCounts(event: "insert")
            return id
        }
    }

    func update(_ material: Material, metadata: Metadata, reading: ReadingState, confirmReview: Bool = true, catalogOrigins: [String: Origin] = [:]) throws {
        var reviewed = metadata
        reviewed.review(changesFrom: material.metadata)
        reviewed.origins.merge(catalogOrigins) { _, verified in verified }
        material.restoreUneditedSlideFields(in: &reviewed)
        let json = String(decoding: try JSONEncoder().encode(reviewed), as: UTF8.self)
        func write() throws {
            try db.execute("""
            UPDATE materials SET metadata_json=json_patch(json_remove(metadata_json, \(Metadata.knownJSONPathsSQL)), ?),
                                 reading=?, modified=?, revision=revision+1, verified=?, doi_key=?, arxiv_key=?
            WHERE id=? AND revision=? AND deleted=0
            """, [json, reading.rawValue, String(Date().timeIntervalSince1970), (confirmReview ? reviewed.pendingFields?.isEmpty != false : material.verified) ? "1" : "0", reviewed.identifier(.doi), reviewed.identifier(.arxiv), material.id.uuidString, String(material.revision)])
            guard db.changed == 1 else { throw LibraryError.message("The record changed in another window or process. Reopen the editor to use the latest version.") }
        }
        if reviewed[.bibtex] != material.metadata[.bibtex] || reviewed[.citationKey] != material.metadata[.citationKey] {
            try db.withWriter { try checkCitation(reviewed, excluding: material.id); try write() }
        } else { try write() }
    }
}

enum CatalogOperation {
    case trash, restore, purge, removeFromCollection(String)
}

extension LibraryStore {
    func manage(_ items: [Material], operation: CatalogOperation) throws {
        try db.transaction {
            for item in items {
                if try setting("move.v1." + item.id.uuidString) != nil {
                    throw LibraryError.message("A PDF move is awaiting recovery. Use Sync Now before removing or restoring this record.")
                }
                let match = [item.id.uuidString, String(item.revision)]
                switch operation {
                case .trash, .restore:
                    let restore: Bool
                    if case .restore = operation { restore = true } else { restore = false }
                    if restore, item.location == nil, let hash = item.hash {
                        guard let url = pdfURL(for: item), FileManager.default.fileExists(atPath: url.path),
                              try PDFExtraction.hash(url) == hash else {
                            throw LibraryError.message("The managed PDF is missing or has changed. Repair its copy before restoring the reference.")
                        }
                    }
                    try db.execute("UPDATE materials SET deleted=?, modified=?, revision=revision+1 WHERE id=? AND revision=? AND deleted=?",
                                   [restore ? "0" : "1", String(Date().timeIntervalSince1970)] + match + [restore ? "1" : "0"])
                case .removeFromCollection(let path):
                    var metadata = item.metadata
                    metadata.collections.removeAll { $0 == path || $0.hasPrefix(path + "/") }
                    try update(item, metadata: metadata, reading: item.reading, confirmReview: false)
                    continue
                case .purge:
                    try db.execute("DELETE FROM catalog_settings WHERE key=?", ["pickedFile.v1." + item.id.uuidString])
                    try db.execute("DELETE FROM catalog_settings WHERE key=?", ["note.move." + item.id.uuidString])
                    if let location = try indexedLocations()[item.id] {
                        try setSetting("sync.excluded." + location.fileID, location.hash)
                        try db.execute("INSERT OR REPLACE INTO ignored_files VALUES (?,?,?)", [location.rootID, location.relative, location.hash])
                        try db.execute("DELETE FROM indexed_files WHERE document=?", [item.id.uuidString])
                    }
                    if let hash = item.hash {
                        guard item.pdfPath == "PDFs/" + hash + ".pdf" else { throw LibraryError.message("The managed PDF path needs repair before permanent deletion.") }
                        try db.execute("INSERT OR IGNORE INTO pending_pdf_removal VALUES (?)", [hash])
                    }
                    try db.execute("DELETE FROM materials WHERE id=? AND revision=? AND deleted=1", match)
                }
                guard db.changed == 1 else {
                    throw LibraryError.message("The selection changed. Refresh your selection and try again.")
                }
            }
            let eventName: String
            switch operation {
            case .trash: eventName = "trash(\(items.count))"
            case .restore: eventName = "restore(\(items.count))"
            case .purge: eventName = "purge(\(items.count))"
            case .removeFromCollection: eventName = "removeFromCollection(\(items.count))"
            }
            try recordCatalogCounts(event: eventName)
        }
        if case .purge = operation {
            do { try Self.finishRemovals(root: root, db: db); cleanupWarning = nil }
            catch {
                let message = "Records were deleted. Managed PDF cleanup will retry when the library opens. " + error.localizedDescription
                cleanupWarning = message
                throw LibraryError.message(message)
            }
        }
    }

    static func finishRemovals(root: URL, db: SQLite) throws {
        try db.transaction {
            for hash in try db.rows("SELECT hash FROM pending_pdf_removal", map: { $0.text(0) ?? "" }) {
                guard hash.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil else {
                    throw LibraryError.message("Invalid managed file cleanup entry.")
                }
                let path = "PDFs/" + hash + ".pdf"
                if try db.rows("SELECT 1 FROM materials WHERE pdf_path=? OR sha256=? LIMIT 1", [path, hash], map: { _ in true }).isEmpty {
                    let file = root.appendingPathComponent(path)
                    guard file.deletingLastPathComponent().resolvingSymlinksInPath().path == root.appendingPathComponent("PDFs").path else {
                        throw LibraryError.message("The managed PDF folder was replaced.")
                    }
                    var info = stat()
                    if lstat(file.path, &info) == 0 {
                        guard (info.st_mode & S_IFMT) == S_IFREG, try PDFExtraction.hash(file) == hash else {
                            throw LibraryError.message("An unexpected file occupies the managed PDF path.")
                        }
                        try FileManager.default.removeItem(at: file)
                    } else if errno != ENOENT {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                }
                try db.execute("DELETE FROM pending_pdf_removal WHERE hash=?", [hash])
            }
        }
    }

    func addCollection(_ name: String, to id: UUID) throws {
        try db.transaction {
            guard let item = try db.rows("SELECT \(Self.columns),deleted FROM materials WHERE id=?",
                                         [id.uuidString], map: Self.decode).first, !item.deleted else {
                throw LibraryError.message("This PDF is in Recently Deleted. Restore it to add it to a collection.")
            }
            var values = item.metadata
            guard !values.collections.contains(name) else { return }
            values.collections.append(name)
            try update(item, metadata: values, reading: item.reading, confirmReview: false)
        }
    }

    func addCollection(_ name: String, to items: [Material]) throws {
        try db.transaction {
            for item in items where !item.metadata.collections.contains(name) {
                guard !item.deleted else { throw LibraryError.message("Restore deleted items before organizing them.") }
                var values = item.metadata
                values.collections.append(name)
                try update(item, metadata: values, reading: item.reading, confirmReview: false)
            }
        }
    }

    /// Manually assign a built-in or custom material type to one or more active records
    /// in a single revision-checked transaction, preserving all other metadata and links.
    func setMaterialType(_ items: [Material], to rawType: String) throws {
        let cleaned = rawType.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            throw LibraryError.message("Enter a material type name.")
        }
        let active = items.filter { !$0.deleted }
        guard !active.isEmpty else { return }
        try db.transaction {
            for item in active {
                var updated = item.metadata
                updated.setManualMaterialType(cleaned)
                try update(item, metadata: updated, reading: item.reading, confirmReview: false,
                           catalogOrigins: ["type": .manual, "category": .manual])
            }
        }
    }
}

struct CatalogCountSnapshot: Equatable {
    let active: Int
    let deleted: Int
    let previousActive: Int
    let lastEvent: String?
}

struct CitationAcceptanceRow: Codable {
    let index: Int
    let uuid: String
    let workflow: String
    let materialType: String
    let displayTitle: String
    let publicLookupAuthorized: Bool
    let identificationEvidence: String
    let selectedOnlineRecord: String
    let decision: String
    let decisionReason: String
    let citationStatus: String
    let bibtexAvailable: Bool
    let bibtexValid: Bool
    let citationKey: String
    let remainingUserAction: String
}

extension LibraryStore {
    func recordCatalogCounts(event: String) throws {
        let counts = try db.rows("SELECT COALESCE(SUM(CASE WHEN deleted=0 THEN 1 ELSE 0 END),0), COALESCE(SUM(CASE WHEN deleted=1 THEN 1 ELSE 0 END),0) FROM materials") {
            (Int($0.text(0) ?? "") ?? 0, Int($0.text(1) ?? "") ?? 0)
        }.first ?? (0, 0)
        let prev = try db.rows("SELECT value FROM catalog_settings WHERE key='last_active_count'") { Int($0.text(0) ?? "") ?? 0 }.first ?? 0
        if counts.0 > 0 || prev == 0 {
            try db.execute("INSERT OR REPLACE INTO catalog_settings VALUES ('last_active_count', ?)", [String(counts.0)])
        }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let summary = "\(stamp) \(event) -> active=\(counts.0) deleted=\(counts.1)"
        try db.execute("INSERT OR REPLACE INTO catalog_settings VALUES ('last_catalog_event', ?)", [summary])
    }

    func catalogCountSnapshot() throws -> CatalogCountSnapshot {
        let counts = try db.rows("SELECT COALESCE(SUM(CASE WHEN deleted=0 THEN 1 ELSE 0 END),0), COALESCE(SUM(CASE WHEN deleted=1 THEN 1 ELSE 0 END),0) FROM materials") {
            (Int($0.text(0) ?? "") ?? 0, Int($0.text(1) ?? "") ?? 0)
        }.first ?? (0, 0)
        let prev = try db.rows("SELECT value FROM catalog_settings WHERE key='last_active_count'") { Int($0.text(0) ?? "") ?? 0 }.first ?? 0
        let last = try db.rows("SELECT value FROM catalog_settings WHERE key='last_catalog_event'") { $0.text(0) }.first ?? nil
        return CatalogCountSnapshot(active: counts.0, deleted: counts.1, previousActive: prev, lastEvent: last)
    }

    func existingCitationKeys(excluding id: UUID? = nil) throws -> Set<String> {
        var keys = Set<String>()
        for item in try records() where item.id != id && !item.deleted {
            if !item.metadata[.citationKey].isEmpty {
                keys.insert(item.metadata[.citationKey])
            } else if !item.metadata[.bibtex].isEmpty, let k = try? BibTeX.key(in: item.metadata[.bibtex]) {
                keys.insert(k)
            }
        }
        return keys
    }

    func applyCatalog(_ proposal: CatalogProposal, selected: Set<String>, to item: Material) throws {
        let existing = try existingCitationKeys(excluding: item.id)
        let resolved = selected.contains("bibtex") ? proposal.resolvingKeyCollision(avoiding: existing) : proposal
        let updated = resolved.apply(selected, to: item.metadata)
        guard updated != item.metadata else { return }
        try update(item, metadata: updated, reading: item.reading,
                   catalogOrigins: updated.origins)
    }

    func recordLookupDiagnostic(_ status: CitationStatus, reason: String? = nil, detail: String, candidates: [CatalogProposal] = [], for item: Material) throws {
        var updated = item.metadata
        var ev = updated.providerEvidence ?? [:]
        ev["Last lookup status"] = status.rawValue
        ev["Last lookup reason"] = reason ?? status.rawValue
        ev["Last lookup detail"] = detail
        if !candidates.isEmpty {
            let summaries = candidates.prefix(6).map(PendingMatchCandidate.init(from:))
            if let encoded = try? JSONEncoder().encode(summaries) {
                ev["Pending candidates JSON"] = String(decoding: encoded, as: UTF8.self)
            }
        } else {
            ev.removeValue(forKey: "Pending candidates JSON")
        }
        updated.providerEvidence = ev
        try update(item, metadata: updated, reading: item.reading, confirmReview: false, catalogOrigins: updated.origins)
    }

    /// Persist the outcome of automatic bibliographic matching without silently overwriting user-confirmed values.
    @discardableResult
    func applyAutoMatch(_ decision: AutoMatchDecision, to item: Material) throws -> Material {
        guard let latest = try records().first(where:{ $0.id == item.id }), !latest.deleted, latest.revision == item.revision else {
            throw LibraryError.message("The record changed while matching. Review its current metadata and retry.")
        }
        if latest.approvedAsIs { return latest }
        switch decision {
        case .autoAccept(var proposal, let reason):
            proposal = proposal.keepingSavedKey(latest.metadata)
            proposal.evidence["Auto-match decision"] = reason
            var selected = proposal.defaults(for: latest.metadata)
            if !proposal.metadata[.bibtex].isEmpty && latest.metadata[.bibtex].isEmpty {
                selected.insert("bibtex")
            }
            let existing = try existingCitationKeys(excluding: latest.id)
            let resolved = selected.contains("bibtex") ? proposal.resolvingKeyCollision(avoiding: existing) : proposal
            var updated = resolved.apply(selected, to: latest.metadata)
            // When auto-accepted via reliable online corroboration, clear pending flags on fields corroborated by the verified record.
            if !updated[.title].isEmpty && !TitleEvidence.rejected(updated[.title]) {
                updated.pendingFields?.remove("title")
            }
            if !updated.authors.isEmpty || !updated[.collaboration].isEmpty {
                updated.pendingFields?.remove("authors")
                updated.pendingFields?.remove("collaboration")
            }
            if updated.kind != .unclassified { updated.pendingFields?.remove("type") }
            if !updated[.year].isEmpty { updated.pendingFields?.remove("year") }
            try update(latest, metadata: updated, reading: latest.reading, confirmReview: true, catalogOrigins: updated.origins)
        case .needsReview(let reason, let detail, let candidates, _):
            try recordLookupDiagnostic(.needsReview, reason: reason, detail: detail, candidates: candidates, for: latest)
        case .lookupFailed(let reason, let detail, _):
            try recordLookupDiagnostic(.lookupFailed, reason: reason, detail: detail, candidates: [], for: latest)
        case .preserved, .notAuthorized, .notRequired:
            break
        }
        return try records().first(where: { $0.id == item.id }) ?? latest
    }

    func rejectPendingMatch(for item: Material) throws {
        let latest = try records().first(where: { $0.id == item.id }) ?? item
        var updated = latest.metadata
        var ev = updated.providerEvidence ?? [:]
        ev.removeValue(forKey: "Pending candidates JSON")
        ev["Last lookup status"] = CitationStatus.needsReview.rawValue
        ev["Last lookup reason"] = "Proposed match rejected"
        ev["Last lookup detail"] = "You rejected the proposed online candidates. Search manually or enter BibTeX."
        updated.providerEvidence = ev
        try update(latest, metadata: updated, reading: latest.reading, confirmReview: false, catalogOrigins: updated.origins)
    }

    func citationAcceptanceReport() throws -> [CitationAcceptanceRow] {
        let active = try records().filter { !$0.deleted && $0.metadata.workflow != .slides }
        return active.enumerated().map { idx, item in
            let m = item.metadata
            let assessment = BibTeX.assess(item)
            let route = AutoMatchEngine.preferredRoute(for: m)
            let evidence: String
            if m.workflow == .analysis {
                evidence = "Analysis note (kept local)"
            } else {
                var parts: [String] = []
                if !m[.doi].isEmpty { parts.append("DOI: " + m[.doi]) }
                if !m[.arxiv].isEmpty { parts.append("arXiv: " + m[.arxiv]) }
                if !m[.isbn].isEmpty { parts.append("ISBN: " + m[.isbn]) }
                if !m[.inspire].isEmpty { parts.append("INSPIRE: " + m[.inspire]) }
                if !m[.reportNumber].isEmpty { parts.append("Report: " + m[.reportNumber]) }
                if parts.isEmpty {
                    switch route {
                    case .titleAndCreator: parts.append("Title + author/collaboration")
                    case .titleOnly: parts.append("Title only")
                    default: parts.append("Insufficient local metadata")
                    }
                }
                evidence = parts.joined(separator: "; ")
            }

            let selectedRecord: String
            if m.workflow == .analysis {
                selectedRecord = "None (not applicable)"
            } else if !m[.bibtex].isEmpty {
                let ids = [
                    m[.inspire].isEmpty ? "" : "INSPIRE " + m[.inspire],
                    m[.doi].isEmpty ? "" : "DOI " + m[.doi],
                    m[.arxiv].isEmpty ? "" : "arXiv " + m[.arxiv],
                    m[.isbn].isEmpty ? "" : "ISBN " + m[.isbn]
                ].filter { !$0.isEmpty }.joined(separator: ", ")
                let prov = m.origins["bibtex"]?.rawValue ?? "Saved"
                selectedRecord = prov + (ids.isEmpty ? "" : " (" + ids + ")")
            } else if !assessment.pendingCandidates.isEmpty {
                selectedRecord = "\(assessment.pendingCandidates.count) candidate(s) awaiting review"
            } else {
                selectedRecord = "None"
            }

            let decision: String
            let reason: String
            if m.workflow == .analysis {
                decision = "Not required"
                reason = "Analysis notes do not require citations or external lookup."
            } else if assessment.status == .ready {
                if let autoReason = m.providerEvidence?["Auto-match decision"] {
                    decision = "Automatically accepted"
                    reason = autoReason
                } else {
                    decision = "Preserved / Verified"
                    reason = assessment.detail
                }
            } else if assessment.status == .notAuthorized {
                decision = "Public lookup not authorized"
                reason = "Explicit researcher authorization required before querying external providers."
            } else if assessment.status == .lookupFailed {
                decision = "Lookup failed"
                reason = (assessment.reason ?? "Lookup failed") + " — " + assessment.detail
            } else {
                decision = "Needs review"
                reason = (assessment.reason ?? "Review required") + " — " + assessment.detail
            }

            let bibAvailable = !m[.bibtex].isEmpty
            let bibValid = bibAvailable && (try? BibTeX.key(in: m[.bibtex])) != nil && (m[.citationKey].isEmpty || (try? BibTeX.key(in: m[.bibtex])) == m[.citationKey])

            return CitationAcceptanceRow(
                index: idx + 1,
                uuid: item.id.uuidString,
                workflow: m.workflow.rawValue,
                materialType: m.typeName,
                displayTitle: item.displayTitle,
                publicLookupAuthorized: m.publicLookupAllowed == true,
                identificationEvidence: evidence,
                selectedOnlineRecord: selectedRecord,
                decision: decision,
                decisionReason: reason,
                citationStatus: assessment.status.rawValue,
                bibtexAvailable: bibAvailable,
                bibtexValid: bibValid,
                citationKey: m[.citationKey],
                remainingUserAction: assessment.nextAction
            )
        }
    }

    static func formatAcceptanceMarkdown(_ rows: [CitationAcceptanceRow], sourceLabel: String) -> String {
        let analysis = rows.filter { $0.workflow == Workflow.analysis.rawValue }
        let refs = rows.filter { $0.workflow != Workflow.analysis.rawValue }
        let ready = refs.filter { $0.citationStatus == CitationStatus.ready.rawValue }
        let review = refs.filter { $0.citationStatus == CitationStatus.needsReview.rawValue }
        let failed = refs.filter { $0.citationStatus == CitationStatus.lookupFailed.rawValue }
        let unauth = refs.filter { $0.citationStatus == CitationStatus.notAuthorized.rawValue }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.2"
        var md = "# Private Citation Acceptance Report — Jungle \(version)\n\n"
        md += "- Catalog: `\(sourceLabel)`\n"
        md += "- Total active records: **\(rows.count)** (\(analysis.count) Analysis notes, \(refs.count) Reference materials)\n"
        md += "- Reference summary: **\(ready.count) Verified / Ready**, **\(review.count) Needs review**, **\(failed.count) Lookup failed**, **\(unauth.count) Public lookup not authorized**\n\n"
        md += "| # | UUID | Workflow / Type | Title | Auth | Identification Evidence | Selected Online Record | Decision | Reason | BibTeX / Key | Remaining Action |\n"
        md += "|---:|---|---|---|---|---|---|---|---|---|---|\n"
        for r in rows {
            let safeTitle = r.displayTitle.replacingOccurrences(of: "|", with: "\\|")
            let safeReason = r.decisionReason.replacingOccurrences(of: "|", with: "\\|")
            let bibCol = r.bibtexAvailable ? (r.bibtexValid ? "Valid (`\(r.citationKey)`)" : "Invalid") : "None"
            md += "| \(r.index) | `\(r.uuid)` | \(r.workflow) / \(r.materialType) | \(safeTitle) | \(r.publicLookupAuthorized ? "Yes" : "No") | \(r.identificationEvidence) | \(r.selectedOnlineRecord) | \(r.decision) | \(safeReason) | \(bibCol) | \(r.remainingUserAction) |\n"
        }
        return md
    }
}

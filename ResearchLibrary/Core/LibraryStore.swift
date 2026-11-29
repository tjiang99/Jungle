import Foundation

final class ImportDraft {
    let snapshot: StagedPDF
    var staged: URL { snapshot.url }
    let originalName: String
    let hash: String
    let extraction: Extraction

    init(snapshot: StagedPDF, originalName: String, hash: String, extraction: Extraction) {
        self.snapshot = snapshot
        self.originalName = originalName
        self.hash = hash
        self.extraction = extraction
    }


}

actor LibraryStore {
    nonisolated let root: URL
    private let db: SQLite
    private static let columns = "id, metadata_json, reading, imported, modified, revision, verified, pdf_path, sha256, original_name"

    init(root selected: URL) throws {
        let files = FileManager.default
        root = selected.resolvingSymlinksInPath().standardizedFileURL
        let database = root.appendingPathComponent("library.sqlite")
        let children = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let create = !children.contains { $0.lastPathComponent == "library.sqlite" }
        if create && children.contains(where: { $0.lastPathComponent != ".DS_Store" }) {
            throw LibraryError.message("Choose an empty folder for a new library, or one containing an existing ResearchLibrary database.")
        }
        for name in ["PDFs", "Exports", "Backups", "library.sqlite", "library.sqlite-journal", "library.sqlite-wal", "library.sqlite-shm"] {
            let url = root.appendingPathComponent(name)
            if (try? files.destinationOfSymbolicLink(atPath: url.path)) != nil {
                throw LibraryError.message("The library contains a symbolic link at \(name). Choose a self-contained library folder.")
            }
        }
        db = try SQLite(at: database, create: create)
        try db.migrate(create: create)
        for name in ["PDFs", "Exports", "Backups"] {
            try files.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try StagedPDF.recover(in: root.appendingPathComponent("PDFs"), db: db)
    }

    func records() throws -> [Material] {
        try db.rows("SELECT \(Self.columns) FROM materials ORDER BY imported DESC, id", map: Self.decode)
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
                        pdfPath: row.text(7), hash: row.text(8), originalName: row.text(9))
    }

    private func checkDuplicate(_ hash: String) throws {
        if let id = try db.rows("SELECT id FROM materials WHERE sha256 = ?", [hash], map: { UUID(uuidString: $0.text(0) ?? "") }).first,
           let id { throw LibraryError.duplicate(id) }
    }

    func prepare(_ source: URL) throws -> ImportDraft {
        let sourceFile = source.resolvingSymlinksInPath()
        guard try sourceFile.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw LibraryError.message("Choose a regular PDF file.")
        }
        guard source.standardizedFileURL.path == sourceFile.standardizedFileURL.path,
              !ImportFiles.within(sourceFile, root) else { throw LibraryError.message("Choose a source outside the managed library, without symbolic links.") }
        let snapshot = try StagedPDF(in: root.appendingPathComponent("PDFs"))
        let hash = try snapshot.copy(from: sourceFile)
        try checkDuplicate(hash)
        try Task.checkCancellation()
        let extraction = try PDFExtraction.inspect(snapshot.url)
        try Task.checkCancellation()
        return ImportDraft(snapshot: snapshot, originalName: source.lastPathComponent, hash: hash, extraction: extraction)
    }

    func potentialMatches(_ metadata: Metadata, excluding id: UUID? = nil) throws -> [UUID] {
        try db.rows("SELECT id FROM materials WHERE (doi_key=? OR arxiv_key=?) AND id != ?",
                    [metadata.identifier(.doi), metadata.identifier(.arxiv), id?.uuidString ?? ""]) { UUID(uuidString: $0.text(0) ?? "") }.compactMap { $0 }
    }

    nonisolated func pdfURL(for material: Material) -> URL? {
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
            try db.execute("INSERT INTO materials (\(Self.columns),doi_key,arxiv_key) VALUES (?,?,?,?,?,1,?,?,?,?,?,?)",
                           [id.uuidString, json, reading.rawValue, now, now, confirmed && reviewed.pendingFields?.isEmpty == true ? "1" : "0", relative, draft?.hash, draft?.originalName, reviewed.identifier(.doi), reviewed.identifier(.arxiv)])
            return id
        }
    }

    func update(_ material: Material, metadata: Metadata, reading: ReadingState, confirmReview: Bool = true) throws {
        var reviewed = metadata
        reviewed.review(changesFrom: material.metadata)
        let json = String(decoding: try JSONEncoder().encode(reviewed), as: UTF8.self)
        try db.execute("""
            UPDATE materials SET metadata_json=?, reading=?, modified=?, revision=revision+1, verified=?, doi_key=?, arxiv_key=?
            WHERE id=? AND revision=?
            """, [json, reading.rawValue, String(Date().timeIntervalSince1970), (confirmReview ? reviewed.pendingFields?.isEmpty != false : material.verified) ? "1" : "0", reviewed.identifier(.doi), reviewed.identifier(.arxiv), material.id.uuidString, String(material.revision)])
        guard db.changed == 1 else { throw LibraryError.message("The record changed in another window or process. Reopen the editor to use the latest version.") }
    }
}

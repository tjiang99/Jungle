import Foundation

final class ImportDraft {
    let staged: URL
    let originalName: String
    let hash: String
    let extraction: Extraction

    init(staged: URL, originalName: String, hash: String, extraction: Extraction) {
        self.staged = staged
        self.originalName = originalName
        self.hash = hash
        self.extraction = extraction
    }

    deinit { try? FileManager.default.removeItem(at: staged) }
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
    }

    func records() throws -> [Material] {
        try db.rows("SELECT \(Self.columns) FROM materials ORDER BY imported DESC, id", map: Self.decode)
    }

    private static func decode(_ row: Statement) throws -> Material {
        guard let id = UUID(uuidString: row.text(0) ?? ""), let raw = row.text(1),
              let state = ReadingState(rawValue: row.text(2) ?? ""),
              let created = Double(row.text(3) ?? ""), let updated = Double(row.text(4) ?? ""),
              let revision = Int(row.text(5) ?? "") else { throw LibraryError.message("A library record could not be decoded.") }
        let metadata = try JSONDecoder().decode(Metadata.self, from: Data(raw.utf8))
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
        let staged = root.appendingPathComponent("PDFs/.incoming-\(UUID().uuidString).pdf")
        do {
            try FileManager.default.copyItem(at: sourceFile, to: staged)
            let hash = try PDFExtraction.hash(staged)
            try checkDuplicate(hash)
            return try ImportDraft(staged: staged, originalName: source.lastPathComponent, hash: hash, extraction: PDFExtraction.inspect(staged))
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
    }

    nonisolated func pdfURL(for material: Material) -> URL? {
        guard let hash = material.hash, hash.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil,
              let relative = material.pdfPath, relative == "PDFs/\(hash).pdf" else { return nil }
        let url = root.appendingPathComponent(relative)
        guard url.resolvingSymlinksInPath().standardizedFileURL.path == url.standardizedFileURL.path else { return nil }
        return url
    }

    func insert(_ metadata: Metadata, reading: ReadingState, draft: ImportDraft? = nil) throws -> UUID {
        var reviewed = metadata
        reviewed.review(changesFrom: draft?.extraction.metadata ?? Metadata())
        let json = String(decoding: try JSONEncoder().encode(reviewed), as: UTF8.self)
        let id = UUID()
        let now = String(Date().timeIntervalSince1970)
        return try db.transaction {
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
                    try FileManager.default.moveItem(at: draft.staged, to: destination)
                }
            }
            try db.execute("INSERT INTO materials (\(Self.columns)) VALUES (?,?,?,?,?,1,1,?,?,?)",
                           [id.uuidString, json, reading.rawValue, now, now, relative, draft?.hash, draft?.originalName])
            return id
        }
    }

    func update(_ material: Material, metadata: Metadata, reading: ReadingState) throws {
        var reviewed = metadata
        reviewed.review(changesFrom: material.metadata)
        let json = String(decoding: try JSONEncoder().encode(reviewed), as: UTF8.self)
        try db.execute("""
            UPDATE materials SET metadata_json=?, reading=?, modified=?, revision=revision+1, verified=1
            WHERE id=? AND revision=?
            """, [json, reading.rawValue, String(Date().timeIntervalSince1970), material.id.uuidString, String(material.revision)])
        guard db.changed == 1 else { throw LibraryError.message("The record changed in another window or process. Reopen the editor to use the latest version.") }
    }
}

import Foundation
import SQLite3

final class Statement {
    let handle: OpaquePointer
    private let connection: OpaquePointer

    init(_ sql: String, in connection: OpaquePointer, values: [String?]) throws {
        self.connection = connection
        var pointer: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &pointer, nil) == SQLITE_OK, let pointer else {
            throw LibraryError.message(String(cString: sqlite3_errmsg(connection)))
        }
        handle = pointer
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            let code: Int32
            if let value {
                code = sqlite3_bind_text(handle, position, value, Int32(value.utf8.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            } else {
                code = sqlite3_bind_null(handle, position)
            }
            guard code == SQLITE_OK else { throw LibraryError.message(String(cString: sqlite3_errmsg(connection))) }
        }
    }

    deinit { sqlite3_finalize(handle) }

    func step() throws -> Bool {
        switch sqlite3_step(handle) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw LibraryError.message(String(cString: sqlite3_errmsg(connection)))
        }
    }

    func text(_ index: Int32) -> String? {
        guard let pointer = sqlite3_column_text(handle, index) else { return nil }
        let bytes = UnsafeBufferPointer(start: pointer, count: Int(sqlite3_column_bytes(handle, index)))
        return String(decoding: bytes, as: UTF8.self)
    }
}

final class SQLite {
    private let handle: OpaquePointer
    private let url: URL

    init(at url: URL, create: Bool, readOnly: Bool = false) throws {
        self.url = url
        var pointer: OpaquePointer?
        var flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE) | SQLITE_OPEN_NOFOLLOW
        if create { flags |= SQLITE_OPEN_CREATE }
        // macOS exposes temporary directories through /var and /tmp symlinks.
        // Resolve the parent while retaining SQLite's no-follow check on the database itself.
        guard let parent = realpath(url.deletingLastPathComponent().path, nil) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        defer { free(parent) }
        let path = String(cString: parent) + "/" + url.lastPathComponent
        let code = sqlite3_open_v2(path, &pointer, flags, nil)
        guard code == SQLITE_OK, let pointer else {
            let message = pointer.map { String(cString: sqlite3_errmsg($0)) } ?? "Cannot open library database."
            sqlite3_close(pointer)
            throw LibraryError.message(message)
        }
        handle = pointer
        sqlite3_busy_timeout(handle, 5000)
    }

    deinit { sqlite3_close(handle) }
    func withWriter<T>(_ body: () throws -> T) throws -> T {
        if sqlite3_get_autocommit(handle) == 0 { return try body() }
        return try transaction(body)
    }
    var changed: Int { Int(sqlite3_changes(handle)) }

    func execute(_ sql: String, _ values: [String?] = []) throws {
        let statement = try Statement(sql, in: handle, values: values)
        while try statement.step() {}
    }

    func rows<T>(_ sql: String, _ values: [String?] = [], map: (Statement) throws -> T) throws -> [T] {
        let statement = try Statement(sql, in: handle, values: values)
        var result: [T] = []
        while try statement.step() { result.append(try map(statement)) }
        return result
    }

    func transaction<T>(onRollback: () -> Void = {}, _ operation: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try operation()
            try execute("COMMIT")
            return result
        } catch {
            onRollback()
            try? execute("ROLLBACK")
            throw error
        }
    }

    func migrate(create: Bool, allowUpgrade: Bool = true) throws {
        try transaction {
            let version = try rows("PRAGMA user_version") { $0.text(0) ?? "" }.first ?? ""
            let identity = try rows("PRAGMA application_id") { $0.text(0) }.first
            if identity == "1380731202" {
                if version == "4" { return }
                if ["1", "2", "3"].contains(version) {
                    guard allowUpgrade else { throw LibraryError.upgradeRequired(version) }
                    try backup(version: version)
                    if version == "1" { try upgradeToV2() }
                    if version != "3" { try upgradeToV3() }
                    try upgradeToV4()
                    return
                }
            }
            guard create, identity == "0", version == "0",
                  try rows("SELECT name FROM sqlite_master", map: { _ in true }).isEmpty else {
                throw LibraryError.message("This database is unrecognized or requires a different version of ResearchLibrary.")
            }
            try execute("""
                CREATE TABLE materials (
                    id TEXT PRIMARY KEY NOT NULL, metadata_json TEXT NOT NULL,
                    reading TEXT NOT NULL CHECK(reading IN ('Unread','Reading','Finished')),
                    imported REAL NOT NULL, modified REAL NOT NULL, revision INTEGER NOT NULL,
                    verified INTEGER NOT NULL CHECK(verified IN (0,1)),
                    pdf_path TEXT, sha256 TEXT UNIQUE, original_name TEXT,
                    CHECK((pdf_path IS NULL) = (sha256 IS NULL))
                )
                """)
            try execute("PRAGMA application_id = 1380731202")
            try upgradeToV2()
            try upgradeToV3()
            try upgradeToV4()
        }
    }
    // The caller holds BEGIN IMMEDIATE. A second reader includes committed WAL pages
    // and cannot race another writer between the backup and the schema change.
    private func backup(version: String) throws {
        let folder = url.deletingLastPathComponent().appendingPathComponent("Backups")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent("before-v4-from-v" + version + "-" + UUID().uuidString + ".sqlite")
        let staging = target.appendingPathExtension("partial")
        defer { try? FileManager.default.removeItem(at: staging) }
        try snapshot(to: staging)
        try FileManager.default.moveItem(at: staging, to: target)
    }

    func snapshot(to target: URL) throws {
        guard !FileManager.default.fileExists(atPath: target.path) else { throw CocoaError(.fileWriteFileExists) }
        let version = try rows("PRAGMA user_version") { $0.text(0) }
        let source = try SQLite(at: url, create: false, readOnly: true)
        let saved = try SQLite(at: target, create: true)
        guard let backup = sqlite3_backup_init(saved.handle, "main", source.handle, "main") else {
            throw LibraryError.message(String(cString: sqlite3_errmsg(saved.handle)))
        }
        let copied = sqlite3_backup_step(backup, -1)
        let finished = sqlite3_backup_finish(backup)
        guard copied == SQLITE_DONE, finished == SQLITE_OK else {
            throw LibraryError.message("Could not create a complete database backup, SQLite code " + String(copied) + ".")
        }
        guard try saved.rows("PRAGMA integrity_check", map: { $0.text(0) }) == ["ok"],
              try saved.rows("PRAGMA user_version", map: { $0.text(0) }) == version else {
            throw LibraryError.message("The database backup could not be verified.")
        }
    }

    private func upgradeToV4() throws {
        try execute("CREATE TABLE research_roots(id TEXT PRIMARY KEY, path TEXT NOT NULL UNIQUE, file_id TEXT NOT NULL, bookmark TEXT, directories TEXT NOT NULL DEFAULT '[]', problem TEXT)")
        try execute("CREATE TABLE indexed_files(document TEXT PRIMARY KEY, root TEXT NOT NULL, relative TEXT NOT NULL, hash TEXT NOT NULL, file_id TEXT NOT NULL, stamp TEXT NOT NULL, state TEXT NOT NULL)")
        try execute("CREATE UNIQUE INDEX indexed_location ON indexed_files(root,relative) WHERE state != 'superseded'")
        try execute("CREATE INDEX indexed_hash ON indexed_files(hash)")
        try execute("CREATE TABLE scan_issues(root TEXT, relative TEXT, reason TEXT, hash TEXT, PRIMARY KEY(root,relative))")
        try execute("CREATE TABLE ignored_files(root TEXT, relative TEXT, hash TEXT, PRIMARY KEY(root,relative))")
        try execute("CREATE TABLE catalog_settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)")
        try execute("INSERT INTO catalog_settings VALUES ('catalog_id',?)", [UUID().uuidString])
        try execute("PRAGMA user_version = 4")
    }

    private func upgradeToV3() throws {
        try execute("ALTER TABLE materials ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0")
        try execute("CREATE TABLE pending_pdf_removal(hash TEXT PRIMARY KEY NOT NULL)")
        try execute("PRAGMA user_version = 3")
    }
    private func upgradeToV2() throws {
        try execute("ALTER TABLE materials ADD COLUMN doi_key TEXT")
        try execute("ALTER TABLE materials ADD COLUMN arxiv_key TEXT")
        let existing = try rows("SELECT id, metadata_json FROM materials") { ($0.text(0), $0.text(1)) }
        for (id, raw) in existing {
            let metadata = try JSONDecoder().decode(Metadata.self, from: Data((raw ?? "").utf8))
            try execute("UPDATE materials SET doi_key=?, arxiv_key=? WHERE id=?",
                        [metadata.identifier(.doi), metadata.identifier(.arxiv), id])
        }
        try execute("CREATE INDEX materials_doi ON materials(doi_key)")
        try execute("CREATE INDEX materials_arxiv ON materials(arxiv_key)")
        try execute("PRAGMA user_version = 2")
    }
}

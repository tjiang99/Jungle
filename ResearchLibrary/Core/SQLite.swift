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

    init(at url: URL, create: Bool) throws {
        var pointer: OpaquePointer?
        var flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW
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

    func migrate(create: Bool) throws {
        try transaction {
            let version = try rows("PRAGMA user_version") { $0.text(0) }.first
            let identity = try rows("PRAGMA application_id") { $0.text(0) }.first
            if identity == "1380731202" {
                if version == "2" { return }
                if version == "1" { try upgradeToV2(); return }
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
        }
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

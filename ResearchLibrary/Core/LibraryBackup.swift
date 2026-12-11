import Foundation

struct BackupEntry: Identifiable {
    let url: URL
    let created: Date
    let count: Int
    let catalog: String?
    let id: String
}

enum LibraryBackup {
    static var support: URL {
        let env = ProcessInfo.processInfo.environment
        if env["RESEARCHLIBRARY_TEST_PREFERENCES"] != nil, let path = env["RESEARCHLIBRARY_TEST_BACKUP_HOME"] {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        if let suite = env["RESEARCHLIBRARY_TEST_PREFERENCES"] {
            return FileManager.default.temporaryDirectory.appendingPathComponent("ResearchLibrary-QA").appendingPathComponent(suite)
        }
        if NSClassFromString("XCTestCase") != nil || env["XCTestConfigurationFilePath"] != nil {
            return FileManager.default.temporaryDirectory.appendingPathComponent("ResearchLibrary-QA/hosted-" + String(ProcessInfo.processInfo.processIdentifier))
        }
        let domain = Bundle.main.bundleIdentifier ?? "ResearchLibrary-Acceptance"
        let directory = domain == "org.researchlibrary.ResearchLibrary" ? "ResearchLibrary" : domain
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(directory)
    }
    static var repository: URL { support.appendingPathComponent("RecoverySnapshots") }

    static func isRecoveryLocation(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath()
        let oldStable = FileManager.default.urls(for:.applicationSupportDirectory, in:.userDomainMask)[0]
            .appendingPathComponent("org.researchlibrary.ResearchLibrary/RecoverySnapshots")
        return [repository, oldStable].contains { ImportFiles.within(path, $0.resolvingSymlinksInPath()) }
    }

    static func describe(_ folder: URL) throws -> BackupEntry {
        let db = try SQLite(at: folder.appendingPathComponent("library.sqlite"), create: false, readOnly: true)
        let count = try db.rows("SELECT count(*) FROM materials") { Int($0.text(0) ?? "") ?? 0 }[0]
        let catalog = try? db.rows("SELECT value FROM catalog_settings WHERE key='catalog_id'") { $0.text(0) }.first ?? nil
        return BackupEntry(url: folder, created: try folder.resourceValues(forKeys: [.creationDateKey]).creationDate ?? .distantPast,
                           count: count, catalog: catalog ?? nil, id: try PhysicalPath.info(folder,directory:true).id)
    }
    static func choices(in folder: URL = repository) throws -> [BackupEntry] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let folders = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        return folders.flatMap { dir in
            [dir, dir.appendingPathComponent("Active"), dir.appendingPathComponent("Former-empty")].compactMap { try? describe($0) }
        }.sorted { $0.created > $1.created }
    }
    // Finish the SQLite snapshot before reading its list of files. A live backup caller holds a writer reservation.
    static func copy(from source: URL, db: SQLite, to target: URL) throws {
        let fm = FileManager.default
        let parent = target.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let stage = parent.appendingPathComponent(".partial-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { if fm.fileExists(atPath: stage.path) { try? fm.removeItem(at: stage) } }
        let database = stage.appendingPathComponent("library.sqlite")
        try db.snapshot(to: database)
        let saved = try SQLite(at: database, create: false, readOnly: true)
        let rows = try saved.rows("SELECT DISTINCT pdf_path, sha256 FROM materials WHERE pdf_path IS NOT NULL") { ($0.text(0) ?? "", $0.text(1) ?? "") }
        let dest = stage.appendingPathComponent("PDFs")
        try fm.createDirectory(at: dest, withIntermediateDirectories: false)
        let originals = source.appendingPathComponent("PDFs")
        if !rows.isEmpty { _ = try PhysicalPath.info(originals, directory: true) }
        for (relative, hash) in rows {
            try Task.checkCancellation()
            guard hash.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil, relative == "PDFs/" + hash + ".pdf" else {
                throw LibraryError.message("Invalid managed PDF path in backup.")
            }
            let original = source.appendingPathComponent(relative), file = stage.appendingPathComponent(relative)
            _ = try PhysicalPath.info(original)
            try fm.copyItem(at: original, to: file)
            guard try PDFExtraction.hash(file) == hash else { throw LibraryError.message("Managed PDF verification failed. The original library is intact.") }
        }
        try fm.moveItem(at: stage, to: target)
    }
    static func restore(_ backup: BackupEntry, into parent: URL = support.appendingPathComponent("Libraries")) throws -> URL {
        let db = try SQLite(at: backup.url.appendingPathComponent("library.sqlite"), create: false, readOnly: true)
        let target = parent.appendingPathComponent("Restored Library " + UUID().uuidString.prefix(8))
        try copy(from: backup.url, db: db, to: target)
        return target
    }
}

extension LibraryStore {
    func makeBackup(in parent: URL = LibraryBackup.repository) throws -> URL {
        let tag = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let target = parent.appendingPathComponent("Library " + tag + " " + UUID().uuidString.prefix(8),isDirectory:true)
        try db.withWriter { try LibraryBackup.copy(from: root, db: db, to: target) }
        return target
    }
    func setPublicLookup(_ items: [Material], allowed: Bool) throws {
        try db.transaction {
            for item in items where !allowed || item.metadata.workflow != .slides {
                var metadata = item.metadata
                metadata.publicLookupAllowed = allowed
                try update(item, metadata: metadata, reading: item.reading, confirmReview: false)
            }
        }
    }
}

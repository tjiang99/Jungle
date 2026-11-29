import XCTest
@testable import ResearchLibrary

extension LibraryTests {
    func testTrashRestoreSharedReferenceAndPreservation() async throws {
        try fixture([["Managed paper"]])
        let bytes = try Data(contentsOf: source)
        let modified = try source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let store = try LibraryStore(root: root)
        let draft = try await store.prepare(source)
        var metadata = draft.extraction.metadata
        metadata.collections = ["School/Notes", "Reading"]
        let id = try await store.insert(metadata, reading: .reading, draft: draft)
        let file = root.appendingPathComponent("PDFs/" + draft.hash + ".pdf")
        func record() async throws -> Material {
            let rows = try await store.records()
            return try XCTUnwrap(rows.first { $0.id == id })
        }
        let initial = try await record()
        try await store.manage([initial], operation: .removeFromCollection("School"))
        let removed = try await record()
        XCTAssertEqual(removed.metadata.collections, ["Reading"])
        try await store.manage([removed], operation: .trash)
        let trashed = try await record()
        XCTAssertFalse(Scope.all.includes(trashed))
        XCTAssertTrue(Scope.deleted.includes(trashed))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        try await store.manage([trashed], operation: .restore)
        let restored = try await record()
        XCTAssertEqual(restored.id, initial.id)
        XCTAssertEqual(restored.reading, .reading)
        try await store.manage([restored], operation: .trash)
        let db = try SQLite(at: root.appendingPathComponent("library.sqlite"), create: false)
        // Simulate a legacy catalog which references this path from another row.
        let otherID = try await store.insert(Metadata(), reading: .unread)
        try db.execute("UPDATE materials SET pdf_path=?, sha256=? WHERE id=?", [initial.pdfPath, String(repeating: "c", count: 64), otherID.uuidString])
        try await store.manage([try await record()], operation: .purge)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        try db.execute("UPDATE materials SET pdf_path=NULL, sha256=NULL WHERE id=?", [otherID.uuidString])
        try db.execute("INSERT INTO pending_pdf_removal VALUES (?)", [draft.hash])
        _ = try LibraryStore(root: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        XCTAssertEqual(try source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, modified)
    }

    func testCleanupFailureIsRecoverableAndMultiSelectionIsAtomic() async throws {
        try fixture([["Purge and restore"]])
        let store = try LibraryStore(root: root)
        let draft = try await store.prepare(source)
        _ = try await store.insert(draft.extraction.metadata, reading: .unread, draft: draft)
        _ = try await store.insert(Metadata(), reading: .unread)
        let rows = try await store.records()
        try await store.manage([rows[1]], operation: .trash)
        do { try await store.manage(rows, operation: .trash); XCTFail("Stale selection succeeded") } catch {}
        let latest = try await store.records()
        XCTAssertEqual(latest.filter(\.deleted).count, 1)
        try await store.manage(latest.filter { !$0.deleted }, operation: .trash)
        let trash = try await store.records()
        let file = root.appendingPathComponent("PDFs/" + draft.hash + ".pdf")
        // Simulate unexpected replacement on disk after import.
        try Data("unrelated".utf8).write(to: file, options: .atomic)
        do { try await store.manage(trash, operation: .purge); XCTFail("Expected a cleanup warning") } catch {}
        let remaining = try await store.records()
        XCTAssertTrue(remaining.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), Data("unrelated".utf8))
        let db = try SQLite(at: root.appendingPathComponent("library.sqlite"), create: false)
        XCTAssertEqual(try db.rows("SELECT hash FROM pending_pdf_removal") { $0.text(0) }, [draft.hash])
        try Data(contentsOf: source).write(to: file)
        _ = try LibraryStore(root: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(try db.rows("SELECT hash FROM pending_pdf_removal") { $0.text(0) }.isEmpty)
    }

    func testVerifiedBackupAndFailedUpgradePreserveOldCatalog() async throws {
        let url = root.appendingPathComponent("library.sqlite")
        let db = try SQLite(at: url, create: true)
        try db.execute("CREATE TABLE materials (id TEXT PRIMARY KEY, metadata_json TEXT NOT NULL)")
        try db.execute("INSERT INTO materials VALUES ('existing','bad legacy JSON')")
        try db.execute("PRAGMA application_id=1380731202")
        try db.execute("PRAGMA user_version=1")
        XCTAssertThrowsError(try LibraryStore(root: root))
        let backup = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Backups"), includingPropertiesForKeys: nil).first)
        let saved = try SQLite(at: backup, create: false)
        for copy in [db, saved] {
            XCTAssertEqual(try copy.rows("PRAGMA user_version") { $0.text(0) }, ["1"])
            XCTAssertEqual(try copy.rows("SELECT metadata_json FROM materials WHERE id='existing'") { $0.text(0) }, ["bad legacy JSON"])
            XCTAssertEqual(try copy.rows("PRAGMA table_info(materials)") { $0.text(1) }, ["id", "metadata_json"])
            XCTAssertEqual(try copy.rows("PRAGMA integrity_check") { $0.text(0) }, ["ok"])
        }
    }
}

extension LibraryTests {
    @MainActor func testHierarchyAndDuplicateMembershipPersistWithoutExtraPDF() async throws {
        try fixture([["Title: Imported twice"]])
        for leaf in ["A", "B"] {
            let folder = directory.appendingPathComponent("Course/" + leaf)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent("paper.pdf"))
        }
        let store = try LibraryStore(root: root)
        let batch = BatchImport(store: store, sources: [directory.appendingPathComponent("Course")])
        while batch.phase == .discovering { try await Task.sleep(for: .milliseconds(10)) }
        batch.preserveFolders = true
        batch.run()
        while batch.working { try await Task.sleep(for: .milliseconds(10)) }
        let rows = try await store.records()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.metadata.collections, ["Course/A", "Course/B"])
        XCTAssertEqual(batch.diagnostics?.exactDuplicates, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("PDFs").path).count, 1)
        let branch = try XCTUnwrap(CollectionBranch.roots(rows.flatMap(\.metadata.collections)).first)
        XCTAssertEqual(branch.children?.map(\.name), ["A", "B"])
    }

    func testVersionTwoBackupCanOpenWithOriginalFields() async throws {
        let v3 = try LibraryStore(root: root)
        var metadata = Metadata()
        metadata[.type] = "Conference paper"
        metadata.collections = ["2024/Session 1"]
        metadata[.notePath] = "Run/Notes.md"
        let id = try await v3.insert(metadata, reading: .finished)
        let db = try SQLite(at: root.appendingPathComponent("library.sqlite"), create: false)
        for table in ["research_roots", "indexed_files", "scan_issues", "ignored_files", "catalog_settings"] {
            try db.execute("DROP TABLE " + table)
        }
        try db.execute("ALTER TABLE materials DROP COLUMN deleted")
        try db.execute("DROP TABLE pending_pdf_removal")
        try db.execute("PRAGMA user_version=2")
        let raw = try db.rows("SELECT metadata_json FROM materials") { $0.text(0) }
        XCTAssertThrowsError(try LibraryStore(root: root, allowUpgrade: false)) { error in
            guard case LibraryError.upgradeRequired("2") = error else { return XCTFail("Unexpected upgrade result") }
        }
        XCTAssertEqual(try db.rows("PRAGMA user_version") { $0.text(0) }, ["2"])
        let upgraded = try LibraryStore(root: root)
        let rows = try await upgraded.records()
        XCTAssertEqual(rows.first?.id, id)
        XCTAssertEqual(rows.first?.metadata.collections, metadata.collections)
        let url = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Backups"), includingPropertiesForKeys: nil).first)
        let backup = try SQLite(at: url, create: false)
        XCTAssertEqual(try backup.rows("PRAGMA user_version") { $0.text(0) }, ["2"])
        XCTAssertEqual(try backup.rows("SELECT metadata_json FROM materials") { $0.text(0) }, raw)
        XCTAssertEqual(try db.rows("SELECT metadata_json FROM materials") { $0.text(0) }, raw)
    }
}

extension LibraryTests {
    @MainActor func testCombinedFiltersAndSelectedIDs() async throws {
        let store = try LibraryStore(root: root)
        var values = Metadata()
        values[.type] = "Lecture note"
        values.collections = ["School/Week 1"]
        values.tags = ["flavour"]
        let id = try await store.insert(values, reading: .reading)
        _ = try await store.insert(values, reading: .finished)
        let model = Workspace()
        model.records = try await store.records()
        model.filters = CatalogFilters(type: "Lecture note", reading: "Reading", collection: "School", tag: "flavour")
        XCTAssertEqual(model.visible.map(\.id), [id])
        model.filters.tag = "other"
        XCTAssertTrue(model.visible.isEmpty)
        model.filters = CatalogFilters()
        let ids = Set(model.visible.map(\.id))
        model.select(ids)
        XCTAssertEqual(model.selectionIDs, ids)
        model.selectedID = id
        XCTAssertEqual(model.selectionIDs, [id])
        XCTAssertEqual(model.scopeCounts[.collection("School")], 2)
    }
}

extension LibraryTests {
    func testDuplicatePreflightAndMissingManagedRestore() async throws {
        try fixture([["Source for duplicate lookup"]])
        let store = try LibraryStore(root: root)
        let draft = try await store.prepare(source)
        let id = try await store.insert(draft.extraction.metadata, reading: .unread, draft: draft)
        let items = try await store.records()
        try await store.manage(items, operation: .trash)
        let pdfs = root.appendingPathComponent("PDFs")
        let moved = root.appendingPathComponent("Unavailable")
        try FileManager.default.moveItem(at: pdfs, to: moved)
        defer { try? FileManager.default.moveItem(at: moved, to: pdfs) }
        do { _ = try await store.prepare(source); XCTFail("Duplicate should stop before creating a staging file") }
        catch LibraryError.duplicate(let existing) { XCTAssertEqual(existing, id) }
        let trash = try await store.records()
        do { try await store.manage(trash, operation: .restore); XCTFail("Missing PDF restored") } catch {}
        let rows = try await store.records()
        XCTAssertEqual(rows.first?.deleted, true)
    }
}

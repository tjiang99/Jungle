import CoreGraphics
import XCTest

@testable import ResearchLibrary

extension LibraryTests {
    private func folder(_ path: String) throws -> URL {
        let url = directory.appendingPathComponent(path, isDirectory: true).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func copyPDF(_ folder: URL, _ name: String = "a.pdf") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.copyItem(at: source, to: url)
        return url
    }
    func testIndexRepeatLaunchMovesAndPurgeWithoutTouchingOriginal() async throws {
        let location = try folder("Finder")
        let nested = try folder("Finder/α nested")
        try fixture([["Title: Observation of Δ in B decays"]])
        let original = try copyPDF(nested)
        let bytes = try Data(contentsOf: original)
        let store = try LibraryStore(root: root)
        let rootID = try await store.register(location)
        try await store.rescan()
        let firstRows = try await store.records()
        let first = try XCTUnwrap(firstRows.first)
        XCTAssertNil(first.pdfPath)
        XCTAssertEqual(first.location?.relative, "α nested/a.pdf")
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("PDFs").path),
            [])
        let renamed = location.appendingPathComponent("renamed")
        try FileManager.default.moveItem(at: nested, to: renamed)
        let new = renamed.appendingPathComponent("μ study.pdf")
        try FileManager.default.moveItem(at: renamed.appendingPathComponent("a.pdf"), to: new)
        let reopened = try LibraryStore(root: root)
        try await reopened.rescan()
        try await reopened.rescan()
        let rows = try await reopened.records()
        XCTAssertEqual(rows.map(\.id), [first.id])
        XCTAssertEqual(rows[0].location?.rootID, rootID)
        XCTAssertEqual(reopened.pdfURL(for: rows[0])?.path, new.path)
        try await reopened.manage(rows, operation: .trash)
        let trash = try await reopened.records()
        try await reopened.manage(trash, operation: .restore)
        let active = try await reopened.records()
        try await reopened.manage(active, operation: .trash)
        let deleted = try await reopened.records()
        try await reopened.manage(deleted, operation: .purge)
        try await reopened.rescan()
        let after = try await reopened.records()
        XCTAssertTrue(after.isEmpty)
        XCTAssertEqual(try Data(contentsOf: new), bytes)
    }
    func testDuplicateConflictAndSeparateRevisions() async throws {
        let f = try folder("Finder")
        try fixture([["Title: First measurement", "LHCb-ANA-2023-123"]])
        let first = try copyPDF(f)
        let store = try LibraryStore(root: root)
        _ = try await store.register(f)
        try await store.rescan()
        _ = try copyPDF(f, "b.pdf")
        try await store.rescan()
        let duplicates = try await store.issues()
        XCTAssertEqual(duplicates.count, 1)
        try await store.resolve(duplicates[0], decision: .separate)
        try fixture([["Title: Revised measurement", "LHCb-ANA-2023-123"]])
        try Data(contentsOf: source).write(to: first, options: .atomic)
        try await store.rescan()
        let conflicts = try await store.issues()
        XCTAssertEqual(conflicts.count, 1)
        let before = try await store.records()
        let old = try XCTUnwrap(before.first { $0.location?.state == .changed })
        XCTAssertNil(store.pdfURL(for: old))
        try await store.resolve(conflicts[0], decision: .separate)
        try await store.rescan()
        let after = try await store.records()
        XCTAssertEqual(after.count, 3)
        XCTAssertEqual(after.first { $0.id == old.id }?.metadata[.title], "First measurement")
        XCTAssertEqual(after.first { $0.id == old.id }?.location?.state, .superseded)
        XCTAssertTrue(after.contains { $0.metadata[.title] == "Revised measurement" })
    }
    func testExternalCopyCollisionMissingRelinkAndDisconnectedRoot() async throws {
        let f = try folder("Finder")
        let dest = try folder("Finder/Study")
        try fixture([["Title: External source"]])
        let store = try LibraryStore(root: root)
        _ = try await store.register(f)
        try await store.importPhysical([source], destination: dest)
        try await store.rescan()
        let rows = try await store.records()
        let item = try XCTUnwrap(rows.first)
        XCTAssertEqual(
            try Data(contentsOf: source), try Data(contentsOf: XCTUnwrap(store.pdfURL(for: item))))
        try fixture([["Title: Different source"]])
        do {
            try await store.importPhysical([source], destination: dest)
            XCTFail("clobbered destination")
        } catch {}
        let target = try XCTUnwrap(store.pdfURL(for: item))
        let parked = directory.appendingPathComponent("hold.pdf")
        try FileManager.default.moveItem(at: target, to: parked)
        try await store.rescan()
        let missing = try await store.records()
        XCTAssertEqual(missing[0].location?.state, .missing)
        let again = dest.appendingPathComponent("renamed copy.pdf")
        try FileManager.default.copyItem(at: parked, to: again)
        try await store.rescan()
        try await store.relink(missing[0], to: again)
        try await store.rescan()
        let restored = try await store.records()
        XCTAssertEqual(restored.map(\.id), [item.id])
        XCTAssertEqual(restored[0].location?.state, .present)
        let moved = directory.appendingPathComponent("Relocated Finder")
        try FileManager.default.moveItem(at: f, to: moved)
        try await store.rescan()
        let roots = try await store.researchRoots()
        XCTAssertTrue(roots[0].url.path == moved.path || roots[0].problem != nil)
    }
    func testMirrorUnicodeMovedNoteProtectedBodyAndRecovery() async throws {
        let f = try folder("Finder")
        let sub = try folder("Finder/α & β")
        let vault = try folder("Synthetic Vault")
        let mirror = try folder("Synthetic Vault/Research")
        try fixture([["Title: Review of CP and mixing"]])
        _ = try copyPDF(sub, "δ #+ study.pdf")
        let store = try LibraryStore(root: root)
        let rid = try await store.register(f)
        try await store.rescan()
        let original = try await store.records()
        var m = original[0].metadata
        m[.title] = "Ω: [CP] & β / MiXeD"
        m.authors = ["M. Li", "Y: Chen"]
        try await store.update(original[0], metadata: m, reading: .reading)
        try await store.configureNotes(root: rid, vault: vault, folder: mirror, automatic: true)
        let problems = try await store.reconcileNotes()
        XCTAssertTrue(problems.isEmpty, problems.map(\.detail).joined(separator: "; "))
        let linked = try await store.records()
        let id = linked[0].id
        let note = try VaultNotes.existing(linked[0].metadata[.notePath], in: vault)
        let originalText = try String(contentsOf: note, encoding: .utf8)
        XCTAssertTrue(originalText.contains(#"title: "Ω: [CP] & β / MiXeD""#))
        XCTAssertTrue(originalText.contains("# Ω: [CP] & β / MiXeD"))
        XCTAssertTrue(originalText.contains("\(NoteFiles.linkScheme)://open?id="))
        XCTAssertTrue(originalText.contains("%23"))
        let personal = "\nResearch prose 🧪\n[[Unrelated note]]\n"
        try (originalText + personal).write(to: note, atomically: true, encoding: .utf8)
        let other = try folder("Synthetic Vault/Independent").appendingPathComponent("Moved note.md")
        try FileManager.default.moveItem(at: note, to: other)
        let reopened = try LibraryStore(root: root)
        let problems2 = try await reopened.reconcileNotes()
        XCTAssertTrue(problems2.isEmpty)
        let moved = try await reopened.records()
        XCTAssertEqual(moved[0].id, id)
        XCTAssertEqual(moved[0].metadata[.notePath], "Independent/Moved note.md")
        var changed = moved[0].metadata
        changed[.year] = "2026"
        try await reopened.update(moved[0], metadata: changed, reading: .reading)
        let updated = try await reopened.records()
        try await reopened.associatedNote(updated[0], action: .refresh)
        XCTAssertTrue(try String(contentsOf: other, encoding: .utf8).hasSuffix(personal))
        XCTAssertTrue(try String(contentsOf: other, encoding: .utf8).contains(#"year: "2026""#))
        _ = try await reopened.reconcileNotes()
        XCTAssertEqual(try NoteFiles.inventory(vault).filter { $0.id == id }.count, 1)
        try FileManager.default.removeItem(at: other)
        let lost = try await reopened.reconcileNotes()
        XCTAssertEqual(lost.map(\.id), [id])
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: sub.appendingPathComponent("δ #+ study.pdf").path))
    }
    func testExistingNoteLinkAndDuplicateNoteIdentityAreExplicit() async throws {
        let f = try folder("Finder")
        let vault = try folder("Vault")
        let mirror = try folder("Vault/Research")
        try fixture([["Title: Synthetic reference"]])
        _ = try copyPDF(f)
        let store = try LibraryStore(root: root)
        let rid = try await store.register(f)
        try await store.rescan()
        let item = (try await store.records())[0]
        let existing = mirror.appendingPathComponent("Synthetic reference.md")
        let initial = "---\ntags: [physics]\n---\n# Independent prose\n"
        try initial.write(to: existing, atomically: true, encoding: .utf8)
        try await store.configureNotes(root: rid, vault: vault, folder: mirror, automatic: true)
        let flags = try await store.reconcileNotes()
        XCTAssertEqual(flags.count, 1)
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), initial)
        try await store.associatedNote(item, action: .link(existing))
        XCTAssertTrue(
            try String(contentsOf: existing, encoding: .utf8).hasSuffix(
                "tags: [physics]\n---\n# Independent prose\n"))
        try FileManager.default.copyItem(at: existing, to: vault.appendingPathComponent("Duplicate.md"))
        let duplicate = try await store.reconcileNotes()
        XCTAssertEqual(duplicate.map(\.id), [item.id])
    }
    func testSchemaThreeConversionBackupAndManagedOwnership() async throws {
        let f = try folder("Finder")
        try fixture([["Title: Managed reference"]])
        let store = try LibraryStore(root: root)
        let draft = try await store.prepare(source)
        let id = try await store.insert(draft.extraction.metadata, reading: .finished, draft: draft)
        let db = try SQLite(at: root.appendingPathComponent("library.sqlite"), create: false)
        for table in [
            "research_roots", "indexed_files", "scan_issues", "ignored_files", "catalog_settings",
        ] { try db.execute("DROP TABLE " + table) }
        try db.execute("PRAGMA user_version=3")
        XCTAssertThrowsError(try LibraryStore(root: root, allowUpgrade: false))
        let upgraded = try LibraryStore(root: root)
        let old = (try await upgraded.records())[0]
        XCTAssertEqual(old.id, id)
        XCTAssertNil(old.location)
        _ = try await upgraded.register(f)
        let finder = try copyPDF(f)
        try await upgraded.rescan()
        try await upgraded.convertManaged(old, to: finder)
        try await upgraded.rescan()
        let indexed = (try await upgraded.records())[0]
        XCTAssertEqual(indexed.id, id)
        XCTAssertEqual(upgraded.pdfURL(for: indexed)?.path, finder.path)
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent(try XCTUnwrap(old.pdfPath)).path))
        let backup = try XCTUnwrap(
            FileManager.default.contentsOfDirectory(
                at: root.appendingPathComponent("Backups"), includingPropertiesForKeys: nil
            ).first)
        let saved = try SQLite(at: backup, create: false)
        XCTAssertEqual(try saved.rows("PRAGMA user_version") { $0.text(0) }, ["3"])
        XCTAssertEqual(try saved.rows("SELECT id FROM materials") { $0.text(0) }, [id.uuidString])
    }
    func testTitlePageAndScientificCaseAcrossTypesAndDeepLinks() throws {
        try fixture(
            [["LHCb-ANA-2024-012", "Analysis Note"], ["Title: CP Violation in B Mixing"]],
            attributes: [kCGPDFContextTitle as String: "Example.pdf"])
        let m = try PDFExtraction.inspect(source).metadata
        XCTAssertEqual(m[.title], "CP Violation in B Mixing")
        XCTAssertEqual(m[.noteID], "LHCb-ANA-2024-012")
        let id = UUID()
        let catalog = UUID().uuidString
        XCTAssertEqual(NoteFiles.recordID(NoteFiles.recordURL(id, catalog: catalog))?.id, id)
        XCTAssertNil(NoteFiles.recordID(URL(string: "\(NoteFiles.linkScheme)://open?id=bad")!))
        let note = URL(fileURLWithPath: "/tmp/Test Vault/α/Δ #+ & %.md")
        let url = try VaultNotes.uri(for: note)
        XCTAssertEqual(
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, note.path)
        XCTAssertTrue(url.absoluteString.contains("%2F"))
    }
}

extension LibraryTests {
    func testFailedNoteCommitRecoveryTemplateAndNamingCollision() async throws {
        let f = try folder("Finder")
        let vault = try folder("Vault")
        let mirror = try folder("Vault/Research")
        try fixture([["Title: Identical title", "LHCb-ANA-2022-121"]])
        _ = try copyPDF(f, "first.pdf")
        try fixture([["Title: Identical title", "LHCb-ANA-2022-122"]])
        _ = try copyPDF(f, "second.pdf")
        let store = try LibraryStore(root: root)
        let rootID = try await store.register(f)
        try await store.rescan()
        try await store.configureNotes(root: rootID, vault: vault, folder: mirror, automatic: false)
        let template = mirror.appendingPathComponent("Templates/Analysis Note.md")
        var body = try String(contentsOf: template, encoding: .utf8)
        body += "\n## My custom notes\n"
        try body.write(to: template, atomically: true, encoding: .utf8)
        let db = try SQLite(at: root.appendingPathComponent("library.sqlite"), create: false)
        let rows = try await store.records()
        XCTAssertEqual(rows.count, 2)
        try db.execute(
            "CREATE TRIGGER simulate_failure BEFORE UPDATE ON materials BEGIN SELECT RAISE(ABORT,'synthetic interruption'); END"
        )
        do {
            try await store.associatedNote(rows[0], action: .create)
            XCTFail("Expected simulated failure")
        } catch {}
        XCTAssertEqual(try NoteFiles.inventory(vault).filter { $0.id == rows[0].id }.count, 1)
        try db.execute("DROP TRIGGER simulate_failure")
        let restarted = try LibraryStore(root: root)
        let problems = try await restarted.reconcileNotes()
        XCTAssertTrue(problems.isEmpty)
        try await restarted.associatedNote(rows[1], action: .create)
        let linked = try await restarted.records()
        XCTAssertEqual(Set(linked.map { $0.metadata[.notePath] }).count, 2)
        XCTAssertTrue(linked.contains { $0.metadata[.notePath].contains($0.id.uuidString) })
        for item in linked {
            let url = try VaultNotes.existing(item.metadata[.notePath], in: vault)
            let text = try String(contentsOf: url, encoding: .utf8)
            XCTAssertTrue(text.contains("## Analysis Strategy and Fit Model"))
            XCTAssertTrue(text.contains("## My custom notes"))
            XCTAssertTrue(text.contains("note_identifier:"))
            XCTAssertFalse(text.contains("citation_key:"))
        }
        try await restarted.configureNotes(root: rootID, vault: vault, folder: mirror, automatic: true)
        XCTAssertEqual(try String(contentsOf: template, encoding: .utf8), body)
    }

    func testV4MigrationFailureRestoresV3SchemaAndBackup() async throws {
        let store = try LibraryStore(root: root)
        var m = Metadata()
        m[.title] = "Keep this metadata"
        let id = try await store.insert(m, reading: .finished)
        let db = try SQLite(at: root.appendingPathComponent("library.sqlite"), create: false)
        for table in [
            "research_roots", "indexed_files", "scan_issues", "ignored_files", "catalog_settings",
        ] { try db.execute("DROP TABLE " + table) }
        try db.execute("PRAGMA user_version=3")
        try db.execute("CREATE TABLE scan_issues(unexpected_column TEXT)")
        XCTAssertThrowsError(try LibraryStore(root: root))
        let backups = try FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent("Backups"), includingPropertiesForKeys: nil)
        let saved = try SQLite(at: XCTUnwrap(backups.first), create: false)
        for copy in [db, saved] {
            XCTAssertEqual(try copy.rows("PRAGMA user_version") { $0.text(0) }, ["3"])
            XCTAssertEqual(try copy.rows("SELECT id FROM materials") { $0.text(0) }, [id.uuidString])
            XCTAssertTrue(
                try copy.rows("SELECT 1 FROM sqlite_master WHERE name='research_roots'") { _ in true }
                    .isEmpty)
            XCTAssertEqual(try copy.rows("PRAGMA integrity_check") { $0.text(0) }, ["ok"])
        }
    }
}

extension LibraryTests {
    func testPublicInPlaceScanAndUnchangedRescan() async throws {
        guard let path = ProcessInfo.processInfo.environment["RESEARCHLIBRARY_PUBLIC_FIXTURES"] else {
            throw XCTSkip("Supply only the documented public fixture directory.")
        }
        let source = URL(fileURLWithPath: path)
        let f = try folder("Public Index")
        for name in ["nir", "atlas", "planck"] {
            try FileManager.default.copyItem(
                at: source.appendingPathComponent("rl03-" + name + ".pdf"), to: f.appendingPathComponent(name + ".pdf"))
        }
        let store = try LibraryStore(root: root)
        _ = try await store.register(f)
        let start = Date()
        try await store.rescan()
        let first = Date()
        let initial = try await store.records()
        let before = Date()
        try await store.rescan()
        let end = Date()
        let repeated = try await store.records()
        XCTAssertEqual(initial.count, 3)
        XCTAssertEqual(repeated, initial)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("PDFs").path), [])
        print(
            "RL04-PUBLIC first_ms=\(Int(first.timeIntervalSince(start)*1000)) unchanged_ms=\(end.timeIntervalSince(before)*1000) contributor_characters=\(initial.first(where:{$0.metadata[.collaboration]=="Planck Collaboration"})?.metadata[.contributorText].count ?? 0)"
        )
    }
}

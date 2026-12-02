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
    func testRemoveFinderFoldersPreservesOriginalsAndRestoresRegistration() async throws {
        let shelf = try folder("Shelf")
        let study = try folder("Shelf/Study")
        let subfolder = try folder("Shelf/Study/Notes")
        let sibling = try folder("Shelf/Study 2")
        let notes = try folder("Vault/Research")
        let vault = notes.deletingLastPathComponent()
        _ = try folder("Vault/.obsidian")
        try fixture([["Original paper"]])
        let pdf = try copyPDF(subfolder)
        let pdfBytes = try Data(contentsOf: pdf)
        let extra = study.appendingPathComponent("working.txt")
        try Data("working notes".utf8).write(to: extra)
        let store = try LibraryStore(root: root)
        let rootID = try await store.register(shelf)
        try await store.rescan()
        try await store.configureNotes(root: rootID, vault: vault, folder: notes, automatic: true)
        try await store.configure(ObsidianConnection(vaultPath: vault.path, pdfRootPath: shelf.path,
                                                   destination: "Research", templateName: NoteFiles.research, customTemplate: ""))
        _ = try await store.reconcileNotes()
        let initial = try await store.records()
        let original = try XCTUnwrap(initial.first)
        let note = try await store.locateNote(original)
        let noteBytes = try Data(contentsOf: note)

        try await store.removeFolder(rootID: rootID, relative: "Study")
        try fixture([["New paper in removed folder"]])
        _ = try copyPDF(subfolder, "late.pdf")
        try fixture([["New paper in sibling"]])
        _ = try copyPDF(sibling, "sibling.pdf")
        let reopened = try LibraryStore(root: root)
        try await reopened.importPhysical([shelf], destination: nil)
        let queued = try await reopened.syncRoot(rootID, paths: ["Study/Notes/late.pdf"], automatic: true)
        XCTAssertTrue(queued.isEmpty)
        try await reopened.rescan()
        let active = try await reopened.researchRoots()
        XCTAssertEqual(active.first?.directories.filter { !$0.isEmpty }, ["Study 2"])
        var records = try await reopened.records()
        XCTAssertEqual(records.count, 2)
        let retained = try XCTUnwrap(records.first { $0.id == original.id })
        XCTAssertFalse(Scope.physical(rootID, "").includes(retained))
        XCTAssertTrue(Scope.all.includes(retained))
        XCTAssertEqual(retained.metadata, original.metadata)
        XCTAssertEqual(retained.reading, original.reading)
        XCTAssertEqual(reopened.pdfURL(for: retained)?.path, pdf.path)

        try await reopened.removeFolder(rootID: rootID, relative: "")
        try fixture([["Late paper in removed root"]])
        _ = try copyPDF(shelf, "root-late.pdf")
        let again = try LibraryStore(root: root)
        _ = try await again.syncRoot(rootID, paths: [""], automatic: true)
        try await again.rescan()
        let roots = try await again.researchRoots()
        XCTAssertTrue(roots.isEmpty)
        records = try await again.records()
        XCTAssertEqual(records.count, 2)
        XCTAssertTrue(records.allSatisfy { $0.location?.inRegisteredFolder == false })
        let linked = try await again.locateNote(retained)
        XCTAssertEqual(try Data(contentsOf: linked), noteBytes)
        XCTAssertEqual(try Data(contentsOf: pdf), pdfBytes)
        XCTAssertEqual(try String(contentsOf: extra, encoding: .utf8), "working notes")
        let movedNote = vault.appendingPathComponent("User renamed this.md")
        try FileManager.default.moveItem(at: note, to: movedNote)
        let problems = try await again.reconcileNotes()
        let report = try await again.checkConnectedFiles()
        XCTAssertTrue(problems.isEmpty)
        XCTAssertTrue(report.contains("0 matching Finder originals"), report)
        records = try await again.records()
        XCTAssertEqual(records.first { $0.id == original.id }?.metadata, original.metadata)
        try FileManager.default.moveItem(at: movedNote, to: note)

        let restored = try await again.register(shelf)
        XCTAssertEqual(restored, rootID)
        try await again.rescan()
        records = try await again.records()
        XCTAssertEqual(records.count, 3)
        XCTAssertFalse(try XCTUnwrap(records.first { $0.id == original.id }?.location).inRegisteredFolder)
        let restoredChild = try await again.register(study)
        XCTAssertEqual(restoredChild, rootID)
        try await again.rescan()
        records = try await again.records()
        XCTAssertEqual(records.count, 4)
        XCTAssertTrue(try XCTUnwrap(records.first { $0.id == original.id }?.location).inRegisteredFolder)
        XCTAssertEqual(records.first { $0.id == original.id }?.metadata, original.metadata)
    }

    func testIndividualFileFollowsFinderThenJoinsFolderWithoutIndexingSiblings() async throws {
        let picked = try folder("Shelf")
        let next = try folder("Filed/Week 1")
        try fixture([["Title: Selected material"]])
        let pdf = try copyPDF(picked)
        let bytes = try Data(contentsOf: pdf)
        try fixture([["Title: Unselected sibling"]])
        _ = try copyPDF(picked, "sibling.pdf")
        let store = try LibraryStore(root: root)
        let id: UUID
        do {
            let draft = try await store.prepare(pdf, followOriginal: true)
            id = try await store.insert(draft.metadataForReview, reading: .reading, draft: draft)
        }
        try await store.rescan()
        var records = try await store.records()
        XCTAssertEqual(records.map(\.id), [id])
        XCTAssertEqual(store.pdfURL(for: records[0])?.path, pdf.path)
        XCTAssertTrue(Scope.individualFolder(picked.path).includes(records[0]))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("PDFs").path).isEmpty)

        let moved = next.appendingPathComponent("Renamed.pdf")
        try FileManager.default.moveItem(at: pdf, to: moved)
        let reopened = try LibraryStore(root: root)
        try await reopened.rescan()
        records = try await reopened.records()
        XCTAssertEqual(records.map(\.id), [id])
        XCTAssertEqual(reopened.pdfURL(for: records[0])?.path, moved.path)
        XCTAssertEqual(records.first?.reading, .reading)
        XCTAssertTrue(Scope.individualFolder(next.path).includes(records[0]))
        XCTAssertFalse(Scope.individualFolder(picked.path).includes(records[0]))
        let outer = try await reopened.register(next.deletingLastPathComponent())
        try await reopened.rescan()
        records = try await reopened.records()
        XCTAssertEqual(records.map(\.id), [id])
        XCTAssertEqual(records.first?.location?.rootID, outer)
        let roots = try await reopened.researchRoots()
        XCTAssertEqual(roots.map(\.id), [outer])
        try await reopened.removeFolder(rootID: outer, relative: "Week 1")
        XCTAssertEqual(try Data(contentsOf: moved), bytes)
        XCTAssertTrue(FileManager.default.fileExists(atPath: picked.appendingPathComponent("sibling.pdf").path))
    }

    func testRemoveEntireVirtualBranchPreservesRecordsAndOtherMemberships() async throws {
        let store = try LibraryStore(root: root)
        var metadata = Metadata()
        metadata.collections = ["Course/Week 1/Readings", "Course/Week 2", "Coursework"]
        let id = try await store.insert(metadata, reading: .reading)
        try await store.removeCollectionBranch("Course")
        let reopened = try LibraryStore(root: root)
        let records = try await reopened.records()
        XCTAssertEqual(records.map(\.id), [id])
        XCTAssertEqual(records.first?.metadata.collections, ["Coursework"])
        XCTAssertEqual(records.first?.reading, .reading)
    }

    func testOlderNamedCollectionFollowsFolderAndIncludesNewFilesAfterRestart() async throws {
        let shelf = try folder("Shelf")
        try fixture([["Title: Prior managed PDF"]])
        _ = try copyPDF(shelf, source.lastPathComponent)
        let store = try LibraryStore(root: root)
        let managed = try await store.prepare(source)
        var metadata = managed.metadataForReview
        metadata.collections = ["Course", "Reading"]
        let id = try await store.insert(metadata, reading: .finished, draft: managed)
        _ = try await store.connectCollection("Course", to: shelf)
        try await store.rescan()
        let later = try folder("Shelf/Next week")
        try fixture([["Title: Newly filed PDF"]])
        let added = try copyPDF(later, "later.pdf")
        let reopened = try LibraryStore(root: root)
        try await reopened.rescan()
        var rows = try await reopened.records()
        XCTAssertEqual(rows.filter(Scope.collection("Course").includes).count, 2)
        XCTAssertEqual(rows.filter(Scope.collection("Course/Next week").includes).count, 1)
        XCTAssertEqual(rows.first(where: { $0.id == id })?.reading, .finished)
        try await reopened.removeCollectionBranch("Course")
        rows = try await reopened.records()
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.filter(Scope.collection("Course").includes).isEmpty)
        XCTAssertEqual(rows.filter(Scope.collection("Reading").includes).map(\.id), [id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: added.path))
    }

    @MainActor func testAddingParentAfterChildAndLiveIndividualMove() async throws {
        let parent = try folder("Shelf")
        let child = try folder("Shelf/Course")
        let outside = try folder("Other")
        try fixture([["Title: Live selected PDF"]])
        let file = try copyPDF(child)
        let store = try LibraryStore(root: root)
        let childID = try await store.register(child)
        let draft = try await store.prepare(file, followOriginal: true)
        let id = try await store.insert(draft.metadataForReview, reading: .finished, draft: draft)
        let parentID = try await store.register(parent)
        try await store.rescan()
        let model = Workspace()
        model.store = store
        model.roots = try await store.researchRoots()
        model.records = try await store.records()
        model.scope = .physical(parentID, "")
        XCTAssertEqual(model.topFolders.map(\.id), [parentID])
        XCTAssertEqual(model.folderScope(parentID, path: "Course"), .physical(childID, ""))
        XCTAssertEqual(model.scopedRecords.map(\.id), [id])
        XCTAssertEqual(model.scopeCounts[.physical(parentID, "")], 1)
        model.directorySync.configure(model)
        defer { model.directorySync.stop(); model.indexTask?.cancel() }
        let moved = outside.appendingPathComponent("Following.pdf")
        try FileManager.default.moveItem(at: file, to: moved)
        try fixture([["Title: Unselected PDF beside moved file"]])
        _ = try copyPDF(outside, "unselected.pdf")
        let deadline = Date().addingTimeInterval(18)
        while model.records.first?.location?.rootURL.path != outside.path && Date() < deadline {
            try await Task.sleep(for: .milliseconds(150))
        }
        XCTAssertEqual(model.records.map(\.id), [id])
        XCTAssertEqual(model.records.first.flatMap(store.pdfURL(for:))?.path, moved.path)
        model.directorySync.stop()
        try await store.removeIndividualFolder(outside)
        let reopened = try LibraryStore(root: root)
        try await reopened.rescan()
        let rows = try await reopened.records()
        XCTAssertEqual(rows.map(\.id), [id])
        XCTAssertFalse(try XCTUnwrap(rows.first?.location).inRegisteredFolder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.path))
    }

    func testRemovalAndPendingMoveCannotInvalidateEachOther() async throws {
        let shelf = try folder("Shelf")
        _ = try folder("Shelf/File here")
        try fixture([["Paper to file"]])
        let pdf = try copyPDF(shelf)
        let store = try LibraryStore(root: root)
        let id = try await store.register(shelf)
        try await store.rescan()
        let records = try await store.records()
        let plan = try await store.planMoves(records, to: id, directory: "File here")
        let move = try XCTUnwrap(plan.first)
        try await store.beginMove(move)
        do {
            try await store.removeFolder(rootID: id, relative: "File here")
            XCTFail("Removed a folder with a committed incoming move")
        } catch { XCTAssertTrue(error.localizedDescription.contains("pending PDF move")) }
        try await store.finishMove(move.document)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pdf.path))
        let filed = try await store.records()
        let outgoing = try await store.planMoves(filed, to: id, directory: "")
        let staleMove = try XCTUnwrap(outgoing.first)
        try await store.removeFolder(rootID: id, relative: "File here")
        do {
            try await store.beginMove(staleMove)
            XCTFail("Moved a PDF out of a folder removed after planning")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Source root unavailable")) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: shelf.appendingPathComponent(move.destination).path))
    }

    @MainActor func testEventStreamAfterStartupAndAfterReopeningDisabledDirectory() async throws {
        let dir = try folder("Shelf")
        let store = try LibraryStore(root: root)
        let id = try await store.register(dir)
        let model = Workspace()
        model.store = store
        model.roots = try await store.researchRoots()
        defer { model.directorySync.stop(); model.indexTask?.cancel() }
        func until(_ condition: () -> Bool) async throws {
            let end = Date().addingTimeInterval(16)
            while !condition() && Date() < end { try await Task.sleep(for: .milliseconds(150)) }
            XCTAssertTrue(condition())
        }
        model.directorySync.configure(model)
        try await until { model.roots.first?.lastSync != nil }
        let nested = try folder("Shelf/Incoming")
        try fixture([["Title: Live synchronization fixture"]])
        _ = try copyPDF(nested)
        try await until { model.records.count == 1 }
        XCTAssertEqual(model.records.first?.location?.relative, "Incoming/a.pdf")
        let uuid = model.records.first?.id
        model.directorySync.stop()
        try await store.setSetting("sync.enabled." + id, "0")
        try FileManager.default.moveItem(at: nested, to: dir.appendingPathComponent("Moved"))
        let reopened = try LibraryStore(root: root)
        model.store = reopened
        model.roots = try await reopened.researchRoots()
        XCTAssertFalse(model.roots[0].autoSync)
        try await reopened.setSetting("sync.enabled." + id, "1")
        model.roots = try await reopened.researchRoots()
        model.directorySync.configure(model)
        try await until { model.records.first?.location?.relative == "Moved/a.pdf" }
        XCTAssertEqual(model.records.first?.id, uuid)
    }

    func testIncrementalSettlingCompletionDeletionAndPurgedRename() async throws {
        let dir = try folder("Shelf")
        let nested = try folder("Shelf/New")
        let store = try LibraryStore(root: root)
        let id = try await store.register(dir)
        let incomplete = nested.appendingPathComponent("download.pdf")
        try Data("%PDF-1.7\n%%EOF\n1 0 obj\n".utf8).write(to: incomplete)
        let first = try await store.syncRoot(id, paths: ["New"], automatic: true)
        XCTAssertEqual(first, ["New/download.pdf"])
        try await Task.sleep(for: .seconds(1.6))
        _ = try await store.syncRoot(id, paths: first, automatic: true)
        let partial = try await store.records(), issues = try await store.issues()
        XCTAssertTrue(partial.isEmpty)
        XCTAssertTrue(issues.contains { $0.reason.contains("complete PDF") })
        try fixture([["Title: Synthetic completion", "LHCb-ANA-2026-099"]])
        try Data(contentsOf: source).write(to: incomplete)
        _ = try await store.syncRoot(id, paths: first, automatic: true)
        try await Task.sleep(for: .seconds(1.6))
        _ = try await store.syncRoot(id, paths: first, automatic: true)
        _ = try await store.syncRoot(id, paths: first, automatic: true)
        let rows = try await store.records(), roots = try await store.researchRoots()
        XCTAssertEqual(rows.count, 1)
        XCTAssertNotNil(roots.first?.lastSync)
        XCTAssertTrue(roots[0].directories.contains("New"))
        XCTAssertNotEqual(rows[0].metadata.publicLookupAllowed, true)
        XCTAssertFalse(rows[0].needsCitationDecision)
        let renamed = dir.appendingPathComponent("renamed.pdf")
        try FileManager.default.moveItem(at: incomplete, to: renamed)
        _ = try await store.syncRoot(id, paths: ["renamed.pdf"])
        let moved = try await store.records()
        XCTAssertEqual(rows.map(\.id), moved.map(\.id))
        try await store.manage(moved, operation: .trash)
        let trashed = try await store.records()
        try await store.manage(trashed, operation: .purge)
        try FileManager.default.moveItem(at: renamed, to: dir.appendingPathComponent("again.pdf"))
        try await store.rescan()
        let after = try await store.records()
        XCTAssertTrue(after.isEmpty)
    }

    func testJournalBatchAndRecoveryKeepOriginalVaultAndAuthorText() async throws {
        let from = try folder("Inbox"), to = try folder("Filed"), target = try folder("Filed/Studies")
        let vault = try folder("Vault"), notes = try folder("Vault/Papers")
        let store = try LibraryStore(root: root)
        let src = try await store.register(from), dst = try await store.register(to)
        for name in ["Alpha","Beta"] {
            try fixture([["Title: Measurement of synthetic " + name]])
            _ = try copyPDF(from, name + ".pdf")
        }
        try await store.rescan()
        let rows = try await store.records()
        for row in rows {
            var m = row.metadata
            m.tags = ["retain"]; m.authors = ["First, A.", "Second, B."]
            m.collections = ["Seminar"]; m[.citationKey] = row.id.uuidString
            try await store.update(row, metadata: m, reading: .reading)
        }
        try await store.configureNotes(root: src, vault: vault, folder: notes, automatic: true)
        _ = try await store.reconcileNotes()
        let before = try await store.records()
        let sentinel = "\n## User comments\n[[Colleague note]]\n"
        for row in before {
            let note = try VaultNotes.existing(row.metadata[.notePath], in: vault)
            let body = try String(contentsOf: note, encoding: .utf8)
            try (body + sentinel).write(to: note, atomically: true, encoding: .utf8)
        }
        let collision = target.appendingPathComponent("Beta.pdf")
        try Data("existing".utf8).write(to: collision)
        do { _ = try await store.planMoves(before, to: dst, directory: "Studies"); XCTFail("Accepted conflicting batch") } catch {}
        XCTAssertEqual(try Data(contentsOf: collision), Data("existing".utf8))
        try FileManager.default.removeItem(at: collision)
        let alternate = target.appendingPathComponent("Different name.pdf")
        try FileManager.default.copyItem(at: from.appendingPathComponent("Alpha.pdf"), to: alternate)
        do { _ = try await store.planMoves(before, to: dst, directory: "Studies"); XCTFail("Accepted an unindexed identical PDF") } catch {}
        try FileManager.default.removeItem(at: alternate)
        let plan = try await store.planMoves(before, to: dst, directory: "Studies")
        XCTAssertEqual(plan.count, 2)
        for m in plan { try await store.beginMove(m) }
        // Simulate process death after the first rename, before its database commit.
        try FileManager.default.moveItem(at: from.appendingPathComponent(plan[0].source), to: to.appendingPathComponent(plan[0].destination))
        let restarted = try LibraryStore(root: root)
        try await restarted.rescan()
        let recovery = try await restarted.recoverMoves(), problems = try await restarted.reconcileNotes()
        XCTAssertTrue(recovery.isEmpty, recovery.description)
        XCTAssertTrue(problems.isEmpty, problems.map(\.detail).description)
        let after = try await restarted.records()
        XCTAssertEqual(after.count, 2)
        for row in after {
            let old = try XCTUnwrap(before.first { $0.id == row.id })
            XCTAssertEqual(row.metadata, old.metadata)
            XCTAssertEqual(row.reading, old.reading)
            XCTAssertEqual(row.location?.rootID, dst)
            XCTAssertEqual(row.location?.hash, old.location?.hash)
            let note = try await restarted.locateNote(row)
            let body = try String(contentsOf: note, encoding: .utf8)
            XCTAssertTrue(body.hasSuffix(sentinel))
            let newPDF = try XCTUnwrap(restarted.pdfURL(for: row))
            XCTAssertTrue(body.contains("[PDF](<" + newPDF.absoluteString + ">)"))
            XCTAssertFalse(FileManager.default.fileExists(atPath: from.appendingPathComponent(old.location!.relative).path))
        }
        XCTAssertEqual(try NoteFiles.inventory(vault).compactMap(\.id).count, 2)
    }

    func testCrossVolumeVerifiedMove() async throws {
        guard let mounted = ProcessInfo.processInfo.environment["JUNGLE_TEST_VOLUME"] else {
            throw XCTSkip("Set JUNGLE_TEST_VOLUME to a disposable mounted image.")
        }
        let target = URL(fileURLWithPath: mounted).appendingPathComponent("Jungle-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: target) }
        let input = try folder("Shelf")
        try fixture([["Title: Cross-volume transfer"]])
        let sourcePDF = try copyPDF(input)
        let bytes = try Data(contentsOf: sourcePDF)
        let store = try LibraryStore(root: root)
        _ = try await store.register(input)
        let destinationID = try await store.register(target)
        try await store.rescan()
        let originals = try await store.records()
        let plans = try await store.planMoves(originals, to: destinationID, directory: "")
        let move = try XCTUnwrap(plans.first)
        XCTAssertNotEqual(move.sourceID.split(separator: ":").first, move.parentID.split(separator: ":").first)
        try await store.beginMove(move)
        let reopened = try LibraryStore(root: root)
        let failures = try await reopened.recoverMoves()
        XCTAssertTrue(failures.isEmpty, failures.description)
        let after = try await reopened.records()
        XCTAssertEqual(after.map(\.id), originals.map(\.id))
        XCTAssertEqual(after[0].location?.rootID, destinationID)
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent(move.destination)), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourcePDF.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [move.destination])
    }

    func testManagedMoveAndPublishedDestinationConflict() async throws {
        let to = try folder("Out"), store = try LibraryStore(root: root)
        let dst = try await store.register(to)
        try fixture([["Title: Managed move"]])
        let draft = try await store.prepare(source)
        let id = try await store.insert(draft.metadataForReview, reading: .reading, draft: draft)
        let rows = try await store.records()
        let planned = try await store.planMoves(rows, to: dst, directory: "")
        let move = try XCTUnwrap(planned.first)
        try await store.beginMove(move)
        let target = to.appendingPathComponent(move.destination)
        try Data("other file".utf8).write(to: target)
        let failed = try await store.recoverMoves()
        XCTAssertEqual(failed.count, 1)
        XCTAssertEqual(try Data(contentsOf: target), Data("other file".utf8))
        try FileManager.default.removeItem(at: target)
        let recovered = try await store.recoverMoves()
        XCTAssertTrue(recovered.isEmpty)
        let current = try await store.records()
        XCTAssertEqual(current.map(\.id), [id])
        XCTAssertNil(current[0].pdfPath)
        XCTAssertEqual(current[0].location?.hash, rows[0].hash)
        XCTAssertEqual(try Data(contentsOf: target), try Data(contentsOf: source))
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

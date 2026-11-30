import Foundation
import XCTest
@testable import ResearchLibrary

extension LibraryTests {
    func testCrossRootMoveAndIndependentPhysicalCopies() async throws {
        let fm = FileManager.default
        let a = directory.appendingPathComponent("Z").resolvingSymlinksInPath()
        let b = directory.appendingPathComponent("A").resolvingSymlinksInPath()
        for dir in [a,b] { try fm.createDirectory(at:dir,withIntermediateDirectories:false) }
        try fixture([["Title: Synthetic measurement","Abstract","Isolated test"]])
        let original = a.appendingPathComponent("original.pdf")
        try fm.copyItem(at:source,to:original)
        let store = try LibraryStore(root:root)
        _ = try await store.register(a); _ = try await store.register(b)
        try await store.rescan()
        var rows = try await store.records(); let id = try XCTUnwrap(rows.first?.id)
        try fm.copyItem(at:original,to:b.appendingPathComponent("copy.pdf"))
        try await store.rescan(); rows = try await store.records()
        XCTAssertEqual(rows.count,2)
        let old = try XCTUnwrap(rows.first { $0.id == id })
        let related = RelatedVersion.find(for:old,among:rows)
        XCTAssertEqual(related.count,1); XCTAssertTrue(related[0].reason.contains("Identical"))
        try fm.moveItem(at:original,to:b.appendingPathComponent("moved.pdf"))
        try await store.rescan(); try await store.rescan(); rows = try await store.records()
        XCTAssertEqual(rows.count,2)
        XCTAssertEqual(rows.first { $0.id == id }?.location?.relative,"moved.pdf")
        XCTAssertEqual(rows.first { $0.id == id }?.location?.state,.present)
    }

    func testWorkEvidenceSeparatesBookEditionsAndArxivRevisions() {
        func row(_ m:Metadata) -> Material {
            Material(id:UUID(),metadata:m,reading:.unread,imported:Date(),modified:Date(),revision:1,verified:true,pdfPath:nil,hash:nil,originalName:nil)
        }
        var m = Metadata(); m[.arxiv] = "2401.01234v1"
        let preprint = row(m); m[.arxiv] = "2401.01234v3"; m[.doi] = "10.1234/example"
        XCTAssertEqual(RelatedVersion.find(for:preprint,among:[row(m)]).count,1)
        m = Metadata(); m[.type] = "Book"; m[.title] = "Signals in Matter"; m.authors = ["Mary Soto"]
        let original = row(m); m[.edition] = "Second"; let otherEdition = row(m); m.authors = ["Other Author"]
        XCTAssertEqual(RelatedVersion.find(for:original,among:[otherEdition,row(m)]).map(\.id),[otherEdition.id])
        m = Metadata(); m[.noteID] = "LHCb-ANA-20XX-YYY"
        XCTAssertTrue(RelatedVersion.find(for:row(m),among:[row(m)]).isEmpty)
        m[.noteID] = "LHCb-ANA-2020-123"
        XCTAssertEqual(RelatedVersion.find(for:row(m),among:[row(m)]).count,1)
    }

    func testPermanentCopyPreservesRecordsAndExistingDestination() async throws {
        let store = try LibraryStore(root:root)
        try fixture([["Synthetic working document"]]); let draft = try await store.prepare(source)
        var m = Metadata(); m[.title] = "Local working copy"; m.tags = ["keep"]
        let id = try await store.insert(m,reading:.reading,draft:draft)
        let parent = directory.appendingPathComponent("Application Support")
        let occupied = parent.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at:occupied,withIntermediateDirectories:true)
        try Data("Existing working data".utf8).write(to:occupied.appendingPathComponent("sentinel"))
        let copy = try await store.savePermanentCopy(in:parent)
        XCTAssertNotEqual(copy,occupied); XCTAssertTrue(LibraryLocation.isTemporary(root))
        XCTAssertFalse(LibraryLocation.isTemporary(URL(fileURLWithPath:"/Users/test/Library/Application Support/ResearchLibrary/Library")))
        let catalog = try await store.setting("catalog_id")
        let reopened = try LibraryStore(root:copy,allowCreate:false,expectedID:catalog)
        let rows = try await reopened.records(); let record = try XCTUnwrap(rows.first)
        XCTAssertEqual(record.id,id); XCTAssertEqual(record.reading,.reading); XCTAssertEqual(record.metadata.tags,["keep"])
        let file = try XCTUnwrap(reopened.pdfURL(for:record)); XCTAssertEqual(try PDFExtraction.hash(file),draft.hash)
        XCTAssertEqual(try String(contentsOf:occupied.appendingPathComponent("sentinel"),encoding:.utf8),"Existing working data")
    }
    func testProductionLocationAndLegacyReturnLinks() throws {
        let support = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        XCTAssertTrue(LibraryLocation.requiresExplicitSelection(support.appendingPathComponent("ResearchLibrary-Acceptance/Diagnostics/Working")))
        XCTAssertTrue(LibraryLocation.isTemporary(URL(fileURLWithPath:"/Users/test/Library/Containers/example/Data/tmp/Fixture")))
        XCTAssertFalse(LibraryLocation.requiresExplicitSelection(support.appendingPathComponent("ResearchLibrary/Library")))
        XCTAssertTrue(LibraryBackup.isRecoveryLocation(LibraryBackup.repository.appendingPathComponent("Snapshot")))
        XCTAssertTrue(LibraryBackup.isRecoveryLocation(support.appendingPathComponent("org.researchlibrary.ResearchLibrary/RecoverySnapshots/Active")))
        XCTAssertFalse(LibraryBackup.isRecoveryLocation(support.appendingPathComponent("ResearchLibrary/Library")))
        let id = UUID(), catalog = UUID().uuidString
        XCTAssertEqual(NoteFiles.recordID(URL(string:"researchlibrary://open?id=" + id.uuidString)!)?.id,id)
        XCTAssertEqual(NoteFiles.recordID(URL(string:"researchlibrary://open?id=" + id.uuidString + "&catalog=" + catalog)!)?.catalog,catalog)
        XCTAssertNil(NoteFiles.recordID(URL(string:"researchlibrary://open?id=" + id.uuidString + "&id=" + id.uuidString)!))
    }
}

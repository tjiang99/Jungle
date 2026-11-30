import Foundation
import XCTest
@testable import ResearchLibrary

extension LibraryTests {
    func testFullTextPagesMetadataAndIncrementalRemoval() async throws {
        try fixture([["Cover"],["Nonlinear solenoid calibration"],["Tail"]])
        let store = try LibraryStore(root:root)
        let draft = try await store.prepare(source)
        var m = Metadata()
        m[.title] = "Magnetic measurement"
        m.authors = ["Zoë Example"]
        m[.summary] = "Cryogenic method"; m[.abstract] = "Abstract tracer"
        m[.doi] = "10.1234/sample"; m.tags = ["polarimetry"]
        let id = try await store.insert(m,reading:.reading,draft:draft)
        let index = FullTextIndex(catalog:"test",root:root,cache:directory.appendingPathComponent("Index"))
        var rows = try await store.records()
        XCTAssertEqual(try index.update(rows,store:store).parsedPDFs,1)
        let hits = try index.search("SOLENOID cali")
        XCTAssertEqual(hits.map(\.page),[2]); XCTAssertEqual(hits.first?.document,id)
        XCTAssertTrue(hits.first?.snippet.contains("Nonlinear") == true)
        for q in ["zoe","cryogenic","abstract tracer","polarimetry","10.1234/sample","magnetic"] {
            XCTAssertEqual(try index.search(q).first?.page,0)
        }
        XCTAssertEqual(try index.update(rows,store:store).parsedPDFs,0)
        let item = try XCTUnwrap(rows.first)
        m[.summary] = "Warm method"
        try await store.update(item,metadata:m,reading:.finished)
        rows = try await store.records()
        XCTAssertEqual(try index.update(rows,store:store).parsedPDFs,0)
        XCTAssertTrue(try index.search("cryogenic").isEmpty)
        XCTAssertEqual(try index.search("warm").count,1)
        try await store.manage(rows,operation:.trash)
        rows = try await store.records()
        _ = try index.update(rows,store:store)
        XCTAssertTrue(try index.search("solenoid").isEmpty)
        try await store.manage(rows,operation:.restore)
        rows = try await store.records()
        _ = try index.update(rows,store:store)
        XCTAssertEqual(try index.search("solenoid").count,1)
        let file = try XCTUnwrap(store.pdfURL(for:item))
        try FileManager.default.moveItem(at:file,to:directory.appendingPathComponent("Unavailable.pdf"))
        XCTAssertEqual(try index.update(rows,store:store).unreadable,1)
        XCTAssertTrue(try index.search("solenoid").isEmpty)
        XCTAssertEqual(try index.search("warm").count,1)
        XCTAssertNotEqual(index.file,FullTextIndex(catalog:"test",root:directory,cache:directory.appendingPathComponent("Index")).file)
    }
}

extension LibraryTests {
    func testExplicitOCRIndexesOnlyTheChosenImagePage() async throws {
        var sample = try XCTUnwrap(RepairCorpus.cases.first { $0.name == "book" })
        sample.padding = 0
        try RepairCorpus.write(sample,to:source)
        let store = try LibraryStore(root:root)
        let draft = try await store.prepare(source)
        _ = try await store.insert(Metadata(),reading:.unread,draft:draft)
        let rows = try await store.records()
        let index = FullTextIndex(catalog:"test",root:root,cache:directory.appendingPathComponent("Index"))
        XCTAssertEqual(try index.update(rows,store:store).imageOnly,1)
        XCTAssertTrue(try index.search("detectors").isEmpty)
        try index.recognizePage(1,item:try XCTUnwrap(rows.first),store:store)
        XCTAssertEqual(try index.search("particle detectors").map(\.page),[1])
        XCTAssertEqual(try index.update(rows,store:store).parsedPDFs,0)
        XCTAssertEqual(try index.search("detectors").count,1)
    }
}

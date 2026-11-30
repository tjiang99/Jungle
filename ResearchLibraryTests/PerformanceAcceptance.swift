import Foundation
import PDFKit
import XCTest
@testable import ResearchLibrary

extension LibraryTests {
    func testMeasuredSyntheticWorkloads() async throws {
        guard let output = ProcessInfo.processInfo.environment["RL_PERFORMANCE_OUTPUT"] else {
            throw XCTSkip("Set RL_PERFORMANCE_OUTPUT to save a local benchmark.")
        }
        let store = try LibraryStore(root:root)
        var rows: [[String:Double]] = []
        let index = FullTextIndex(catalog:"perf",root:root,cache:directory.appendingPathComponent("Index"))
        var previous = 0
        for count in [18,250,2000] {
            let start = Date()
            for i in previous..<count {
                var m = Metadata()
                m[.title] = "Synthetic measurement series " + String(i)
                m[.summary] = "Detector resolution and timing for run " + String(i)
                m.authors = ["Reader, A."]; m.tags = ["timing"]
                _ = try await store.insert(m,reading:.unread)
            }
            let written = Date()
            let items = try await store.records()
            let loaded = Date()
            let coverage = try index.update(items,store:store)
            let indexed = Date()
            let warm = try index.update(items,store:store)
            let repeated = Date()
            var searchTimes: [Double] = []
            for n in 0..<40 {
                let query = "measurement series " + String((n*17)%count)
                let startQuery = Date()
                let found = try index.search(query)
                XCTAssertFalse(found.isEmpty)
                searchTimes.append(1000 * Date().timeIntervalSince(startQuery))
            }
            XCTAssertEqual(coverage.indexed,count); XCTAssertEqual(warm.parsedPDFs,0)
            rows.append(["catalogRecords":Double(count),"insertAdditionalSeconds":written.timeIntervalSince(start),"listSeconds":loaded.timeIntervalSince(written),"incrementalIndexSeconds":indexed.timeIntervalSince(loaded),"unchangedIndexSeconds":repeated.timeIntervalSince(indexed),"searchMedianMS":searchTimes.sorted()[20],"searchP95MS":searchTimes.sorted()[37]])
            previous = count
        }
        let finder = directory.appendingPathComponent("Finder")
        try FileManager.default.createDirectory(at:finder,withIntermediateDirectories:false)
        for i in 0..<20 {
            try fixture([["Title: Synthetic detector sample " + String(i),"By Ada Example","Abstract","Simulated geometry."]])
            try FileManager.default.copyItem(at:source,to:finder.appendingPathComponent("Sample-\(i).pdf"))
        }
        try fixture((1...320).map { ["Synthetic monograph page " + String($0),"Optical calibration reference number " + String($0)] })
        try FileManager.default.copyItem(at:source,to:finder.appendingPathComponent("Book.pdf"))
        _ = try await store.register(finder)
        let start = Date()
        try await store.rescan()
        let scanned = Date()
        try await store.rescan()
        let repeatScan = Date()
        let materials = try await store.records()
        let pdfStart = Date()
        let changed = try index.update(materials,store:store)
        let pdfEnd = Date()
        let found = try index.search("monograph 319")
        XCTAssertTrue(found.contains { $0.page == 319 })
        XCTAssertEqual(changed.parsedPDFs,21)
        let pdf = try XCTUnwrap(PDFDocument(url:source))
        let p = try XCTUnwrap(pdf.page(at:318))
        _ = p.thumbnail(of:CGSize(width:350,height:500),for:.cropBox)
        let rendered = Date()
        var usage = rusage()
        getrusage(RUSAGE_SELF,&usage)
        rows.append(["finderPDFs":21,"bookPages":320,"firstScanAndExtractionSeconds":scanned.timeIntervalSince(start),"unchangedScanSeconds":repeatScan.timeIntervalSince(scanned),"pageIndexSeconds":pdfEnd.timeIntervalSince(pdfStart),"bookQueryAndPageRenderSeconds":rendered.timeIntervalSince(pdfEnd),"peakTestHostMiB":Double(usage.ru_maxrss)/1048576])
        try JSONSerialization.data(withJSONObject:rows,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:output),options:.atomic)
    }
}

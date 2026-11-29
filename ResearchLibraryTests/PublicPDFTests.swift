import XCTest
@testable import ResearchLibrary

extension LibraryTests {
    func testArxivStampBylineAndLectureEvidence() throws {
        try fixture([["arXiv:1605.00433v1 [hep-ph] 2 May 2016", "Flavour Physics and CP Violation",
                      "Y. Nir", "Department of Particle Physics and Astrophysics", "Weizmann Institute of Science, Israel",
                      "Abstract", "A test abstract.", "1 What is flavor?", "As discussed in these lectures."]])
        let m = try PDFExtraction.inspect(source).metadata
        XCTAssertEqual(m[.title], "Flavour Physics and CP Violation")
        XCTAssertEqual(m.authors, ["Y. Nir"])
        XCTAssertEqual(m[.arxivSubmitted], "2 May 2016")
        XCTAssertEqual(m[.arxiv], "1605.00433v1")
        XCTAssertEqual(m[.abstract], "A test abstract.")
        XCTAssertEqual(m.kind, .lecture)
        XCTAssertTrue(m[.year].isEmpty)
        XCTAssertTrue(m[.doi].isEmpty)
        XCTAssertEqual(m.origins["authors"], .layout)
        XCTAssertTrue(m[.affiliation].contains("Weizmann"))
        XCTAssertEqual(m.origins["website"], .identifierLink)
    }

    func testLabelledPublicationDateAndRevisionOnNoteHeader() throws {
        try fixture([["Title: Conference contribution", "Published: 22 May 2015",
                      "arXiv:1605.00433v1 [hep-ph] 2 May 2016", "Publication DOI: 10.1234/example"]])
        var m = try PDFExtraction.inspect(source).metadata
        XCTAssertEqual(m[.year], "2015")
        XCTAssertEqual(m[.publicationDate], "22 May 2015")
        XCTAssertEqual(m[.arxivSubmitted], "2 May 2016")
        XCTAssertEqual(m[.doi], "10.1234/example")
        try fixture([["LHCb-INT-2024-045-v2.1", "Title: Synthetic internal note"]])
        m = try PDFExtraction.inspect(source).metadata
        XCTAssertEqual(m[.noteID], "LHCb-INT-2024-045")
        XCTAssertEqual(m[.revisionLabel], "v2.1")
        XCTAssertEqual(m.kind, .analysis)
    }

    func testTypeMappingPreservesLegacyAndCustomValues() {
        var m = Metadata()
        XCTAssertEqual(m.kind, .unclassified)
        for type in MaterialType.allCases {
            m[.type] = type.rawValue
            XCTAssertEqual(m.typeName, type.rawValue)
            XCTAssertEqual(m.category, type.category)
        }
        m[.type] = "Conference paper"
        XCTAssertEqual(m.kind, .proceedings)
        XCTAssertEqual(m[.type], "Conference paper")
        m[.type] = "Detector specification"
        XCTAssertEqual(m.typeName, "Detector specification")
        XCTAssertTrue(MaterialType.book.specificFields.contains(.isbn))
        XCTAssertTrue(MaterialType.thesis.specificFields.contains(.degree))
        XCTAssertFalse(MaterialType.analysis.specificFields.contains(.journal))
    }

    @MainActor func testPublicPDFImportMeasurements() async throws {
        guard let path = ProcessInfo.processInfo.environment["RESEARCHLIBRARY_PUBLIC_FIXTURES"] else {
            throw XCTSkip("Set TEST_RUNNER_RESEARCHLIBRARY_PUBLIC_FIXTURES to a directory containing the three public fixtures listed in the report.")
        }
        let store = try LibraryStore(root: root)
        var ticks = [Date()]
        let heartbeat = Task { while !Task.isCancelled { try await Task.sleep(for: .milliseconds(10)); ticks.append(Date()) } }
        defer { heartbeat.cancel() }
        for name in ["nir", "atlas", "planck"] {
            let url = URL(fileURLWithPath: path).appendingPathComponent("rl03-" + name + ".pdf")
            let start = Date()
            let draft = try await store.prepare(url)
            let m = draft.extraction.metadata
            _ = try await store.insert(m, reading: .unread, draft: draft, confirmed: false)
            print("RL-PUBLIC \(name) pages=\(draft.extraction.pageCount) bytes=\(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) ms=\(Int(Date().timeIntervalSince(start)*1000)) title=\(m[.title]) authors=\(m.authors) collab=\(m[.collaboration]) type=\(m.typeName) arxiv=\(m[.arxiv]) date=\(m[.arxivSubmitted]) doi=\(m[.doi]) abstractChars=\(m[.abstract].count)")
            if name == "nir" {
                XCTAssertEqual(m[.title], "Flavour Physics and CP Violation")
                XCTAssertEqual(m.authors, ["Y. Nir"])
                XCTAssertEqual(m[.arxiv], "1605.00433v1")
                XCTAssertEqual(m[.arxivSubmitted], "2 May 2016")
                XCTAssertEqual(m.kind, .lecture)
                XCTAssertTrue(m[.year].isEmpty)
                XCTAssertGreaterThan(m[.abstract].count, 700)
            } else if name == "atlas" {
                XCTAssertTrue(m[.title].hasPrefix("Observation of a New Particle"))
                XCTAssertTrue(m[.title].hasSuffix("Detector at the LHC"))
                XCTAssertEqual(m[.collaboration], "ATLAS Collaboration")
                XCTAssertTrue(m[.abstract].contains("background"))
            } else {
                XCTAssertEqual(m[.arxiv], "1807.06209v4")
                XCTAssertEqual(m[.collaboration], "Planck Collaboration")
                XCTAssertTrue(m[.contributorText].contains("N. Aghanim"))
                XCTAssertTrue(m[.contributorText].contains("A. Zonca"))
                XCTAssertFalse(m[.contributorText].contains("ABSTRACT"))
            }
        }
        ticks.append(Date())
        print("RL-PUBLIC heartbeatTicks=\(ticks.count - 1) maxGapMS=\(zip(ticks.dropFirst(), ticks).map { $0.timeIntervalSince($1) * 1000 }.max() ?? 0)")
    }
}

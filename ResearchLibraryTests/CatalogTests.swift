import XCTest
@testable import ResearchLibrary

private final class CatalogTransport: URLProtocol {
    static var handler: ((URL) throws -> (Int, String))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let url = try XCTUnwrap(request.url)
            let (code, body) = try XCTUnwrap(Self.handler)(url)
            let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

final class CatalogTests: XCTestCase {
    private var publicRecord: Metadata {
        var m = Metadata()
        m[.type] = "Journal article"
        m[.title] = "User confirmed wording"
        m[.doi] = "10.5555/example"
        return m
    }
    private func catalog(_ handler: @escaping (URL) throws -> (Int, String)) -> PublicCatalog {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogTransport.self]
        CatalogTransport.handler = handler
        return PublicCatalog(session: URLSession(configuration: config))
    }
    override func tearDown() { CatalogTransport.handler = nil }

    func testPrivateUnverifiedAndInvalidIdentifiersAreIneligible() {
        var m = publicRecord
        m[.noteID] = "internal"
        XCTAssertNil(PublicIdentifier(m))
        m[.noteID] = ""
        m[.type] = "Analysis note"
        XCTAssertNil(PublicIdentifier(m))
        m = publicRecord
        m.pendingFields = ["doi"]
        XCTAssertNil(PublicIdentifier(m))
        m.pendingFields = []
        for value in ["internal title", "10.1234/a?title=secret", "10.1234/../other", "10.1234/foo#text"] {
            m[.doi] = value
            XCTAssertNil(PublicIdentifier(m))
        }
    }

    func testCrossrefFallbackAndConflictSelection() async throws {
        var local = publicRecord
        local[.citationKey] = "my-key"
        let service = catalog { url in
            XCTAssertFalse(url.absoluteString.contains("confirmed"))
            if url.host == "inspirehep.net" { return (404, "") }
            XCTAssertEqual(url.host, "api.crossref.org")
            if url.path.contains("/transform/") { return (200, "@article{provider,title={Source}}") }
            return (200, #"{"message":{"DOI":"10.5555/example","title":["Source"],"author":[{"given":"A.","family":"Author"}],"published":{"date-parts":[[2022]]}}}"#)
        }
        let proposal = try await service.fetch(XCTUnwrap(PublicIdentifier(local)))
        XCTAssertEqual(proposal.origin, .crossrefCatalog)
        let defaults = proposal.defaults(for: local)
        XCTAssertFalse(defaults.contains("title"))
        XCTAssertFalse(defaults.contains("bibtex"))
        let merged = proposal.apply(defaults, to: local)
        XCTAssertEqual(merged[.title], local[.title])
        XCTAssertEqual(merged[.citationKey], "my-key")
        XCTAssertEqual(merged.origins["authors"], .crossrefCatalog)
        let explicit = proposal.apply(["title", "bibtex"], to: local)
        XCTAssertEqual(explicit[.title], "Source")
        XCTAssertEqual(explicit[.citationKey], "provider")
    }

    func testUnavailableAmbiguousMalformedMismatchedAndTimedOut() async throws {
        let id = try XCTUnwrap(PublicIdentifier(publicRecord))
        for (code, body) in [(404, ""), (503, ""), (200, "{"), (200, #"{"hits":{"total":2}}"#),
                             (200, #"{"metadata":{"dois":[{"value":"10.1234/wrong"}]}}"#)] {
            do { _ = try await catalog { _ in (code, body) }.fetch(id); XCTFail("Expected an error") } catch {}
        }
        do { _ = try await catalog { _ in throw URLError(.timedOut) }.fetch(id); XCTFail("Expected timeout") }
        catch { XCTAssertEqual((error as NSError).code, URLError.timedOut.rawValue) }
    }

    func testLivePublicBenchmarkAndStoredProvenance() async throws {
        guard ProcessInfo.processInfo.environment["RESEARCHLIBRARY_VERIFY_PUBLIC_CATALOG"] == "1" else {
            throw XCTSkip("Live public catalog verification is opt-in.")
        }
        var m = Metadata()
        m[.type] = "Lecture note"
        m[.arxiv] = "1605.00433v1"
        m.authors = ["Y. Nir"]
        let proposal = try await PublicCatalog().fetch(XCTUnwrap(PublicIdentifier(m)))
        XCTAssertEqual(proposal.metadata[.doi], "10.5170/CERN-2015-001.123")
        XCTAssertTrue(proposal.metadata[.publicationReference].contains("CERN-2015-001"))
        XCTAssertEqual(proposal.metadata[.year], "2015")
        XCTAssertEqual(proposal.metadata[.pages], "123–156")
        XCTAssertEqual(try BibTeX.key(in: proposal.metadata[.bibtex]), proposal.metadata[.citationKey])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LibraryStore(root: root)
        _ = try await store.insert(m, reading: .unread)
        let rows = try await store.records()
        let before = try XCTUnwrap(rows.first)
        try await store.applyCatalog(proposal, selected: proposal.defaults(for: m), to: before)
        let after = try await store.records()[0].metadata
        XCTAssertEqual(after.authors, ["Y. Nir"])
        XCTAssertEqual(after[.arxiv], "1605.00433v1")
        XCTAssertEqual(after.origins["doi"], .inspireCatalog)
        XCTAssertEqual(after[.type], "Lecture note")
        print("RL-INSPIRE title=\(after[.title]) reference=\(after[.publicationReference]) date=\(after[.publicationDate]) doi=\(after[.doi]) key=\(after[.citationKey])")
    }
}

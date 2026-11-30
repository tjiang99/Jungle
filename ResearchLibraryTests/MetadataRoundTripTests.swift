import XCTest
@testable import ResearchLibrary

extension LibraryTests {
    func testUpdatingRecordPreservesUnknownMetadataProvenanceAndAuthorOrder() async throws {
        let store = try LibraryStore(root: root)
        let db = try SQLite(at: root.appendingPathComponent("library.sqlite"), create: false)
        let authors = ["Zulu, Ana", "Aardvark, Bruno", "中村 葵", "Zulu, Ana"]
        var original = Metadata()
        original[.title] = "Synthetic bibliography"
        original.authors = authors
        original.publicLookupAllowed = false
        let id = try await store.insert(original, reading: .reading)

        func readJSON() throws -> [String: Any] {
            let rows = try db.rows("SELECT metadata_json FROM materials WHERE id=?", [id.uuidString]) { $0.text(0) }
            let json = try XCTUnwrap(rows.first ?? nil)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        }

        // Emulate a catalog written by a version that knows these additional fields.
        let evidence: [String: Any] = ["names": ["A", "B"], "weight": 17, "mixed": [true, NSNull()]]
        var raw = try readJSON()
        var fields = try XCTUnwrap(raw["fields"] as? [String: String])
        fields["custom-field"] = "Source transcription"
        raw["fields"] = fields
        var origins = try XCTUnwrap(raw["origins"] as? [String: String])
        origins["custom-field"] = "Future source"
        raw["origins"] = origins
        raw["preciseOrigins"] = ["custom-field": "Future evidence", "title": "Future manual annotation"]
        raw["futureEvidence"] = evidence
        raw["futureEmpty"] = NSNull()
        let bytes = try JSONSerialization.data(withJSONObject: raw)
        try db.execute("UPDATE materials SET metadata_json=? WHERE id=?", [String(decoding: bytes, as: UTF8.self), id.uuidString])

        let initialRows = try await store.records()
        let record = try XCTUnwrap(initialRows.first)
        XCTAssertEqual(record.metadata.origins["title"], .manual)
        XCTAssertNil(record.metadata.origins["custom-field"])
        var edited = record.metadata
        edited[.year] = "2024"
        edited.publicLookupAllowed = nil
        try await store.update(record, metadata: edited, reading: .finished)

        let reopened = try LibraryStore(root: root, allowCreate: false)
        let savedRows = try await reopened.records()
        let saved = try XCTUnwrap(savedRows.first)
        XCTAssertEqual(saved.metadata.authors, authors)
        XCTAssertEqual(saved.metadata.fields["custom-field"], "Source transcription")
        XCTAssertEqual(saved.metadata[.year], "2024")
        XCTAssertNil(saved.metadata.publicLookupAllowed)
        let persisted = try readJSON()
        XCTAssertTrue((persisted["futureEvidence"] as? NSDictionary)?.isEqual(to: evidence) == true)
        XCTAssertTrue(persisted["futureEmpty"] is NSNull)
        XCTAssertEqual((persisted["origins"] as? [String: String])?["custom-field"], "Future source")
        XCTAssertEqual(persisted["preciseOrigins"] as? [String: String], raw["preciseOrigins"] as? [String: String])

        var retitled = saved.metadata
        retitled[.title] = "Corrected by the user"
        try await reopened.update(saved, metadata: retitled, reading: .finished)
        let corrected = try readJSON()
        XCTAssertEqual((corrected["origins"] as? [String: String])?["title"], Origin.manual.rawValue)
        XCTAssertEqual(corrected["preciseOrigins"] as? [String: String], ["custom-field": "Future evidence"])
    }
}

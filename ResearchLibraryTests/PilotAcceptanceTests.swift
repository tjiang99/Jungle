import Foundation
import CryptoKit
import XCTest
@testable import ResearchLibrary

final class PilotAcceptanceTests: XCTestCase {
    func testAuthorizedDisposablePilot() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let source = env["RL_PILOT_SNAPSHOT"], let output = env["RL_PILOT_OUTPUT"], let manifest = env["RL_PILOT_FINDER_HASHES"] else {
            throw XCTSkip("A local opt-in pilot snapshot, Finder root and new output folder are required.")
        }
        let fm = FileManager.default
        let folder = URL(fileURLWithPath:output, isDirectory:true).standardizedFileURL
        let snapshot = URL(fileURLWithPath:source, isDirectory:true).standardizedFileURL
        let evidence = URL(fileURLWithPath:manifest).standardizedFileURL
        guard !fm.fileExists(atPath:folder.path), !ImportFiles.within(folder,snapshot) else { throw LibraryError.message("Use a new diagnostics folder outside the originals.") }
        try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let b = try LibraryBackup.describe(snapshot)
        XCTAssertEqual(b.count,18)
        let dest = try LibraryBackup.restore(b, into:folder.appendingPathComponent("Copies"))
        let working = try LibraryStore(root:dest,allowCreate:false,expectedID:b.catalog)
        let before = try await working.records()
        let hashes = try JSONDecoder().decode(Set<String>.self, from:Data(contentsOf:evidence))
        XCTAssertEqual(hashes.count,18)
        XCTAssertEqual(before.count,18)
        XCTAssertTrue(before.allSatisfy { $0.hash.map(hashes.contains) == true })
        var results = try await working.identify(before,apply:true, inspectVault:false)
        if let notesPath = env["RL_PILOT_NOTE_HASHES"] {
            let notes = try JSONDecoder().decode(Set<String>.self,from:Data(contentsOf:URL(fileURLWithPath:notesPath)))
            let byID = Dictionary(uniqueKeysWithValues:before.map { ($0.id,$0) })
            for i in results.indices {
                guard let item = byID[results[i].uuid], let relative = results[i].obsidianAssociation,
                      !item.metadata[.vault].isEmpty else { continue }
                let path = URL(fileURLWithPath:item.metadata[.vault]).appendingPathComponent(relative).standardizedFileURL.path
                let digest = SHA256.hash(data:Data(path.precomposedStringWithCanonicalMapping.utf8)).map { String(format:"%02x",$0) }.joined()
                results[i].associatedNoteExists = notes.contains(digest)
            }
        }
        XCTAssertEqual(results.count,18)
        let reopened = try LibraryStore(root:dest,allowCreate:false,expectedID:b.catalog)
        let after = try await reopened.records()
        let index = Dictionary(uniqueKeysWithValues:after.map { ($0.id,$0) })
        XCTAssertEqual(Set(before.map(\.id)),Set(index.keys))
        for row in before {
            let next = try XCTUnwrap(index[row.id])
            XCTAssertTrue(row.reading == next.reading && row.pdfPath == next.pdfPath && row.hash == next.hash)
            XCTAssertTrue(row.metadata.tags == next.metadata.tags && row.metadata.collections == next.metadata.collections)
            for f in [Field.bibtex,.citationKey,.summary,.abstract,.notePath,.vault] { XCTAssertTrue(row.metadata[f] == next.metadata[f]) }
            XCTAssertEqual(row.location, next.location)
            XCTAssertEqual(row.originalName, next.originalName)
            XCTAssertEqual(row.metadata.publicLookupAllowed, next.metadata.publicLookupAllowed)
            for field in Field.allCases where row.metadata.origins[field.rawValue] == .manual {
                XCTAssertEqual(row.metadata[field], next.metadata[field])
            }
            if row.metadata.pendingFields?.contains("title") != true, !row.metadata[.title].isEmpty {
                XCTAssertEqual(row.metadata[.title], next.metadata[.title])
            }
            if row.metadata.origins["authors"] == .manual { XCTAssertEqual(row.metadata.authors, next.metadata.authors) }
            let pdf = try XCTUnwrap(reopened.pdfURL(for:next)); XCTAssertTrue(try PDFExtraction.hash(pdf) == next.hash)
            if next.metadata.workflow == .analysis { XCTAssertFalse(Scope.unreviewed.includes(next)) }
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        let report = folder.appendingPathComponent("Pilot identification.json")
        try encoder.encode(results).write(to:report,options:.atomic)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:report.path)
        let summary: [String:Int] = ["records":after.count, "knownHashes":before.count,
            "analysisBefore":before.filter{$0.metadata.workflow == .analysis}.count,
            "analysisAfter":after.filter{$0.metadata.workflow == .analysis}.count,
            "restricted":after.filter{PublicIdentifier.isInternalMetadata($0.metadata)}.count,
            "titleChanges":results.filter{$0.appliedFields.contains("title")}.count,
            "titlesToCheck":results.filter{$0.remainingActions.contains(where:{$0.localizedCaseInsensitiveContains("title")})}.count,
            "citationDecisions":after.filter(\.needsCitationDecision).count,
            "recordedNoteLinks":results.filter { $0.obsidianAssociation != nil }.count,
            "linkedNotesPresent":results.filter { $0.associatedNoteExists == true }.count]
        try encoder.encode(summary).write(to:folder.appendingPathComponent("aggregate.json"),options:.atomic)
    }
}

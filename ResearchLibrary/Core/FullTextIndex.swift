import Foundation
import CryptoKit
import PDFKit

struct TextHit: Identifiable, Equatable {
    let document: UUID
    let page: Int  // One-based. Zero is catalog metadata.
    let snippet: String
    var id: String { document.uuidString + "/" + String(page) }
}

struct IndexCoverage: Equatable {
    var indexed = 0
    var parsedPDFs = 0
    var unavailableIDs: Set<UUID> = []
    var unreadable: Int { unavailableIDs.count }
    var imageOnly = 0
}

/// Rebuildable local cache. A copied catalog gets an independent index even when it retains its UUID.
struct FullTextIndex: Equatable {
    let file: URL
    init(catalog: String, root: URL, cache: URL = LibraryBackup.support.appendingPathComponent("Search")) {
        let identity = catalog + "\n" + root.resolvingSymlinksInPath().standardizedFileURL.path
        let key = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        file = cache.appendingPathComponent(key).appendingPathComponent("pages.sqlite")
    }

    private func writer() throws -> SQLite {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let db = try SQLite(at: file, create: true)
        try db.execute("PRAGMA journal_mode=WAL")
        try db.execute("PRAGMA secure_delete=ON")
        try db.transaction {
            try db.execute("CREATE TABLE IF NOT EXISTS documents(id TEXT PRIMARY KEY, meta TEXT, stamp TEXT, coverage TEXT)")
            try db.execute("CREATE TABLE IF NOT EXISTS parts(id INTEGER PRIMARY KEY, doc TEXT NOT NULL, page INTEGER NOT NULL, body TEXT NOT NULL, UNIQUE(doc,page))")
            try db.execute("CREATE VIRTUAL TABLE IF NOT EXISTS words USING fts5(body, content='parts', content_rowid='id', tokenize='unicode61 remove_diacritics 2')")
            try db.execute("CREATE TRIGGER IF NOT EXISTS add_part AFTER INSERT ON parts BEGIN INSERT INTO words(rowid,body) VALUES(new.id,new.body); END")
            try db.execute("CREATE TRIGGER IF NOT EXISTS drop_part AFTER DELETE ON parts BEGIN INSERT INTO words(words,rowid,body) VALUES('delete',old.id,old.body); END")
        }
        return db
    }

    func update(_ items: [Material], store: LibraryStore) throws -> IndexCoverage {
        try Task.checkCancellation()
        let db = try writer()
        try Task.checkCancellation()
        var previous = Dictionary(uniqueKeysWithValues: try db.rows("SELECT id,meta,stamp,coverage FROM documents") {
            ($0.text(0) ?? "", ($0.text(1), $0.text(2), $0.text(3)))
        })
        let active = items.filter { !$0.deleted }
        let ids = Set(active.map { $0.id.uuidString })
        try db.transaction {
            try Task.checkCancellation()
            for id in previous.keys where !ids.contains(id) {
                try db.execute("DELETE FROM parts WHERE doc=?", [id])
                try db.execute("DELETE FROM documents WHERE id=?", [id])
            }
        }
        var result = IndexCoverage()
        for item in active {
            try Task.checkCancellation()
            let id = item.id.uuidString
            let old = previous.removeValue(forKey: id)
            let m = item.metadata
            let fields = [Field.sourceTitle,.abstract,.summary,.doi,.arxiv,.isbn,.reportNumber,.noteID,.inspire,.year,.citationKey,.collaboration,.journal,.institution,.revisionLabel]
            let searchableParts = [
                ScientificText.searchableText(item.displayTitle),
                ScientificText.searchableText(m[.sourceTitle]),
                ScientificText.searchableText(m[.abstract])
            ].filter { !$0.isEmpty }
            let body = ([item.displayTitle] + searchableParts + m.authors + m.tags + m.collections + fields.map { m[$0] }).joined(separator: "\n")
            let meta = SHA256.hash(data: Data(body.utf8)).map { String(format:"%02x",$0) }.joined()
            let detached = item.location?.inRegisteredFolder == false
            let url = detached ? nil : store.pdfURL(for: item)
            let info = url.flatMap { try? PhysicalPath.info($0) }
            let stamp = detached ? (old?.1 ?? "") : (info.map { [$0.id, $0.stamp, item.location?.hash ?? item.hash ?? ""].joined(separator:"/") } ?? "")
            var coverage = old?.2 ?? "metadata"
            let refreshPages = !detached && (old?.1 != stamp || coverage == "unreadable")
            if old?.0 != meta || refreshPages {
                try db.transaction {
                    try Task.checkCancellation()
                    if old?.0 != meta {
                        try db.execute("DELETE FROM parts WHERE doc=? AND page=0",[id])
                        try db.execute("INSERT INTO parts(doc,page,body) VALUES(?,0,?)",[id,body])
                    }
                    if refreshPages {
                        try db.execute("DELETE FROM parts WHERE doc=? AND page>0",[id])
                        coverage = item.location == nil && item.pdfPath == nil ? "metadata" : "missing"
                        if info != nil, let url {
                            coverage = "unreadable"
                            if let pdf = PDFDocument(url:url), !pdf.isLocked, pdf.pageCount > 0 {
                                result.parsedPDFs += 1
                                coverage = "image"
                                for index in 0..<pdf.pageCount {
                                    try Task.checkCancellation()
                                    try autoreleasepool {
                                        guard let text = pdf.page(at:index)?.string, !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
                                        try db.execute("INSERT INTO parts(doc,page,body) VALUES(?,?,?)",[id,String(index+1),text])
                                        coverage = "text"
                                    }
                                }
                                guard let end = try? PhysicalPath.info(url), end.id == info?.id, end.stamp == info?.stamp else { throw LibraryError.message("A PDF changed during indexing. Rescan to retry.") }
                            }
                        }
                    }
                    try db.execute("INSERT OR REPLACE INTO documents VALUES(?,?,?,?)",[id,meta,stamp,coverage])
                }
            }
            result.indexed += 1
            if coverage == "image" { result.imageOnly += 1 }
            if coverage == "unreadable" || coverage == "missing" { result.unavailableIDs.insert(item.id) }
        }
        return result
    }

    func recognizePage(_ pageNumber: Int, item: Material, store: LibraryStore) throws {
        guard pageNumber > 0, let url = store.pdfURL(for:item), let pdf = PDFDocument(url:url),
              let page = pdf.page(at:pageNumber-1) else { throw LibraryError.message("Reconnect the PDF and try again.") }
        let info = try PhysicalPath.info(url)
        let stamp = [info.id,info.stamp,item.location?.hash ?? item.hash ?? ""].joined(separator:"/")
        let db = try writer()
        let id = item.id.uuidString
        let text = try SelectedTitle.recognize(page,bounds:page.bounds(for:.cropBox))
        try db.transaction {
            guard try db.rows("SELECT stamp FROM documents WHERE id=?",[id],map:{ $0.text(0) }) == [stamp],
                  try PhysicalPath.info(url) == info else { throw LibraryError.message("Rescan the library before indexing this page.") }
            let existing = try db.rows("SELECT 1 FROM parts WHERE doc=? AND page=?",[id,String(pageNumber)]) { _ in true }
            if existing.isEmpty {
                try db.execute("INSERT INTO parts(doc,page,body) VALUES(?,?,?)",[id,String(pageNumber),text])
                try db.execute("UPDATE documents SET coverage='text' WHERE id=?",[id])
            }
        }
    }

    func search(_ text: String, document: UUID? = nil, limit: Int = 120) throws -> [TextHit] {
        let terms = text.split { !$0.isLetter && !$0.isNumber }.prefix(24)
        guard !terms.isEmpty, FileManager.default.fileExists(atPath:file.path) else { return [] }
        let expression = terms.map { "\"" + $0 + "\"*" }.joined(separator:" AND ")
        let db = try SQLite(at:file,create:false,readOnly:true)
        let whereDocument = document == nil ? "" : " AND p.doc=?"
        let sql = "SELECT p.doc,p.page,snippet(words,0,'','',' … ',18) FROM words JOIN parts p ON p.id=words.rowid WHERE words MATCH ?" + whereDocument + " ORDER BY bm25(words),p.doc,p.page LIMIT ?"
        var values = [expression]
        if let document { values.append(document.uuidString) }
        values.append(String(max(1,min(500,limit))))
        return try db.rows(sql,values) { row in
            guard let id = UUID(uuidString:row.text(0) ?? ""), let page = Int(row.text(1) ?? "") else {
                throw LibraryError.message("Invalid search index entry.")
            }
            return TextHit(document:id,page:page,snippet:(row.text(2) ?? "").split(whereSeparator:\.isWhitespace).joined(separator:" "))
        }
    }
}

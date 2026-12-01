import Foundation
import CryptoKit
import Darwin

struct Discovery {
    var files: [URL] = []
    var directories: [URL] = []
    var unreadable: [URL] = []
    var collections: [URL: String] = [:]
    var skippedLinks = 0
}

enum ImportFiles {
    static func within(_ url: URL, _ folder: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let root = folder.standardizedFileURL.path
        return path == root || path.hasPrefix(root + "/")
    }

    static func isIndexArtifact(_ url: URL, under root: URL) -> Bool {
        var dir = url
        while within(dir, root) {
            if dir.lastPathComponent.hasPrefix(".") || (try? dir.resourceValues(forKeys: [.isPackageKey]).isPackage) == true
                || ["library.sqlite", ".obsidian"].contains(where: { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }) { return true }
            if dir.path == root.path { break }
            dir.deleteLastPathComponent()
        }
        return false
    }

    static func discover(_ inputs: [URL], library: URL, indexRoot: URL? = nil, excluding excluded: Set<URL> = []) throws -> Discovery {
        var result = Discovery()
        var visited = Set<String>()
        let included = inputs.filter { url in !excluded.contains { within(url, $0) } }
        let folders = included.map(\.standardizedFileURL).filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.path.count < $1.path.count }
        var stack = included
        while let item = stack.popLast() {
            try Task.checkCancellation()
            let url = item.standardizedFileURL
            guard visited.insert(url.path).inserted else { continue }
            if excluded.contains(where: { within(url, $0) }) { continue }
            if let indexRoot, isIndexArtifact(url, under: indexRoot) { continue }
            guard !within(url.resolvingSymlinksInPath(), library) else { continue }
            do {
                let info = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey, .isPackageKey])
                if info.isSymbolicLink == true || url.resolvingSymlinksInPath().standardizedFileURL.path != url.path {
                    result.skippedLinks += 1
                } else if info.isDirectory == true && info.isPackage != true {
                    result.directories.append(url)
                    stack += try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey, .isPackageKey], options: [.skipsHiddenFiles])
                } else if info.isRegularFile == true && url.pathExtension.lowercased() == "pdf" {
                    result.files.append(url)
                    if let folder = folders.first(where: { within(url, $0) }) {
                        let parent = folder.deletingLastPathComponent().pathComponents.count
                        result.collections[url] = url.deletingLastPathComponent().pathComponents.dropFirst(parent).joined(separator: "/")
                    }
                }
            } catch { result.unreadable.append(url) }
        }
        result.files.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return result
    }
}

/// The open descriptor holds the lease through review, publication and SQLite commit.
final class StagedPDF {
    let url: URL
    var retainForRecovery = false
    private let file: FileHandle
    init(in directory: URL) throws {
        url = directory.appendingPathComponent(".incoming-\(UUID()).pdf")
        let fd = Darwin.open(url.path, O_CREAT | O_EXCL | O_RDWR | O_EXLOCK | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }
    deinit { if !retainForRecovery { try? FileManager.default.removeItem(at: url) } }

    func copy(from source: URL) throws -> String {
        let fd = Darwin.open(source.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? input.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { throw LibraryError.message("Choose a regular PDF file.") }
        var digest = SHA256()
        while let chunk = try input.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            try file.write(contentsOf: chunk)
            digest.update(data: chunk)
        }
        try file.synchronize()
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func recover(in directory: URL, db: SQLite) throws {
        try db.transaction {
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            for url in files where url.lastPathComponent.hasPrefix(".incoming-") && url.pathExtension == "pdf" {
                guard UUID(uuidString: String(url.deletingPathExtension().lastPathComponent.dropFirst(10))) != nil else { continue }
                let fd = Darwin.open(url.path, O_RDONLY | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW)
                guard fd >= 0 else { continue } // Another process may still be reviewing this snapshot.
                defer { close(fd) }
                var info = stat()
                guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { continue }
                if info.st_nlink > 1 {
                    let hash = try PDFExtraction.hash(url)
                    let final = directory.appendingPathComponent(hash + ".pdf")
                    var published = stat()
                    if lstat(final.path, &published) == 0, published.st_ino == info.st_ino, published.st_dev == info.st_dev,
                       try db.rows("SELECT id FROM materials WHERE sha256=?", [hash], map: { $0.text(0) }).isEmpty {
                        try FileManager.default.removeItem(at: final)
                    }
                }
                try FileManager.default.removeItem(at: url)
            }
        }
    }
}

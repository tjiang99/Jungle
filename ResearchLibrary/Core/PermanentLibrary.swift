import Foundation

enum LibraryLocation {
    static var standard: URL { LibraryBackup.support.appendingPathComponent("Library",isDirectory:true) }

    static func isTemporary(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().standardizedFileURL
        let roots = [FileManager.default.temporaryDirectory, URL(fileURLWithPath:"/tmp")]
        if roots.contains(where:{ ImportFiles.within(path,$0.resolvingSymlinksInPath().standardizedFileURL) }) { return true }
        let components = path.pathComponents
        return components.starts(with:["/","private","var","folders"]) && components.dropFirst(4).dropFirst(2).first == "T"
    }

    static func prepareStandard(at url: URL = standard) throws {
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
    }
}

extension LibraryStore {
    /// Publish a verified self-contained working copy. Existing destinations are never replaced.
    func savePermanentCopy(in parent: URL = LibraryBackup.support) throws -> URL {
        let fm = FileManager.default
        var target = parent.appendingPathComponent("Library",isDirectory:true)
        if fm.fileExists(atPath:target.path) {
            target = parent.appendingPathComponent("Library " + UUID().uuidString.prefix(8),isDirectory:true)
        }
        guard !ImportFiles.within(target,root), !ImportFiles.within(root,target) else {
            throw LibraryError.message("Choose a destination separate from the current library.")
        }
        try db.withWriter { try LibraryBackup.copy(from:root,db:db,to:target) }
        return target
    }
}

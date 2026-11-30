import Foundation

enum LibraryLocation {
    static var standard: URL { LibraryBackup.support.appendingPathComponent("Library",isDirectory:true) }

    static func isTemporary(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().standardizedFileURL
        let roots = [FileManager.default.temporaryDirectory, URL(fileURLWithPath:"/tmp")]
        if roots.contains(where:{ ImportFiles.within(path,$0.resolvingSymlinksInPath().standardizedFileURL) }) { return true }
        let components = path.pathComponents
        if let library = components.firstIndex(of:"Library"),
           components.indices.contains(library + 4),
           components[library + 1] == "Containers",
           components[library + 3] == "Data", components[library + 4] == "tmp" { return true }
        return components.starts(with:["/","private","var","folders"]) && components.dropFirst(4).dropFirst(2).first == "T"
    }

    /// Historical test builds could write their selected folder into production preferences.
    static func requiresExplicitSelection(_ url: URL) -> Bool {
        if isTemporary(url) { return true }
        let support = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        let experimental = ["ResearchLibrary-Acceptance", "ResearchLibrary-QA",
                            "org.researchlibrary.ResearchLibrary.candidate", "org.researchlibrary.ResearchLibrary.candidate.qa"]
        let path = url.resolvingSymlinksInPath().standardizedFileURL
        return experimental.contains { ImportFiles.within(path,support.appendingPathComponent($0)) }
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

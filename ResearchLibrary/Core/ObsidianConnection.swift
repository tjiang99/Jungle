import Foundation

struct ObsidianConnection: Codable, Equatable {
    var vaultPath: String
    var pdfRootPath: String
    var destination: String
    var templateName: String
    var customTemplate: String
    var vault: URL { URL(fileURLWithPath: vaultPath, isDirectory: true).standardizedFileURL }
    var pdfRoot: URL { URL(fileURLWithPath: pdfRootPath, isDirectory: true).standardizedFileURL }
    var template: String {
        if templateName == "Custom" { return customTemplate }
        let sections = templateName == NoteFiles.analysis ? "\n## Analysis questions\n" : "\n## Research notes\n"
        return "# {{title}}\n\n{{pdf}}\n\n## Abstract\n\n{{abstract}}\n" + sections
    }
    func folder() throws -> URL {
        if destination.isEmpty { return vault }
        let parts = destination.components(separatedBy: "/")
        guard parts.first?.caseInsensitiveCompare(vault.lastPathComponent) != .orderedSame,
              !zip(parts,parts.dropFirst()).contains(where: { $0.caseInsensitiveCompare($1) == .orderedSame }) else {
            throw LibraryError.message("Enter the destination once, relative to the vault root.")
        }
        return try PhysicalPath.child(destination,in:vault)
    }
    func target(_ item: Material?) throws -> URL {
        if let item, item.metadata[.vault] == vault.path, !item.metadata[.notePath].isEmpty {
            return try PhysicalPath.child(item.metadata[.notePath],in:vault)
        }
        let name = item.map { NoteFiles.basename($0.displayTitle) } ?? "Material title"
        return try folder().appendingPathComponent((name.isEmpty ? item?.id.uuidString ?? "Material" : name) + ".md")
    }
    func validate(catalog: URL) throws {
        guard vaultPath.hasPrefix("/"), pdfRootPath.hasPrefix("/") else { throw LibraryError.message("Select the existing vault and Finder PDF folders.") }
        _ = try PhysicalPath.info(vault,directory:true); _ = try PhysicalPath.info(pdfRoot,directory:true)
        try VaultNotes.validateRoot(vault)
        guard (try? PhysicalPath.info(vault.appendingPathComponent(".obsidian"),directory:true)) != nil else {
            throw LibraryError.message("Choose an existing Obsidian vault containing its .obsidian folder.")
        }
        guard !ImportFiles.within(vault,catalog), !ImportFiles.within(catalog,vault), vault != catalog else { throw LibraryError.message("Choose a vault separate from the catalog.") }
        let folder = try folder()
        var current = folder
        while !FileManager.default.fileExists(atPath:current.path), current != vault { current = current.deletingLastPathComponent() }
        _ = try PhysicalPath.info(current,directory:true)
        guard FileManager.default.isWritableFile(atPath:current.path) else { throw LibraryError.message("The note destination is read-only. Choose a writable folder.") }
        guard !template.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw LibraryError.message("Enter a note template.") }
    }
    func originalPDF(_ item: Material, fallback: URL?) throws -> URL? {
        if item.location != nil { return fallback }
        guard let original = item.originalName, let hash = item.hash else { return fallback }
        // Managed imports retain only a filename. Resolve a Finder original only after matching its bytes.
        guard let walker = FileManager.default.enumerator(at:pdfRoot,includingPropertiesForKeys:[.isSymbolicLinkKey],options:[.skipsHiddenFiles,.skipsPackageDescendants]) else { return fallback }
        var matches: [URL] = []
        for case let url as URL in walker {
            try Task.checkCancellation()
            if try url.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink == true { walker.skipDescendants(); continue }
            if url.lastPathComponent == original, (try? PDFExtraction.hash(url)) == hash { matches.append(url) }
        }
        return matches.count == 1 ? matches[0] : fallback
    }
}
extension LibraryStore {
    func obsidianConnection() throws -> ObsidianConnection? {
        guard let raw = try setting("obsidian_connection") else { return nil }
        return try JSONDecoder().decode(ObsidianConnection.self,from:Data(raw.utf8))
    }
    func configure(_ connection: ObsidianConnection) throws {
        try connection.validate(catalog:root)
        try setSetting("obsidian_connection", String(decoding:try JSONEncoder().encode(connection),as:UTF8.self))
    }
    func connectedNote(_ item: Material, existing: URL? = nil) throws {
        guard let config = try obsidianConnection() else { throw LibraryError.message("Choose Connect Obsidian to set the vault and note destination.") }
        try config.validate(catalog:root)
        let target = try existing ?? config.target(item)
        if existing == nil { try FileManager.default.createDirectory(at:try config.folder(),withIntermediateDirectories:true) }
        let pdf = try config.originalPDF(item,fallback:pdfURL(for:item))
        try linkManaged(item,vault:config.vault,target:target,create:existing == nil,template:config.template,pdf:pdf)
    }
}

extension LibraryStore {
    // A Finder folder paired for notes can contain originals of already managed imports.
    // Checking those bytes must never import an additional record or change ownership.
    func checkConnectedFiles() throws -> String {
        let items = try records().filter { !$0.deleted }
        var attached = 0
        let included = items.filter { $0.location?.inRegisteredFolder != false }
        for item in included {
            try Task.checkCancellation()
            if let url = pdfURL(for:item), let hash = item.location?.hash ?? item.hash, (try? PDFExtraction.hash(url)) == hash { attached += 1 }
        }
        var result = "\(items.count) records. \(attached) verified PDF attachments."
        if let config = try obsidianConnection() {
            let excluded = try researchRoots(includeRemoved: true).flatMap { registered in
                registered.removedFolders.map { $0.isEmpty ? registered.url : registered.url.appendingPathComponent($0) }
            }
            let scan = try ImportFiles.discover([config.pdfRoot],library:root, excluding: Set(excluded))
            let hashes = Set(included.compactMap { $0.location?.hash ?? $0.hash })
            var matched = Set<String>(), unreadable = scan.unreadable.count
            for file in scan.files {
                try Task.checkCancellation()
                do { let hash = try PDFExtraction.hash(file); if hashes.contains(hash) { matched.insert(hash) } }
                catch { unreadable += 1 }
            }
            result += " \(matched.count) matching Finder originals. \(unreadable) unreadable paths."
            let inventory = try NoteFiles.inventory(config.vault)
            var linked = 0, unresolved = 0
            for item in included where item.metadata[.vault] == config.vault.path && !item.metadata[.notePath].isEmpty {
                let owners = inventory.filter { $0.id == item.id }
                if owners.count == 1 {
                    let relative = owners[0].relative
                    if relative != item.metadata[.notePath] {
                        try saveNoteLink(item,path:relative,mapping:.init(vault:config.vault,directory:config.destination,automatic:false))
                    }
                    linked += 1
                } else { unresolved += 1 }
            }
            result += " \(linked) UUID-linked notes. \(unresolved) note links to review."
        }
        return result
    }
}

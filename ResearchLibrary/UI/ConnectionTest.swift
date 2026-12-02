import AppKit

extension Workspace {
    func testNoteConnection() async -> String {
        guard let store else { return "Open a library first." }
        let workspace = NSWorkspace.shared
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        var lines = ["Jungle (Research Library) " + version + " · " + bundle.bundlePath,
                     "Database · " + store.root.appendingPathComponent("library.sqlite").path]
        if LibraryLocation.requiresExplicitSelection(store.root) {
            lines.append("Temporary library. Quit the app and copy the entire catalog folder to a durable location before repairing it.")
        }
        for scheme in ["obsidian"] + NoteFiles.declaredLinkSchemes {
            let url = URL(string: scheme + "://open")!
            let handler = workspace.urlForApplication(toOpen: url)
            lines.append(scheme + " handler · " + (handler?.path ?? "Missing. Open the installed app once and retry."))
            if NoteFiles.declaredLinkSchemes.contains(scheme) {
                let copies = workspace.urlsForApplications(toOpen: url)
                if copies.count > 1 { lines.append("Registered \(scheme) copies · " + copies.map(\.path).joined(separator: ", ")) }
                if handler?.standardizedFileURL.path != bundle.bundleURL.standardizedFileURL.path {
                    lines.append("The \(scheme) return link targets another app. Open the desired release and choose Use This App for Return Links.")
                }
            }
        }
        let managedVault = vaultURL
        var legacy: [String: URL] = [:]
        for item in records where item.location == nil && !item.metadata[.vault].isEmpty {
            let id = item.metadata[.vault]
            if let path = id.hasPrefix("/") ? id : preferences.string(forKey: "linkedVault." + id) { legacy[id] = URL(fileURLWithPath: path) }
        }
        do { lines += try await store.noteDiagnostics(managedVault: managedVault, legacy: legacy) }
        catch { lines.append("Connection test failed · " + error.localizedDescription) }
        return lines.joined(separator: "\n")
    }
}
extension LibraryStore {
    func noteDiagnostics(managedVault: URL?, legacy: [String: URL]) throws -> [String] {
        let fm = FileManager.default
        let items = try records().filter { !$0.deleted }
        let managed = items.filter { $0.location == nil && $0.pdfPath != nil }.count
        let indexed = items.filter { $0.location != nil }.count
        let maps = try mappings()
        var lines = ["Storage · \(managed) managed PDFs, \(indexed) indexed PDFs, \(maps.count) note mappings",
                     "PDFs accessible · \(items.filter { pdfURL(for: $0).map { fm.isReadableFile(atPath: $0.path) } == true }.count) of \(items.count)",
                     "Required fields awaiting review · \(items.filter { !$0.reviewReasons.isEmpty }.count) records"]
        let vaults = Set(maps.values.map(\.vault) + Array(legacy.values) + [managedVault].compactMap { $0 })
        if managed > 0 && managedVault == nil { lines.append("Managed notes · use Select Obsidian Vault, then select a record and choose Link Existing Note or Create Note from Template.") }
        for root in try researchRoots() where !root.isIndividual && maps[root.id] == nil { lines.append("Unmapped Finder directory · " + root.url.path + ". Use Configure Notes Folder.") }
        var registry: Set<String>?
        let settings = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/obsidian/obsidian.json")
        if let data = try? Data(contentsOf: settings), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let known = json["vaults"] as? [String: [String: Any]] {
                registry = Set(known.values.compactMap { $0["path"] as? String })
            }
            if (json["openSchemes"] as? [String: Bool])?[NoteFiles.linkScheme] != true {
                lines.append("Obsidian may ask before opening the first Jungle return link. Choose Open Link for the expected record in its external-link dialog.")
            }
        }
        var inventories: [String: [NoteFiles.Entry]] = [:]
        for vault in vaults.sorted(by: { $0.path < $1.path }) {
            lines.append("Vault · " + vault.path)
            try VaultNotes.validateRoot(vault)
            if !fm.fileExists(atPath: vault.appendingPathComponent(".obsidian").path) { lines.append("Vault configuration missing. Open this folder as a vault in Obsidian or select its actual root.") }
            if let registry, !registry.contains(vault.path) { lines.append("Vault unregistered in the default Obsidian profile. Open the folder as a vault before testing navigation.") }
            lines.append("Filesystem access · read \(fm.isReadableFile(atPath: vault.path)), write \(fm.isWritableFile(atPath: vault.path))")
            let entries = try NoteFiles.inventory(vault)
            inventories[vault.path] = entries
            let duplicates = Dictionary(grouping: entries.compactMap(\.id), by: { $0 }).values.filter { $0.count > 1 }.count
            let sameNames = Dictionary(grouping: entries, by: { ($0.relative as NSString).lastPathComponent.lowercased() }).values.filter { $0.count > 1 }.count
            lines.append("Markdown · \(entries.count) files, \(duplicates) duplicate identities, \(sameNames) repeated basenames")
        }
        for map in maps.values {
            lines.append("Vault-relative mirror · " + (map.directory.isEmpty ? "." : map.directory))
            for name in [NoteFiles.research, NoteFiles.analysis] {
                if !fm.isReadableFile(atPath: map.folder.appendingPathComponent("Templates/" + name + ".md").path) {
                    lines.append("Missing template · " + name + ". Configure this mapping again to install missing templates.")
                }
            }
        }
        let linked = items.filter { !$0.metadata[.notePath].isEmpty }
        let reachable = linked.filter { item in
            guard let vault = item.location.flatMap({ maps[$0.rootID]?.vault }) ?? legacy[item.metadata[.vault]] else { return false }
            guard let entries = inventories[vault.path] else { return false }
            let owners = entries.filter { $0.id == item.id }
            return owners.count == 1 || (owners.isEmpty && entries.contains { $0.relative == item.metadata[.notePath] && $0.id == nil })
        }.count
        lines.append("Linked notes resolvable · \(reachable) of \(linked.count). Open a linked note and follow its return link to test delivery.")
        return lines
    }
}

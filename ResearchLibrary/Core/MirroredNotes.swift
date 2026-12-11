import Foundation

struct NoteMapping: Codable, Equatable {
    let vault: URL
    let directory: String
    var automatic: Bool
    var folder: URL { directory.isEmpty ? vault : vault.appendingPathComponent(directory) }
}

enum NoteFiles {
    static let research = "Research Material"
    static let analysis = "Analysis Note"
    static let begin = "# ResearchLibrary managed properties"
    static let end = "# End ResearchLibrary managed properties"
    static func install(_ mapping: NoteMapping) throws {
        let directory = try PhysicalPath.child("Templates", in: mapping.folder)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in [research, analysis] {
            let url = try PhysicalPath.child(name + ".md", in: directory)
            guard let source = Bundle.main.url(forResource: name, withExtension: "md") else {
                throw LibraryError.message("Bundled note template is missing.")
            }
            do { try Data(contentsOf: source).write(to: url, options: .withoutOverwriting) } catch let
                error as CocoaError where error.code == .fileWriteFileExists
            { continue }
        }
    }

    // JSON strings and flow sequences are valid YAML 1.2 values. Quote scalars
    // even when the title looks like a date, a boolean, a number or a mapping.
    static func properties(_ item: Material, catalog: String) throws -> String {
        let m = item.metadata
        var fields: [(String, Any)] = [
            ("library_id", item.id.uuidString), ("catalog_id", catalog), ("title", m[.title]),
            ("material_type", m.typeName),
            ("researchlibrary_uri", recordURL(item.id, catalog: catalog).absoluteString),
        ]
        if m.kind == .analysis {
            fields += [("note_identifier", m[.noteID]), ("revision", m[.revisionLabel])]
        } else {
            fields += [
                ("authors", m.authors), ("year", m[.year]), ("doi", m[.doi]), ("arxiv", m[.arxiv]),
                ("citation_key", m[.citationKey]),
            ]
        }
        fields += [
            ("website", m[.website]), ("pdf_path", item.location?.relative ?? item.pdfPath ?? ""),
        ]
        if let location = item.location {
            fields.append(
                ("pdf_uri", location.rootURL.appendingPathComponent(location.relative).absoluteString))
        }
        let lines = try fields.map { key, value in
            key + ": "
                + String(
                    decoding: try JSONSerialization.data(
                        withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes]),
                    as: UTF8.self)
        }
        return ([begin] + lines + [end]).joined(separator: "\n")
    }
    static var declaredLinkSchemes: [String] {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        let schemes = (types?.first?["CFBundleURLSchemes"] as? [String] ?? []).map { $0.lowercased() }.filter { !$0.isEmpty }
        return schemes.isEmpty ? ["researchlibrary-qa", "jungle-qa"] : schemes
    }
    static var linkScheme: String {
        declaredLinkSchemes.first ?? "researchlibrary-qa"
    }
    static var aliasLinkScheme: String? {
        declaredLinkSchemes.dropFirst().first
    }
    static func recordURL(_ id: UUID, catalog: String) -> URL {
        var c = URLComponents()
        c.scheme = linkScheme
        c.host = "open"
        c.queryItems = [
            URLQueryItem(name: "id", value: id.uuidString), URLQueryItem(name: "catalog", value: catalog),
        ]
        return c.url!
    }
    static func recordID(_ url: URL) -> (id: UUID, catalog: String?)? {
        let accepted = Set(declaredLinkSchemes + ["researchlibrary", "jungle"])
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
            accepted.contains(c.scheme?.lowercased() ?? ""),
            c.host == "open", c.path.isEmpty, c.user == nil, c.password == nil, c.port == nil,
            c.fragment == nil
        else { return nil }
        let items = c.queryItems ?? []
        let ids = items.filter { $0.name == "id" }
        let catalogs = items.filter { $0.name == "catalog" }
        guard ids.count == 1, catalogs.count <= 1, let raw = ids.first?.value,
            let id = UUID(uuidString: raw),
            catalogs.isEmpty || UUID(uuidString: catalogs.first?.value ?? "") != nil
        else { return nil }
        return (id, catalogs.first?.value)
    }

    static func basename(_ title: String) -> String {
        let readable = ScientificText.plainUnicode(title)
        let unsafe = CharacterSet(charactersIn: "/\\:#^|[]<>*?\"%$").union(.controlCharacters)
        let parts = readable.components(separatedBy: unsafe).joined(separator: " ").split(
            whereSeparator: \.isWhitespace)
        var result = ""
        for c in parts.joined(separator: " ") {
            if result.utf8.count + String(c).utf8.count > 156 { break }
            result.append(c)
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }

    struct Entry {
        let relative: String
        let id: UUID?
    }
    private static func identity(_ text: String) throws -> UUID? {
        let input = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let lines = input.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard lines.first == "---" else { return nil }
        guard let finish = lines.dropFirst().firstIndex(of: "---") else {
            throw LibraryError.message("A note has incomplete or oversized YAML properties.")
        }
        let keys = try NSRegularExpression(
            pattern: #"^(?:library_id|"library_id"|'library_id')\s*:\s*(.*)$"#)
        let values = lines[1..<finish].compactMap { line -> String? in
            guard let match = keys.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                let range = Range(match.range(at: 1), in: line)
            else { return nil }
            return String(line[range]).components(separatedBy: " #")[0].trimmingCharacters(
                in: CharacterSet(charactersIn: " \"'\t"))
        }
        guard !values.isEmpty else { return nil }
        guard values.count == 1, let id = UUID(uuidString: values[0]) else {
            throw LibraryError.message("A note has an invalid or repeated library_id.")
        }
        return id
    }
    static func inventory(_ vault: URL) throws -> [Entry] {
        var entries: [Entry] = []
        var enumerationError: Error?
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey]
        guard
            let list = FileManager.default.enumerator(
                at: vault, includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, error in
                    enumerationError = error
                    return false
                })
        else { throw LibraryError.message("Cannot read the vault.") }
        for case let url as URL in list {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true {
                list.skipDescendants()
                continue
            }
            guard values.isRegularFile == true, url.pathExtension.lowercased() == "md" else { continue }
            let path = try VaultNotes.relative(url, in: vault)
            let file = try FileHandle(forReadingFrom: url)
            let bytes = try file.read(upToCount: 131072) ?? Data()
            try file.close()
            let id = try identity(String(decoding: bytes, as: UTF8.self))
            entries.append(Entry(relative: path, id: id))
        }
        if let enumerationError { throw enumerationError }
        return entries
    }

    static func render(_ item: Material, catalog: String, pdf: URL, mapping: NoteMapping) throws
        -> Data
    {
        let name = item.metadata.workflow == .analysis ? analysis : research
        let template = try String(
            contentsOf: PhysicalPath.file("Templates/" + name + ".md", in: mapping.folder),
            encoding: .utf8
        ).replacingOccurrences(of: "\r\n", with: "\n")
        guard template.hasPrefix("---\n{{properties}}\n"),
            template.components(separatedBy: "{{properties}}").count == 2,
            template.contains("{{title}}"), template.contains("{{links}}")
        else {
            throw LibraryError.message(
                "Template needs a YAML {{properties}} block, a {{title}} heading and {{links}}.")
        }
        let link =
            "[Jungle](<" + recordURL(item.id, catalog: catalog).absoluteString + ">) · [PDF](<"
            + pdf.absoluteString + ">)"
        let tokens = [
            "properties": try properties(item, catalog: catalog),
            "title": item.metadata[.title].components(separatedBy: .newlines).joined(separator: " "),
            "links": link, "uuid": item.id.uuidString, "citationKey": item.metadata[.citationKey],
            "summary": item.metadata[.summary], "abstract": item.metadata[.abstract], "pdf": "[PDF](<" + pdf.absoluteString + ">)",
        ]
        let regex = try NSRegularExpression(pattern: #"\{\{(properties|title|links|uuid|citationKey|abstract|summary|pdf)\}\}"#)
        var body = template
        for match in regex.matches(in: template, range: NSRange(template.startIndex..., in: template))
            .reversed()
        {
            if let key = Range(match.range(at: 1), in: template),
                let range = Range(match.range, in: body), let value = tokens[String(template[key])]
            {
                body.replaceSubrange(range, with: value)
            }
        }
        guard try identity(body) == item.id else {
            throw LibraryError.message(
                "Template must produce a complete YAML header with the document identity.")
        }
        return Data(body.utf8)
    }

    // Coordinate with macOS document presenters. Compare the complete source
    // before publication to catch an uncoordinated edit during rendering.
    @discardableResult static func edit(_ url: URL, item: Material, catalog: String, adopt: Bool, priorPDF: String? = nil, currentPDF: URL? = nil) throws -> Bool {
        var linksCurrent = true
        var coordination: NSError?
        var failure: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordination) {
            destination in
            do {
                guard
                    destination.resolvingSymlinksInPath().standardizedFileURL.path
                        == url.standardizedFileURL.path
                else {
                    throw LibraryError.message("The note path changed during editing.")
                }
                let bytes = try Data(contentsOf: destination)
                guard let text = String(data: bytes, encoding: .utf8) else {
                    throw LibraryError.message("Note must be UTF-8 Markdown.")
                }
                let owner = try identity(text)
                guard owner == item.id || (owner == nil && adopt) else {
                    throw LibraryError.message(
                        "This note belongs to a different record or has lost its library_id.")
                }
                let nl = text.contains("\r\n") ? "\r\n" : "\n"
                let block = try properties(item, catalog: catalog).replacingOccurrences(of: "\n", with: nl)
                var result = text
                let bom = text.hasPrefix("\u{FEFF}") ? "\u{FEFF}" : ""
                let original = String(text.dropFirst(bom.count))
                var lines = original.components(separatedBy: nl)
                let uri = recordURL(item.id, catalog: catalog).absoluteString
                let identityLines = [
                    "library_id: \"" + item.id.uuidString + "\"", "researchlibrary_uri: \"" + uri + "\"",
                ]
                if lines.first == "---" {
                    guard let closing = lines.dropFirst().firstIndex(of: "---") else {
                        throw LibraryError.message("Incomplete YAML properties. Correct them in Obsidian.")
                    }
                    let front = Array(lines[1..<closing])
                    let starts = front.indices.filter { front[$0] == begin }
                    let ends = front.indices.filter { front[$0] == end }
                    if owner == item.id, starts.count == 1, ends.count == 1, let start = starts.first,
                        let finish = ends.first, start < finish
                    {
                        let known: Set<String> = [
                            "library_id", "catalog_id", "title", "material_type", "authors", "year", "doi",
                            "arxiv", "citation_key", "note_identifier", "revision", "website", "pdf_path",
                            "pdf_uri", "researchlibrary_uri",
                        ]
                        let inside = front[(start + 1)..<finish]
                        guard !inside.contains(where: { $0.hasPrefix(" ") || $0.hasPrefix("\t") }) else {
                            throw LibraryError.message(
                                "Managed properties contain multiline YAML. Review before updating.")
                        }
                        let extras = inside.filter { line in
                            !known.contains(String(line.prefix(while: { $0 != ":" })))
                        }
                        lines.replaceSubrange(
                            (start + 1)...(finish + 1), with: block.components(separatedBy: nl) + extras)
                    } else if owner == nil && adopt && starts.isEmpty && ends.isEmpty {
                        guard !front.contains(where: { $0.contains("researchlibrary_uri") }) else {
                            throw LibraryError.message("Review the existing researchlibrary_uri before linking.")
                        }
                        lines.insert(contentsOf: identityLines, at: 1)
                    } else if adopt && owner == item.id && starts.isEmpty && ends.isEmpty {
                        let links = front.filter { $0.hasPrefix("researchlibrary_uri:") }
                        if links.isEmpty {
                            lines.insert(identityLines[1], at: 1)
                        } else if links.count == 1,
                                  links[0].dropFirst("researchlibrary_uri:".count)
                                    .trimmingCharacters(in: .whitespaces)
                                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) == uri {
                            return
                        } else {
                            throw LibraryError.message("Review the conflicting Jungle/ResearchLibrary link in this note.")
                        }
                    } else {
                        throw LibraryError.message(
                            "This note has no intact managed property block. Review its metadata in Obsidian.")
                    }
                    if let priorPDF, let currentPDF {
                        for i in lines.indices {
                            for label in ["Jungle", "ResearchLibrary"] {
                                let prefix = "[" + label + "](<" + uri + ">) · [PDF](<"
                                if lines[i] == prefix + priorPDF + ">)" {
                                    lines[i] = prefix + currentPDF.absoluteString + ">)"
                                }
                            }
                        }
                    }
                    result = bom + lines.joined(separator: nl)
                } else if adopt {
                    result = bom + (["---"] + identityLines + ["---", original]).joined(separator: nl)
                } else {
                    throw LibraryError.message("Missing note properties.")
                }
                guard bytes == (try Data(contentsOf: destination)) else {
                    throw LibraryError.message(
                        "The note changed during editing. Retry with the latest version.")
                }
                if let priorPDF, let currentPDF, priorPDF != currentPDF.absoluteString {
                    linksCurrent = !result.contains(priorPDF)
                }
                if result != text { try Data(result.utf8).write(to: destination, options: .atomic) }
            } catch { failure = error }
        }
        if let error = failure ?? coordination { throw error }
        return linksCurrent
    }
}

extension LibraryStore {
    func mapping(_ root: String) throws -> NoteMapping? {
        guard let raw = try setting("mirror." + root) else { return nil }
        return try JSONDecoder().decode(NoteMapping.self, from: Data(raw.utf8))
    }
    func configureNotes(root id: String, vault: URL, folder: URL, automatic: Bool) throws {
        try VaultNotes.validateRoot(vault)
        let v = vault.standardizedFileURL
        let f = folder.standardizedFileURL
        guard v.path == v.resolvingSymlinksInPath().path, f.path == f.resolvingSymlinksInPath().path,
            ImportFiles.within(f, v), !ImportFiles.within(v, root), !ImportFiles.within(root, v),
            try researchRoots().allSatisfy({
                !ImportFiles.within($0.url, v) && !ImportFiles.within(v, $0.url)
            }),
            try researchRoots().contains(where: { $0.id == id })
        else {
            throw LibraryError.message("Select a separate vault and a research notes folder in it.")
        }
        let relative = String(f.path.dropFirst(v.path.count)).trimmingCharacters(
            in: CharacterSet(charactersIn: "/"))
        if !relative.isEmpty { _ = try PhysicalPath.child(relative, in: v) }
        for root in try researchRoots() where root.id != id {
            if let other = try mapping(root.id), other.vault == v,
                ImportFiles.within(f, other.folder) || ImportFiles.within(other.folder, f)
            {
                throw LibraryError.message("Choose a separate mirror directory for each Finder root.")
            }
        }
        let mapping = NoteMapping(vault: v, directory: relative, automatic: automatic)
        try NoteFiles.install(mapping)
        try setSetting(
            "mirror." + id, String(decoding: try JSONEncoder().encode(mapping), as: UTF8.self))
    }
    func saveNoteLink(_ item: Material, path: String, mapping: NoteMapping) throws {
        var m = item.metadata
        m[.vault] = mapping.vault.path
        m[.notePath] = path
        guard m != item.metadata else { return }
        m.pendingFields?.subtract(["vault", "notePath"])
        try update(item, metadata: m, reading: item.reading, confirmReview: false)
    }
    enum NoteAction: Equatable {
        case create, createSeparate
        case link(URL)
        case refresh
    }
    func associatedNote(_ item: Material, action: NoteAction) throws {
        guard let location = item.location, let mapping = try mapping(location.rootID),
            let catalog = try setting("catalog_id")
        else {
            throw LibraryError.message("Configure the research note folder for this Finder root first.")
        }
        try db.transaction {
            guard
                try db.rows(
                    "SELECT 1 FROM materials WHERE id=? AND revision=? AND deleted=0",
                    [item.id.uuidString, String(item.revision)], map: { _ in true }) == [true]
            else { throw LibraryError.message("Record changed. Refresh before linking.") }
            let entries = try NoteFiles.inventory(mapping.vault)
            let owners = entries.filter { $0.id == item.id }
            guard owners.count <= 1 else {
                throw LibraryError.message(
                    "Several notes contain this library_id. Resolve the duplicate in Obsidian.")
            }
            switch action {
            case .refresh:
                guard let note = owners.first else {
                    throw LibraryError.message("Locate the linked note first.")
                }
                try NoteFiles.edit(
                    VaultNotes.existing(note.relative, in: mapping.vault), item: item, catalog: catalog,
                    adopt: false)
                try saveNoteLink(item, path: note.relative, mapping: mapping)
            case .link(let url):
                let path = try VaultNotes.relative(url, in: mapping.vault)
                guard owners.isEmpty || owners.first?.relative == path else {
                    throw LibraryError.message("Another note already owns this document identity.")
                }
                guard
                    try !records().contains(where: {
                        $0.id != item.id && $0.metadata[.notePath] == path
                            && $0.metadata[.vault] == mapping.vault.path
                    })
                else {
                    throw LibraryError.message("Another library record already links to this note.")
                }
                try NoteFiles.edit(
                    VaultNotes.existing(path, in: mapping.vault), item: item, catalog: catalog, adopt: true)
                try saveNoteLink(item, path: path, mapping: mapping)
            case .create, .createSeparate:
                if let existing = owners.first {
                    try saveNoteLink(item, path: existing.relative, mapping: mapping)
                    return
                }
                guard item.metadata[.notePath].isEmpty else {
                    throw LibraryError.message(
                        "Linked note missing. Relink or explicitly clear the missing association first.")
                }
                let name = NoteFiles.basename(item.metadata[.title])
                guard !name.isEmpty, let pdf = pdfURL(for: item) else {
                    throw LibraryError.message("Review the title and locate the PDF before creating a note.")
                }
                let directory = (location.relative as NSString).deletingLastPathComponent
                let folder =
                    directory.isEmpty ? mapping.folder : try PhysicalPath.child(directory, in: mapping.folder)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let same = entries.filter {
                    $0.id == nil
                        && URL(fileURLWithPath: $0.relative).deletingPathExtension().lastPathComponent
                            .localizedCaseInsensitiveCompare(name) == .orderedSame
                }
                guard same.isEmpty || action == .createSeparate else {
                    throw LibraryError.message(
                        "Review an existing note using Link Existing Note: "
                            + same.map(\.relative).joined(separator: ", "))
                }
                var target = try PhysicalPath.child(name + ".md", in: folder)
                if action == .createSeparate || FileManager.default.fileExists(atPath: target.path) {
                    target = try PhysicalPath.child(name + " — " + item.id.uuidString + ".md", in: folder)
                }
                let data = try NoteFiles.render(item, catalog: catalog, pdf: pdf, mapping: mapping)
                try data.write(to: target, options: .withoutOverwriting)
                try saveNoteLink(
                    item, path: VaultNotes.relative(target, in: mapping.vault), mapping: mapping)
            }
        }
    }
}

struct NoteProblem: Identifiable {
    let id: UUID
    let detail: String
}

extension LibraryStore {
    func reconcileNotes(createMissing: Bool = true, only ids: Set<UUID>? = nil) throws -> [NoteProblem] {
        var problems: [NoteProblem] = []
        var inventories: [URL: [NoteFiles.Entry]] = [:]
        for item in try records() where !item.deleted && (ids?.contains(item.id) ?? true) {
            guard let location = item.location, location.inRegisteredFolder else { continue }
            let saved = item.metadata[.vault]
            let originalVault = !item.metadata[.notePath].isEmpty && saved.hasPrefix("/")
                ? NoteMapping(vault: URL(fileURLWithPath: saved), directory: "", automatic: false) : nil
            let mapped = try mapping(location.rootID)
            let key = "note.move." + item.id.uuidString
            let priorPDF = try setting(key)
            guard let mapping = originalVault ?? mapped else {
                if priorPDF != nil { problems.append(NoteProblem(id: item.id, detail: "Reconnect the linked vault to refresh this PDF link.")) }
                continue
            }
            do {
                let entries: [NoteFiles.Entry]
                if let cached = inventories[mapping.vault] {
                    entries = cached
                } else {
                    entries = try NoteFiles.inventory(mapping.vault)
                    inventories[mapping.vault] = entries
                }
                let matches = entries.filter { $0.id == item.id }
                if matches.count == 1, let match = matches.first {
                    if let priorPDF, let currentPDF = pdfURL(for: item), let catalog = try setting("catalog_id") {
                        let current = try NoteFiles.edit(VaultNotes.existing(match.relative, in: mapping.vault), item: item, catalog: catalog, adopt: false, priorPDF: priorPDF, currentPDF: currentPDF)
                        guard current else {
                            throw LibraryError.message("A custom Markdown link still references the previous PDF location. Review that link in Obsidian.")
                        }
                        try db.execute("DELETE FROM catalog_settings WHERE key=?", [key])
                    }
                    if match.relative != item.metadata[.notePath]
                        || mapping.vault.path != item.metadata[.vault]
                    {
                        try saveNoteLink(item, path: match.relative, mapping: mapping)
                    }
                } else if matches.count > 1 {
                    throw LibraryError.message("Several notes claim this library_id.")
                } else if !item.metadata[.notePath].isEmpty {
                    throw LibraryError.message("Linked note missing or its identity changed.")
                } else if createMissing, mapping.automatic, location.state == .present, item.metadata.workflow != .slides {
                    try associatedNote(item, action: .create)
                    // Subsequent candidates must see files just created in this pass.
                    inventories.removeValue(forKey: mapping.vault)
                }
            } catch { problems.append(NoteProblem(id: item.id, detail: error.localizedDescription)) }
        }
        return problems
    }
    func clearMissingNote(_ item: Material) throws {
        guard let path = item.location else { throw LibraryError.message("Check the note mapping first.") }
        let mapped = try mapping(path.rootID)
        let savedVault = item.metadata[.vault]
        guard let vault = savedVault.hasPrefix("/") ? URL(fileURLWithPath: savedVault) : mapped?.vault else {
            throw LibraryError.message("Reconnect the original vault to check the note.")
        }
        let entries = try NoteFiles.inventory(vault)
        guard !entries.contains(where: { $0.id == item.id || $0.relative == item.metadata[.notePath] })
        else {
            throw LibraryError.message(
                "The note or its recorded path still exists. Inspect it before changing the link.")
        }
        var values = item.metadata
        values[.notePath] = ""
        values[.vault] = ""
        try db.transaction {
            try update(item, metadata: values, reading: item.reading, confirmReview: false)
            try db.execute("DELETE FROM catalog_settings WHERE key=?", ["note.move." + item.id.uuidString])
        }
    }
}

extension LibraryStore {
    func mappings() throws -> [String: NoteMapping] {
        var result: [String: NoteMapping] = [:]
        for root in try researchRoots() { result[root.id] = try mapping(root.id) }
        return result
    }
    func locateNote(_ item: Material) throws -> URL {
        if item.metadata[.vault].hasPrefix("/"), !item.metadata[.notePath].isEmpty {
            return try locateManagedNote(item, vault: URL(fileURLWithPath: item.metadata[.vault]))
        }
        guard let loc = item.location, let mapping = try mapping(loc.rootID) else {
            throw LibraryError.message("Configure the note folder before opening this document's note.")
        }
        let owners = try NoteFiles.inventory(mapping.vault).filter { $0.id == item.id }
        guard owners.count == 1 else {
            throw LibraryError.message("The note identity is missing or ambiguous. Check Library Health.")
        }
        let path = owners[0].relative
        let note = try VaultNotes.existing(path, in: mapping.vault)
        try saveNoteLink(item, path: path, mapping: mapping)
        return note
    }
}

extension LibraryStore {
    func linkManaged(_ item: Material, vault: URL, target: URL, create: Bool, template: String, pdf: URL? = nil) throws {
        try VaultNotes.validateRoot(vault)
        guard !ImportFiles.within(vault, root), !ImportFiles.within(root, vault), let catalog = try setting("catalog_id") else {
            throw LibraryError.message("Choose a vault separate from the catalog folder.")
        }
        try db.transaction {
            guard let current = try records().first(where: { $0.id == item.id && !$0.deleted }), current.revision == item.revision else {
                throw LibraryError.message("Record changed. Reopen it before linking.")
            }
            let inventory = try NoteFiles.inventory(vault)
            let owners = inventory.filter { $0.id == item.id }
            guard owners.count <= 1 else { throw LibraryError.message("Several notes claim this record. Resolve their identities in Obsidian.") }
            var path = try VaultNotes.relative(target, in: vault)
            if let owner = owners.first {
                guard create || owner.relative == path else { throw LibraryError.message("Another note already owns this record. Open the linked note.") }
                path = owner.relative
                if !create { try NoteFiles.edit(VaultNotes.existing(path, in: vault), item: item, catalog: catalog, adopt: true) }
            } else if create {
                guard item.metadata[.notePath].isEmpty else { throw LibraryError.message("This record already has a linked note. Locate it before creating another.") }
                let names = [item.displayTitle, item.originalName.map { ($0 as NSString).deletingPathExtension } ?? ""].map(NoteFiles.basename)
                if inventory.contains(where: { entry in
                    let name = ((entry.relative as NSString).lastPathComponent as NSString).deletingPathExtension
                    return entry.id == nil && names.contains(where: { $0.localizedCaseInsensitiveCompare(name) == .orderedSame })
                }) { throw LibraryError.message("A matching note exists. Choose Link Existing Note to review it.") }
                _ = try VaultNotes.create(target, in: vault, template: template, item: item, pdf: pdf ?? pdfURL(for: item), catalog: catalog, pdfLabel: pdf == nil && item.location == nil ? "Managed PDF" : "Open PDF")
            } else {
                guard try !records().contains(where: { $0.id != item.id && $0.metadata[.vault] == vault.path && $0.metadata[.notePath] == path })
                else { throw LibraryError.message("Another record already links to this note.") }
                try NoteFiles.edit(VaultNotes.existing(path, in: vault), item: item, catalog: catalog, adopt: true)
            }
            try saveNoteLink(item, path: path, mapping: NoteMapping(vault: vault, directory: "", automatic: false))
        }
    }

    func locateManagedNote(_ item: Material, vault: URL) throws -> URL {
        let entries = try NoteFiles.inventory(vault)
        let owners = entries.filter { $0.id == item.id }
        guard owners.count <= 1 else { throw LibraryError.message("Several notes claim this record. Resolve the duplicate identity in Obsidian.") }
        if let entry = owners.first {
            let url = try VaultNotes.existing(entry.relative, in: vault)
            try saveNoteLink(item, path: entry.relative, mapping: NoteMapping(vault: vault, directory: "", automatic: false))
            return url
        }
        // Existing v0.2–v0.4 links may predate YAML identities.
        guard entries.contains(where: { $0.relative == item.metadata[.notePath] && $0.id == nil }) else { throw LibraryError.message("The linked note is missing or belongs to another record. Choose Link Existing Note.") }
        return try VaultNotes.existing(item.metadata[.notePath], in: vault)
    }
}

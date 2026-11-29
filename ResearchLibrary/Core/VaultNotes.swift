import Foundation

enum VaultNotes {
    static let defaultTemplate = "# {{title}}\n\n{{abstract}}\n\n{{summary}}\n\n{{pdf}}\n"
    static func validateRoot(_ folder: URL) throws {
        let chosen = folder.resolvingSymlinksInPath().standardizedFileURL
        var ancestor = chosen
        while ancestor.path != "/" {
            if FileManager.default.fileExists(atPath: ancestor.appendingPathComponent(".obsidian").path) {
                guard ancestor.path == chosen.path else {
                    throw LibraryError.message("This is a vault subfolder. Select " + ancestor.path + " as the vault root, then choose the research subtree separately.")
                }
                return
            }
            ancestor = ancestor.deletingLastPathComponent()
        }
    }
    static func relative(_ note: URL, in vault: URL) throws -> String {
        let invalid = LibraryError.message("Choose a Markdown file inside the selected vault, without symbolic links.")
        guard note.pathExtension.lowercased() == "md", !note.pathComponents.contains(".."),
              (try? FileManager.default.destinationOfSymbolicLink(atPath: note.path)) == nil else { throw invalid }
        let rootID = try PhysicalPath.info(vault, directory: true).id
        var names = [note.lastPathComponent]
        var parent = note.deletingLastPathComponent()
        // Compare real directory identities. macOS can standardize an existing /private/tmp
        // directory and a not-yet-created child to different spellings of the same location.
        while parent.path != "/" && !parent.path.isEmpty {
            guard let id = try? PhysicalPath.info(parent, directory: true).id else { throw invalid }
            if id == rootID { return names.reversed().joined(separator: "/") }
            names.append(parent.lastPathComponent)
            parent = parent.deletingLastPathComponent()
        }
        throw invalid
    }
    static func existing(_ path: String, in vault: URL) throws -> URL {
        let url = vault.appendingPathComponent(path)
        guard try relative(url, in: vault) == path,
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw LibraryError.message("The linked note could not be found in this vault.")
        }
        return url
    }
    static func uri(for url: URL) throws -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        guard let encoded = url.path.addingPercentEncoding(withAllowedCharacters: allowed),
              let uri = URL(string: "obsidian://open?path=" + encoded) else { throw LibraryError.message("Invalid note path.") }
        return uri
    }
    static func create(_ url: URL, in vault: URL, template: String, item: Material, pdf: URL?, catalog: String? = nil, pdfLabel: String = "Managed PDF") throws -> String {
        let path = try relative(url, in: vault)
        let values = ["uuid": item.id.uuidString, "citationKey": item.metadata[.citationKey], "abstract": item.metadata[.abstract], "title": item.displayTitle, "summary": item.metadata[.summary], "year": item.metadata[.year],
                      "doi": item.metadata[.doi], "arxiv": item.metadata[.arxiv], "noteID": item.metadata[.noteID],
                      "pdf": pdf.map { "[" + pdfLabel + "](<\($0.absoluteString)>)" } ?? ""]
        var body = template
        let pattern = try NSRegularExpression(pattern: #"\{\{([A-Za-z]+)\}\}"#)
        for match in pattern.matches(in: template, range: NSRange(template.startIndex..., in: template)).reversed() {
            if let key = Range(match.range(at: 1), in: template), let replacement = values[String(template[key])],
               let range = Range(match.range, in: body) { body.replaceSubrange(range, with: replacement) }
        }
        if let catalog {
            let record = NoteFiles.recordURL(item.id, catalog: catalog).absoluteString
            let key = String(decoding: try JSONEncoder().encode(item.metadata[.citationKey]), as: UTF8.self)
            let identity = "citation_key: " + key + "\nlibrary_id: \"" + item.id.uuidString + "\"\nresearchlibrary_uri: \"" + record + "\"\n"
            if body.hasPrefix("---\n") {
                guard let close = body.dropFirst(4).range(of: "\n---"), !body[..<close.lowerBound].contains("library_id:"),
                      !body[..<close.lowerBound].contains("researchlibrary_uri:") else { throw LibraryError.message("Review the YAML identity in the managed note template.") }
                body.insert(contentsOf: identity, at: body.index(body.startIndex, offsetBy: 4))
            } else { body = "---\n" + identity + "---\n" + body }
            body += "\n[Open in ResearchLibrary](<" + record + ">)\n"
        }
        // Exclusive creation also protects against a note appearing after the save panel closes.
        try Data(body.utf8).write(to: url, options: .withoutOverwriting)
        return path
    }
}

import Foundation

enum VaultNotes {
    static let defaultTemplate = "# {{title}}\n\n{{summary}}\n\n{{pdf}}\n"
    static func relative(_ note: URL, in vault: URL) throws -> String {
        let root = vault.resolvingSymlinksInPath().standardizedFileURL
        let canonical = note.standardizedFileURL
        let resolved = note.resolvingSymlinksInPath().standardizedFileURL
        guard canonical.pathExtension.lowercased() == "md", canonical == resolved,
              ImportFiles.within(resolved, root), resolved.path != root.path else {
            throw LibraryError.message("Choose a Markdown file inside the selected vault, without symbolic links.")
        }
        return String(resolved.path.dropFirst(root.path.count + 1))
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
    static func create(_ url: URL, in vault: URL, template: String, item: Material, pdf: URL?) throws -> String {
        let path = try relative(url, in: vault)
        let values = ["title": item.displayTitle, "summary": item.metadata[.summary], "year": item.metadata[.year],
                      "doi": item.metadata[.doi], "arxiv": item.metadata[.arxiv], "noteID": item.metadata[.noteID],
                      "pdf": pdf.map { "[Managed PDF](<\($0.absoluteString)>)" } ?? ""]
        var body = template
        let pattern = try NSRegularExpression(pattern: #"\{\{([A-Za-z]+)\}\}"#)
        for match in pattern.matches(in: template, range: NSRange(template.startIndex..., in: template)).reversed() {
            if let key = Range(match.range(at: 1), in: template), let replacement = values[String(template[key])],
               let range = Range(match.range, in: body) { body.replaceSubrange(range, with: replacement) }
        }
        // Exclusive creation also protects against a note appearing after the save panel closes.
        try Data(body.utf8).write(to: url, options: .withoutOverwriting)
        return path
    }
}

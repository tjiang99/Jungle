import SwiftUI
import UniformTypeIdentifiers

extension Workspace {
    enum ExportScope { case selection, collection, directory, library }

    func exportBib(_ target: ExportScope) {
        guard let store, !busy else { return }
        let items: [Material]
        switch target {
        case .selection: items = visible.filter { selectionIDs.contains($0.id) }
        case .collection:
            guard case .collection(let name) = scope else { return }
            items = records.filter(Scope.collection(name).includes)
        case .directory:
            guard let scope, case .physical = scope else { return }
            items = records.filter(scope.includes)
        case .library: items = records.filter(Scope.all.includes)
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try BibTeX.exportBatch(items, explicitSelection: target == .selection, resolveCollisions: true)
                }.value
                let panel = NSSavePanel()
                panel.allowedContentTypes = [UTType(filenameExtension: "bib") ?? .plainText]
                panel.directoryURL = store.root.appendingPathComponent("Exports", isDirectory: true)
                panel.nameFieldStringValue = "References.bib"
                guard await panel.begin() == .OK, let url = panel.url else { return }
                try await Task.detached(priority: .userInitiated) {
                    try result.bibtex.write(to: url, atomically: true, encoding: .utf8)
                }.value
                if !result.skipped.isEmpty || !result.renamedKeys.isEmpty {
                    var notes: [String] = ["Exported \(result.exportedCount) BibTeX \(result.exportedCount == 1 ? "entry" : "entries")."]
                    if !result.renamedKeys.isEmpty {
                        notes.append("Disambiguated \(result.renamedKeys.count) duplicate citation key(s): " + result.renamedKeys.map { "\($0.original) → \($0.resolved)" }.joined(separator: ", ") + ".")
                    }
                    if !result.skipped.isEmpty {
                        notes.append("Skipped \(result.skipped.count) reference(s) without ready citations.")
                    }
                    message = notes.joined(separator: " ")
                }
            } catch { message = error.localizedDescription }
        }
    }

    func copyBib(_ item: Material) {
        do {
            let text = try BibTeX.entry(for: item).source
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        } catch { message = error.localizedDescription }
    }

    private var vaultPreference: String { "vaultLocation." + (store?.root.path ?? "") }
    var vaultURL: URL? {
        preferences.string(forKey: vaultPreference).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }
    var templateText: String {
        get { preferences.string(forKey: "noteTemplate") ?? VaultNotes.defaultTemplate }
        set { preferences.set(newValue, forKey: "noteTemplate") }
    }
    @discardableResult func chooseVault() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Select Vault"
        panel.message = "Choose your Obsidian vault folder."
        panel.directoryURL = vaultURL ?? store?.root.deletingLastPathComponent()
        guard panel.runModal() == .OK, let picked = panel.url else { return nil }
        let folder = picked.resolvingSymlinksInPath().standardizedFileURL
        guard let store, !ImportFiles.within(folder, store.root), !ImportFiles.within(store.root, folder) else {
            message = "Select a vault separate from the managed library."
            return nil
        }
        do { try VaultNotes.validateRoot(folder) } catch { message = error.localizedDescription; return nil }
        preferences.set(folder.path, forKey: vaultPreference)
        return folder
    }
    func openNote(_ item: Material) {
        if connection == nil, item.location != nil, item.metadata[.vault].hasPrefix("/"), store != nil {
            performIndexWork { store in
                let url = try await store.locateNote(item)
                guard try NSWorkspace.shared.open(VaultNotes.uri(for:url)) else { throw LibraryError.message("macOS could not open the Obsidian URI.") }
            }
            return
        }
        do {
            let id = item.metadata[.vault]
            guard let path = (id.hasPrefix("/") ? id : preferences.string(forKey: "linkedVault." + id)) else {
                throw LibraryError.message("Link the note in its current vault to establish its location on this Mac.")
            }
            performIndexWork { store in
                let note = try await store.locateManagedNote(item, vault: URL(fileURLWithPath: path))
                guard try NSWorkspace.shared.open(VaultNotes.uri(for: note)) else { throw LibraryError.message("Install or open Obsidian, then retry the note link.") }
            }
        } catch { message = error.localizedDescription }
    }
    func linkNote(_ item: Material, create: Bool) {
        guard let store, !busy, let vault = vaultURL ?? chooseVault() else { return }
        let panel: NSSavePanel
        if create {
            panel = NSSavePanel()
            panel.nameFieldStringValue = NoteFiles.basename(item.displayTitle) + ".md"
            panel.prompt = "Create Note"
        } else {
            let picker = NSOpenPanel()
            picker.prompt = "Link Note"
            picker.message = "Linking adds a document identity and return link to the selected note."
            panel = picker
        }
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.directoryURL = vault
        guard panel.runModal() == .OK, let url = panel.url else { return }
        performIndexWork { _ in
            try await store.linkManaged(item, vault: vault, target: url, create: create, template: self.templateText)
        }
    }

}

struct TemplateSheet: View {
    @ObservedObject var model: Workspace
    @State var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New note template").font(.title2.bold())
            Text("Available fields: {{title}}, {{abstract}}, {{citationKey}}, {{year}}, {{doi}}, {{arxiv}}, {{noteID}}, {{pdf}}")
                .font(.callout).foregroundStyle(.secondary)
            TextEditor(text: $text).font(.system(.body, design: .monospaced))
            HStack {
                Spacer()
                Button("Cancel") { model.showTemplate = false }
                Button("Save Template") { model.templateText = text; model.showTemplate = false }.keyboardShortcut(.defaultAction)
            }
        }.padding().frame(minWidth: 360, idealWidth: 500, maxWidth: .infinity, minHeight: 250, idealHeight: 340, maxHeight: .infinity)
    }
}

struct ExportActions: View {
    @ObservedObject var model: Workspace
    var body: some View {
        Button("Export Selected References…") { model.exportBib(.selection) }
            .disabled(!model.visible.contains { model.selectionIDs.contains($0.id) })
        Button("Export Collection Publications…") { model.exportBib(.collection) }
            .disabled(!collectionSelected)
        if case .physical = model.scope {
            Button("Export Directory References…") { model.exportBib(.directory) }
        }
        Button("Export Library Publications…") { model.exportBib(.library) }
            .disabled(model.records.isEmpty)
    }
    private var collectionSelected: Bool {
        if case .collection = model.scope { return true }
        return false
    }
}

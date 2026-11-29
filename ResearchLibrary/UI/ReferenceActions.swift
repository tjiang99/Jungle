import SwiftUI
import UniformTypeIdentifiers

extension Workspace {
    enum ExportScope { case selection, collection, library }

    func exportBib(_ target: ExportScope) {
        guard let store, !busy else { return }
        let items: [Material]
        switch target {
        case .selection: items = visible.filter { selectionIDs.contains($0.id) }
        case .collection:
            guard case .collection(let name) = scope else { return }
            items = records.filter(Scope.collection(name).includes)
        case .library: items = records.filter(Scope.all.includes)
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                let text = try await Task.detached(priority: .userInitiated) {
                    try BibTeX.export(items, explicitSelection: target == .selection)
                }.value
                let panel = NSSavePanel()
                panel.allowedContentTypes = [UTType(filenameExtension: "bib") ?? .plainText]
                panel.directoryURL = store.root.appendingPathComponent("Exports", isDirectory: true)
                panel.nameFieldStringValue = "References.bib"
                guard await panel.begin() == .OK, let url = panel.url else { return }
                try await Task.detached(priority: .userInitiated) {
                    try text.write(to: url, atomically: true, encoding: .utf8)
                }.value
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
        preferences.set(folder.path, forKey: vaultPreference)
        return folder
    }
    func openNote(_ item: Material) {
        if item.location != nil, item.metadata[.vault].hasPrefix("/"), store != nil {
            performIndexWork { store in
                let url = try await store.locateNote(item)
                guard try NSWorkspace.shared.open(VaultNotes.uri(for:url)) else { throw LibraryError.message("macOS could not open the Obsidian URI.") }
            }
            return
        }
        do {
            let id = item.metadata[.vault]
            guard let path = (item.location != nil && id.hasPrefix("/") ? id : preferences.string(forKey: "linkedVault." + id)) else {
                throw LibraryError.message("Link the note in its current vault to establish its location on this Mac.")
            }
            let note = try VaultNotes.existing(item.metadata[.notePath], in: URL(fileURLWithPath: path))
            guard try NSWorkspace.shared.open(VaultNotes.uri(for: note)) else { throw LibraryError.message("macOS could not open the Obsidian URI.") }
        } catch { message = error.localizedDescription }
    }
    func linkNote(_ item: Material, create: Bool) {
        guard let store, !busy, let vault = vaultURL ?? chooseVault() else { return }
        let panel: NSSavePanel
        if create {
            panel = NSSavePanel()
            panel.nameFieldStringValue = item.displayTitle.replacingOccurrences(of: "/", with: "-") + ".md"
            panel.prompt = "Create Note"
        } else {
            let picker = NSOpenPanel()
            picker.prompt = "Link Note"
            panel = picker
        }
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.directoryURL = vault
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var created = false
        do {
            let path: String
            if create {
                path = try VaultNotes.create(url, in: vault, template: templateText, item: item, pdf: store.pdfURL(for: item))
                created = true
            } else {
                path = try VaultNotes.relative(url, in: vault)
                _ = try VaultNotes.existing(path, in: vault)
            }
            let key = "vaultID." + vault.path
            let id = preferences.string(forKey: key) ?? UUID().uuidString
            preferences.set(id, forKey: key)
            preferences.set(vault.path, forKey: "linkedVault." + id)
            var metadata = item.metadata
            metadata[.vault] = id
            metadata[.notePath] = path
            metadata.pendingFields?.subtract(["vault", "notePath"])
            busy = true
            Task {
                defer { busy = false }
                do {
                    try await store.update(item, metadata: metadata, reading: item.reading, confirmReview: false)
                    records = try await store.records()
                } catch {
                    if let latest = try? await store.records() { records = latest }
                    message = (created ? "The note was created. Use Link Existing Note to finish linking it. " : "") + error.localizedDescription
                }
            }
        } catch { message = error.localizedDescription }
    }
}

struct TemplateSheet: View {
    @ObservedObject var model: Workspace
    @State var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New note template").font(.title2.bold())
            Text("Available fields: {{title}}, {{summary}}, {{year}}, {{doi}}, {{arxiv}}, {{noteID}}, {{pdf}}")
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
        Button("Export Library Publications…") { model.exportBib(.library) }
            .disabled(model.records.isEmpty)
    }
    private var collectionSelected: Bool {
        if case .collection = model.scope { return true }
        return false
    }
}

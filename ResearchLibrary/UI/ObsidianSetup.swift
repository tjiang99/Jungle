import SwiftUI
import UniformTypeIdentifiers

struct ObsidianSetup: View {
    @ObservedObject var model: Workspace
    @State private var draft: ObsidianConnection
    @State private var status = ""
    init(model: Workspace) {
        self.model = model
        _draft = State(initialValue: model.connectionDraft)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Connect Obsidian").font(.title2.bold())
            pathField("Existing vault", $draft.vaultPath)
            pathField("Finder PDF root", $draft.pdfRootPath)
            TextField("Note destination relative to vault",text:$draft.destination).textFieldStyle(.roundedBorder)
            Picker("Note template",selection:$draft.templateName) {
                ForEach([NoteFiles.research,NoteFiles.analysis,"Custom"],id:\.self) { Text($0) }
            }
            if draft.templateName == "Custom" {
                Text("Variables: {{uuid}}, {{title}}, {{citationKey}}, {{abstract}}, {{pdf}}").font(.caption)
                TextEditor(text:$draft.customTemplate).frame(height:75)
            }
            Text("Resolved note path").font(.headline)
            Text(draft.vaultPath.isEmpty ? "Choose an existing vault to preview the note path." : ((try? draft.target(model.selected).path) ?? "Review the relative destination.")).textSelection(.enabled)
            Text(status).foregroundStyle(.secondary).textSelection(.enabled)
            Spacer()
            HStack {
                Button("Close") { model.showConnection = false }.keyboardShortcut(.cancelAction)
                Button("Test Connection") { test() }; Spacer()
                Button("Save Connection") {
                    guard let store = model.store else { return }
                    Task { do { try await store.configure(draft); model.connection = draft; model.showConnection = false } catch { status = error.localizedDescription } }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width:590).frame(minHeight:370)
        .onChange(of:draft) { _,_ in status = "" }
    }
    private func pathField(_ label: String,_ path: Binding<String>) -> some View {
        HStack {
            TextField(label,text:path).textFieldStyle(.roundedBorder)
            Button("Choose…") {
                let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true
                if !path.wrappedValue.isEmpty { panel.directoryURL = URL(fileURLWithPath: path.wrappedValue) }
                if panel.runModal() == .OK, let url = panel.url { path.wrappedValue = url.resolvingSymlinksInPath().path }
            }.accessibilityLabel("Choose " + label)
        }
    }
    private func test() {
        guard let store = model.store else { return }
        do {
            try draft.validate(catalog:store.root)
            let handler = NSWorkspace.shared.urlForApplication(toOpen:URL(string:"obsidian://open")!)
            status = handler == nil ? "Vault and destination verified. Install Obsidian to open notes." : "Vault and PDF root verified. Destination writable. Obsidian is available."
        } catch { status = error.localizedDescription }
    }
}
extension Workspace {
    var connectionDraft: ObsidianConnection {
        if let connection { return connection }
        let rootID: String?
        if case .physical(let id, _) = scope { rootID = id }
        else { rootID = selected?.location?.rootID }
        let root = roots.first { $0.id == rootID } ?? (roots.count == 1 ? roots.first : nil)
        let mapping = root.flatMap { noteMappings[$0.id] }
        return ObsidianConnection(vaultPath: (mapping?.vault ?? vaultURL)?.path ?? "",
            pdfRootPath: root?.url.path ?? "", destination: mapping?.directory ?? "",
            templateName: NoteFiles.research, customTemplate: VaultNotes.defaultTemplate)
    }

    func createConnectedNote(_ item: Material) { performIndexWork { try await $0.connectedNote(item) } }
    func linkConnectedNote(_ item: Material) {
        guard let connection else { return }
        let panel = NSOpenPanel(); panel.directoryURL = try? connection.folder(); panel.allowedContentTypes = [.init(filenameExtension:"md")!]
        panel.message = "Link this note by adding the material UUID and return link."; panel.prompt = "Link Existing Note"
        if panel.runModal() == .OK, let url = panel.url { performIndexWork { try await $0.connectedNote(item,existing:url) } }
    }
    func revealConnectedNote(_ item: Material) {
        guard let vault = connection?.vault else { return }
        performIndexWork { store in let url = try await store.locateManagedNote(item,vault:vault); NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}
extension Workspace {
    func rescanLibrary() {
        performIndexWork { store in
            try await store.rescan()
            self.noteProblems = try await store.reconcileNotes()
            self.message = try await store.checkConnectedFiles()
        }
    }
}

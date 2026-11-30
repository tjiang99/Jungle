import SwiftUI

@main
struct ResearchLibraryApp: App {
    @StateObject private var workspace = Workspace()
    var body: some Scene {
        Window("ResearchLibrary", id: "library") {
            LibraryWindow(model: workspace)
                .frame(minWidth: 880, minHeight: 520)
                .onAppear { workspace.start() }
                .onOpenURL { workspace.navigate($0) }
        }
        .defaultSize(width: 1200, height: 760)
        .commands {
            CommandGroup(after: .newItem) {
                Button("New Reference…") { workspace.edit() }
                    .keyboardShortcut("n").disabled(unavailable)
                Button("Import PDF Files…") { workspace.importPDF() }
                    .keyboardShortcut("i").disabled(unavailable)
                Button("Import Directory…") { workspace.importFolder() }.disabled(unavailable)
                Divider()
                Button("Register Research Directory…") { workspace.registerDirectory() }.disabled(unavailable)
                Button("Rescan Research Directories") { workspace.scanDirectories() }.disabled(unavailable || workspace.roots.isEmpty)
                Button("Rescan Library") { workspace.rescanLibrary() }.disabled(unavailable)
                Button("Back Up or Restore Library…") { workspace.showRecovery = true }
                Button("Export Library Review…") { workspace.exportReview() }.disabled(unavailable)
                Button("Export Citation Acceptance Report…") { workspace.exportCitationAcceptanceReport() }.disabled(unavailable)
                Button("Connect Obsidian…") { workspace.showConnection = true }.disabled(unavailable)
                Button("Library Health…") { workspace.showHealth = true }.disabled(unavailable)
                Button("Last Import Results…") { workspace.batch = workspace.lastBatch }
                    .disabled(unavailable || workspace.lastBatch == nil)
                Button(workspace.store.map { LibraryLocation.requiresExplicitSelection($0.root) } == true ? "Save as Permanent Library" : "Open or Create Permanent Library") { workspace.permanentLibrary() }
                    .disabled(workspace.busy || workspace.editor != nil || workspace.batch != nil)
                Button("New Temporary Library") { workspace.temporaryLibrary() }
                    .disabled(workspace.busy || workspace.editor != nil || workspace.batch != nil || workspace.lookupItem != nil || workspace.repair != nil || workspace.batchCitation != nil || workspace.showTemplate)
                Button("Choose Library Folder…") { workspace.chooseLibrary() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(workspace.busy || workspace.editor != nil || workspace.batch != nil || workspace.lookupItem != nil || workspace.repair != nil || workspace.batchCitation != nil || workspace.showTemplate)
            }
            CommandMenu("References") {
                Button("Search Library Text…") { workspace.searchRequest = SearchRequest() }
                    .keyboardShortcut("f", modifiers:[.command,.shift]).disabled(unavailable)
                Button("Find in PDF…") { workspace.searchRequest = SearchRequest(document:workspace.selectedID) }
                    .keyboardShortcut("f").disabled(unavailable || workspace.selected.flatMap { workspace.store?.pdfURL(for:$0) } == nil)
                Divider()
                ManagementActions(model: workspace, items: workspace.visible.filter { workspace.selectionIDs.contains($0.id) }, shortcuts: true).disabled(unavailable)
                Divider()
                Button("Verify Citations in Current View…") { workspace.citationAudit = IdentificationRequest(items:workspace.visible) }
                    .disabled(unavailable || workspace.scope == .deleted || workspace.visible.isEmpty)
                Button("Identify and Repair Current View…") {
                    workspace.identificationRequest = IdentificationRequest(items:workspace.visible)
                }.disabled(unavailable || workspace.visible.isEmpty)
                Button("Authorize & Auto-Match Current View…") {
                    workspace.batchCitation = BatchCitationRequest(items: workspace.visible)
                }.disabled(unavailable || workspace.scope == .deleted || workspace.visible.isEmpty)
                Divider()
                ExportActions(model: workspace).disabled(unavailable)
                Divider()
                Button("Select Obsidian Vault…") { workspace.chooseVault() }.disabled(unavailable)
                Button("Edit Note Template…") { workspace.showTemplate = true }.disabled(unavailable)
            }
            SidebarCommands()
        }
    }
    private var unavailable: Bool { workspace.store == nil || workspace.busy || workspace.editor != nil || workspace.batch != nil || workspace.lookupItem != nil || workspace.repair != nil || workspace.batchCitation != nil || workspace.showTemplate }
}

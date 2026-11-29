import SwiftUI

@main
struct ResearchLibraryApp: App {
    @StateObject private var workspace = Workspace()
    var body: some Scene {
        Window("ResearchLibrary", id: "library") {
            LibraryWindow(model: workspace)
                .frame(minWidth: 880, minHeight: 520)
                .onAppear { workspace.start() }
        }
        .defaultSize(width: 1200, height: 760)
        .commands {
            CommandGroup(after: .newItem) {
                Button("New Reference…") { workspace.edit() }
                    .keyboardShortcut("n").disabled(unavailable)
                Button("Import PDF…") { workspace.importPDF() }
                    .keyboardShortcut("i").disabled(unavailable)
                Button("Import Folder…") { workspace.importFolder() }.disabled(unavailable)
                Divider()
                Button("Last Import Results…") { workspace.batch = workspace.lastBatch }
                    .disabled(unavailable || workspace.lastBatch == nil)
                Button("New Temporary Library") { workspace.temporaryLibrary() }
                    .disabled(workspace.busy || workspace.editor != nil || workspace.batch != nil)
                Button("Choose Library Folder…") { workspace.chooseLibrary() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(workspace.busy || workspace.editor != nil || workspace.batch != nil)
            }
            CommandMenu("References") {
                ExportActions(model: workspace).disabled(unavailable)
                Divider()
                Button("Select Obsidian Vault…") { workspace.chooseVault() }.disabled(unavailable)
                Button("Edit Note Template…") { workspace.showTemplate = true }.disabled(unavailable)
            }
            SidebarCommands()
        }
    }
    private var unavailable: Bool { workspace.store == nil || workspace.busy || workspace.editor != nil || workspace.batch != nil }
}

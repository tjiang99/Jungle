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
                Divider()
                Button("Choose Library Folder…") { workspace.chooseLibrary() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(workspace.busy || workspace.editor != nil)
            }
            SidebarCommands()
        }
    }
    private var unavailable: Bool { workspace.store == nil || workspace.busy || workspace.editor != nil }
}

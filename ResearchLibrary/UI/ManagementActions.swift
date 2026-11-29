import SwiftUI

struct CollectionBranch: Identifiable {
    let path: String
    var id: String { path }
    var name: String { path.components(separatedBy: "/").last ?? path }
    var children: [CollectionBranch]?

    static func roots(_ paths: [String]) -> [Self] {
        var children: [String: Set<String>] = [:]
        for path in paths {
            var parent = ""
            for component in path.split(separator: "/") {
                let child = parent.isEmpty ? String(component) : parent + "/" + component
                children[parent, default: []].insert(child)
                parent = child
            }
        }
        func branches(_ path: String) -> [Self]? {
            children[path]?.sorted().map { CollectionBranch(path: $0, children: branches($0)) }
        }
        return branches("") ?? []
    }
}

struct ManagementActions: View {
    @ObservedObject var model: Workspace
    let items: [Material]
    var shortcuts = false
    var body: some View {
        Group {
            if model.scope == .deleted {
                Button("Restore to Library") { model.manage(items, .restore) }
                    .keyboardShortcut(shortcuts ? KeyboardShortcut("r", modifiers: [.command, .shift]) : nil)
                Button("Delete Permanently…", role: .destructive) { model.purgeSelection = items }
            } else {
                if let item = items.first, items.count == 1 {
                    if let url = model.store?.pdfURL(for: item) {
                        Button("Open PDF in Default App") {
                            if !NSWorkspace.shared.open(url) { model.message = "macOS could not open the managed PDF." }
                        }
                        Button("Reveal PDF in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }
                    if PublicIdentifier(item.metadata) != nil {
                        Button("Fetch Metadata…") { model.lookupItem = item }
                    }
                    Button("Copy BibTeX") { model.copyBib(item) }
                    if let url = URL(string: item.metadata[.website]), ["http","https"].contains(url.scheme?.lowercased()), url.host != nil {
                        Button("Copy Website Link") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(url.absoluteString, forType: .string)
                        }
                    }
                    Divider()
                }
                if case .collection(let name) = model.scope {
                    Button("Remove from This Collection") { model.manage(items, .removeFromCollection(name)) }
                }
                Button("Move to Recently Deleted") { model.manage(items, .trash) }
                    .keyboardShortcut(shortcuts ? KeyboardShortcut(.delete, modifiers: .command) : nil)
            }
        }.disabled(items.isEmpty || model.busy)
    }
}

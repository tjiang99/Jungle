import SwiftUI

struct RecoverySheet: View {
    @ObservedObject var model: Workspace
    @State private var backups: [BackupEntry] = []
    @State private var chosen: String?
    @State private var status = ""
    @State private var working = false
    private func reload() { do { backups = try LibraryBackup.choices() } catch { status = error.localizedDescription } }
    private func chooseBackup() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Inspect Backup"
        panel.message = "Choose the saved library folder containing library.sqlite and its managed PDFs."
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do {
            let entry = try LibraryBackup.describe(folder)
            if !backups.contains(where:{ $0.id == entry.id }) { backups.insert(entry,at:0) }
            chosen = entry.id
            status = "Selected " + folder.path
        } catch { status = error.localizedDescription }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Library backup and restore").font(.title2.bold())
            if let store = model.store { Text("Active library").font(.headline); Text(store.root.path).textSelection(.enabled) }
            Text("Backups include catalog records and managed PDFs. Indexed PDFs and Obsidian notes stay in their original folders. Restoring opens a new working copy.")
            Button("Back Up Now") {
                guard let store = model.store else { return }; working = true
                Task {
                    defer { working = false }; do { let url = try await store.makeBackup(); reload(); chosen = try LibraryBackup.describe(url).id; status = "Backup verified." }
                    catch { status = error.localizedDescription }
                }
            }.disabled(model.store == nil)
            Button("Choose Backup Folder…",action:chooseBackup)
            List(backups, selection: $chosen) { b in
                VStack(alignment: .leading) {
                    Text(b.url.lastPathComponent + " · " + String(b.count) + " records")
                    Text(b.created.formatted() + " · " + (b.catalog ?? "Earlier schema")).font(.caption).foregroundStyle(.secondary)
                }.tag(b.id)
            }
            Text(status).font(.callout).textSelection(.enabled)
            HStack { Button("Close") { model.showRecovery = false }.keyboardShortcut(.cancelAction); Spacer()
                Button("Restore as New Working Library") {
                    guard let selected = backups.first(where: { $0.id == chosen }) else { status = "Select an available backup."; return }; working = true
                    Task {
                        defer { working = false }
                        do {
                            let target = try await Task.detached { try LibraryBackup.restore(selected) }.value
                            model.showRecovery = false; model.open(target, remember: true, allowUpgrade: true)
                        } catch { status = error.localizedDescription }
                    }
                }.disabled(chosen == nil)
            }
        }.padding(18).frame(minWidth: 520, minHeight: 440).disabled(working).onAppear { reload() }
    }
}
extension Workspace {
    func setLookupPermission(_ items: [Material], _ allowed: Bool) {
        lookupGrant = []
        performIndexWork { store in try await store.setPublicLookup(items, allowed: allowed) }
    }
}
extension Workspace {
    func exportReview() {
        guard let store, !busy else { return }
        let panel = NSSavePanel(); panel.nameFieldStringValue = "Jungle review.json"; panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let target = panel.url else { return }
        busy = true
        Task { defer { busy = false }; do {
            let rows = try await store.reviewLibrary()
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
            try encoder.encode(rows).write(to:target,options:.atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            message = "Saved review for " + String(rows.count) + " materials."
        } catch { message = error.localizedDescription } }
    }
}

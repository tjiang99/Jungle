import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let jungleSelection = UTType(exportedAs: "org.researchlibrary.material-selection", conformingTo: .data)
}

struct MaterialDrag: Codable, Transferable {
    let session: UUID
    let catalog: String?
    let ids: [UUID]
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .jungleSelection)
    }
}

extension Workspace {
    func dragPayload(_ id: UUID) -> MaterialDrag {
        let ids = selectionIDs.contains(id) ? selectionIDs : [id]
        return MaterialDrag(session: dragSession, catalog: catalogID, ids: Array(ids))
    }

    func acceptDrop(_ payloads: [MaterialDrag], to target: Scope) -> Bool {
        guard !busy, catalogID != nil, !payloads.isEmpty,
              payloads.allSatisfy({ $0.session == dragSession && $0.catalog == catalogID }) else { return false }
        let ids = Set(payloads.flatMap(\.ids))
        let items = records.filter { !$0.deleted && ids.contains($0.id) }
        guard !items.isEmpty, items.count == ids.count else { return false }
        return organize(items, to: target)
    }

    @discardableResult
    func organize(_ items: [Material], to target: Scope) -> Bool {
        switch target {
        case .type(let name):
            changeMaterialType(items, to: name)
        case .collection(let name):
            performIndexWork { store in
                try await store.addCollection(name, to: items)
            }
        case .physical(let root, let path):
            performIndexWork { store in
                self.syncStatus = "Checking \(items.count) selected…"
                defer { self.syncStatus = nil }
                let moves = try await store.planMoves(items, to: root, directory: path)
                var failures = [String]()
                for (offset, move) in moves.enumerated() {
                    self.syncStatus = "Moving \(offset + 1) of \(moves.count)…"
                    do {
                        try await store.beginMove(move)
                        try await store.finishMove(move.document)
                    } catch {
                        failures.append((move.destination as NSString).lastPathComponent + ": " + error.localizedDescription)
                    }
                }
                self.noteProblems = try await store.reconcileNotes(createMissing: false)
                if !failures.isEmpty { self.message = failures.joined(separator: "\n") }
            }
        default: return false
        }
        return true
    }
}

struct MaterialDrop: ViewModifier {
    @ObservedObject var model: Workspace
    let target: Scope
    @State private var hovering = false

    @ViewBuilder func body(content: Content) -> some View {
        switch target {
        case .collection, .type, .physical:
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .background(hovering ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 4))
                .dropDestination(for: MaterialDrag.self) { payloads, _ in model.acceptDrop(payloads, to: target) }
                    isTargeted: { hovering = $0 }
        default: content
        }
    }
}

struct MoveDestinationSheet: View {
    @ObservedObject var model: Workspace
    let items: [Material]
    @Environment(\.dismiss) private var dismiss
    @State private var target: Scope?
    private var collections: [String] {
        Set(model.records.filter { !$0.deleted }.flatMap(\.metadata.collections)).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Organize \(items.count) " + (items.count == 1 ? "material" : "materials")).font(.title2.bold())
            List(selection: $target) {
                Section("Move PDF to folder") {
                    ForEach(model.folderRoots) { root in
                        ForEach([""] + root.directories.filter { !$0.isEmpty }, id: \.self) { path in
                            Label(root.url.lastPathComponent + (path.isEmpty ? "" : "/" + path), systemImage: "folder")
                                .tag(Scope.physical(root.id, path))
                        }
                    }
                    if model.folderRoots.isEmpty { Text("Add a Finder folder to move PDFs into it.").foregroundStyle(.secondary) }
                }
                Section("Add to virtual collection") {
                    ForEach(collections, id: \.self) { name in Label(name, systemImage: "rectangle.stack").tag(Scope.collection(name)) }
                    if collections.isEmpty { Text("No virtual collections").foregroundStyle(.secondary) }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(actionTitle) {
                    if let target { dismiss(); model.organize(items, to: target) }
                }.keyboardShortcut(.defaultAction).disabled(target == nil)
            }
        }.padding().frame(minWidth: 420, minHeight: 350)
    }

    private var actionTitle: String {
        if case .collection = target { return "Add to Collection" }
        return "Move to Folder"
    }
}

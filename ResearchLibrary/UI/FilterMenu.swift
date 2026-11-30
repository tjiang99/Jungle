import SwiftUI

enum LibraryAttention: String, CaseIterable {
    case unclassified = "Unclassified", authorization = "Awaiting public lookup permission"
    case failed = "Lookup failed", title = "Check local title", missing = "Missing PDF", note = "No linked note", restricted = "Potentially private"
    func includes(_ item: Material, missingPDFs: Set<UUID> = [], noteIssues: Set<UUID> = []) -> Bool {
        switch self {
        case .unclassified: return item.metadata.kind == .unclassified
        case .authorization: return !PublicIdentifier.isInternalMetadata(item.metadata) && BibTeX.assess(item).status == .notAuthorized
        case .failed: return BibTeX.assess(item).status == .lookupFailed
        case .title: return item.usesFilename || item.metadata.pendingFields?.contains("title") == true
        case .missing: return missingPDFs.contains(item.id) || (item.location.map { $0.state != .present } ?? (item.pdfPath == nil))
        case .note: return item.metadata[.notePath].isEmpty || noteIssues.contains(item.id)
        case .restricted: return item.metadata.identification?.disposition == .potentiallyPrivate
        }
    }
}

struct CatalogFilters: Equatable {
    var attention: LibraryAttention?
    var type: String?
    var reading: String?
    var collection: String?
    var tag: String?
    func includes(_ item: Material, missingPDFs: Set<UUID> = [], noteIssues: Set<UUID> = []) -> Bool {
        (attention?.includes(item,missingPDFs:missingPDFs,noteIssues:noteIssues) ?? true) && (type == nil || type == item.metadata.typeName)
            && (reading == nil || reading == item.reading.rawValue)
            && (collection.map { Scope.collection($0).includes(item) } ?? true)
            && (tag.map(item.metadata.tags.contains) ?? true)
    }
}

struct FilterMenu: View {
    @ObservedObject var model: Workspace
    var body: some View {
        Menu {
            picker("Material type", choices: model.scopeCounts.keys.compactMap { if case .type(let name) = $0 { return name }; return nil }, selection: $model.filters.type)
            picker("Reading status", choices: ReadingState.allCases.map(\.rawValue), selection: $model.filters.reading)
            picker("Collection", choices: model.scopeCounts.keys.compactMap { if case .collection(let name) = $0 { return name }; return nil }, selection: $model.filters.collection)
            picker("Tag", choices: model.scopeCounts.keys.compactMap { if case .tag(let name) = $0 { return name }; return nil }, selection: $model.filters.tag)
            Menu("Library checks") {
                Picker("Library checks", selection: $model.filters.attention) {
                    Text("Any").tag(LibraryAttention?.none)
                    ForEach(LibraryAttention.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }.pickerStyle(.inline).labelsHidden()
            }
            Divider()
            Button("Clear Filters") { model.filters = CatalogFilters() }
        } label: {
            Image(systemName: model.filters == CatalogFilters() ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }.menuStyle(.borderlessButton).fixedSize().help("Filter materials").accessibilityLabel("Filter materials")
    }
    private func picker(_ title: String, choices: [String], selection: Binding<String?>) -> some View {
        Menu(title) {
            Picker(title, selection: selection) {
                Text("Any").tag(String?.none)
                ForEach(choices.sorted(), id: \.self) { value in Text(value).tag(Optional(value)) }
            }.pickerStyle(.inline).labelsHidden()
        }
    }
}

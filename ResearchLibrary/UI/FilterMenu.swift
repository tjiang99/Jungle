import SwiftUI

struct CatalogFilters: Equatable {
    var type: String?
    var reading: String?
    var collection: String?
    var tag: String?
    func includes(_ item: Material) -> Bool {
        (type == nil || type == item.metadata.typeName)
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

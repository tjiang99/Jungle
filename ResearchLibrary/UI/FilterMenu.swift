import SwiftUI

enum LibraryAttention: String, CaseIterable {
    case unclassified = "Unclassified", authorization = "Awaiting public lookup permission"
    case failed = "Lookup failed", title = "Check local title", missing = "Missing PDF", note = "No linked note", restricted = "Potentially private"
    func includes(_ item: Material, missingPDFs: Set<UUID> = [], noteIssues: Set<UUID> = []) -> Bool {
        if item.metadata.workflow == .slides && self != .missing { return false }
        if item.approvedAsIs && [.authorization, .failed, .title].contains(self) { return false }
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
    var cdsOnly = false

    var isEmpty: Bool {
        attention == nil && type == nil && reading == nil && collection == nil && tag == nil && !cdsOnly
    }

    func includes(_ item: Material, missingPDFs: Set<UUID> = [], noteIssues: Set<UUID> = []) -> Bool {
        (attention?.includes(item, missingPDFs: missingPDFs, noteIssues: noteIssues) ?? true)
            && (type == nil || type == item.metadata.typeName)
            && (reading == nil || reading == item.reading.rawValue)
            && (collection.map { Scope.collection($0).includes(item) } ?? true)
            && (tag.map(item.metadata.tags.contains) ?? true)
            && (!cdsOnly || item.metadata.cdsRecordURL != nil)
    }
}

struct ContextualFilterBar: View {
    @ObservedObject var model: Workspace

    private var hasActiveFilterOrSearch: Bool {
        !model.filters.isEmpty || !model.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    filterPill(title: "Type", activeValue: model.filters.type, symbol: "doc.text", identifier: "filterType") {
                        Button { model.filters.type = nil } label: {
                            if model.filters.type == nil { Label("Any Material Type", systemImage: "checkmark") }
                            else { Text("Any Material Type") }
                        }
                        if !model.scopedTypeCounts.isEmpty {
                            Divider()
                            ForEach(model.scopedTypeCounts, id: \.name) { entry in
                                Button { model.filters.type = entry.name } label: {
                                    let label = "\(entry.name) (\(entry.count))"
                                    if model.filters.type == entry.name { Label(label, systemImage: "checkmark") }
                                    else { Text(label) }
                                }
                            }
                        }
                    }

                    filterPill(title: "Repository", activeValue: model.filters.cdsOnly ? "CDS" : nil,
                               symbol: "building.columns", identifier: "filterRepository") {
                        Button("Any Repository") { model.filters.cdsOnly = false }
                        Button("CERN Document Server") { model.filters.cdsOnly = true }
                    }
                    filterPill(title: "Status", activeValue: model.filters.reading, symbol: "book", identifier: "filterReading") {
                        Button { model.filters.reading = nil } label: {
                            if model.filters.reading == nil { Label("Any Reading Status", systemImage: "checkmark") }
                            else { Text("Any Reading Status") }
                        }
                        Divider()
                        ForEach(model.scopedReadingCounts, id: \.state) { entry in
                            Button { model.filters.reading = entry.state.rawValue } label: {
                                let label = "\(entry.state.rawValue) (\(entry.count))"
                                if model.filters.reading == entry.state.rawValue { Label(label, systemImage: "checkmark") }
                                else { Text(label) }
                            }
                        }
                    }

                    if !model.scopedTagCounts.isEmpty || model.filters.tag != nil {
                        filterPill(title: "Tag", activeValue: model.filters.tag.map { "#\($0)" }, symbol: "tag", identifier: "filterTag") {
                            Button { model.filters.tag = nil } label: {
                                if model.filters.tag == nil { Label("Any Tag", systemImage: "checkmark") }
                                else { Text("Any Tag") }
                            }
                            Divider()
                            ForEach(model.scopedTagCounts, id: \.name) { entry in
                                Button { model.filters.tag = entry.name } label: {
                                    let label = "\(entry.name) (\(entry.count))"
                                    if model.filters.tag == entry.name { Label(label, systemImage: "checkmark") }
                                    else { Text(label) }
                                }
                            }
                        }
                    }

                    filterPill(title: "Checks", activeValue: model.filters.attention?.rawValue, symbol: "checklist", identifier: "filterChecks") {
                        Button { model.filters.attention = nil } label: {
                            if model.filters.attention == nil { Label("Any Check", systemImage: "checkmark") }
                            else { Text("Any Check") }
                        }
                        Divider()
                        ForEach(model.scopedAttentionCounts, id: \.attention) { entry in
                            Button { model.filters.attention = entry.attention } label: {
                                let label = "\(entry.attention.rawValue) (\(entry.count))"
                                if model.filters.attention == entry.attention { Label(label, systemImage: "checkmark") }
                                else { Text(label) }
                            }
                        }
                    }
                }
                .padding(.vertical, 1)
            }

            if hasActiveFilterOrSearch {
                Button {
                    model.filters = CatalogFilters()
                    model.search = ""
                } label: {
                    Label("Reset", systemImage: "xmark.circle.fill")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .fixedSize()
                .help("Clear all active filters and search")
                .accessibilityIdentifier("resetFilters")
            }
        }
    }

    private func filterPill<Content: View>(
        title: String,
        activeValue: String?,
        symbol: String,
        identifier: String,
        @ViewBuilder menuContent: () -> Content
    ) -> some View {
        let active = activeValue != nil
        return Menu {
            menuContent()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.caption2)
                    .accessibilityHidden(true)
                Text(activeValue ?? title)
                    .lineLimit(1)
            }
            .font(.caption.weight(active ? .semibold : .medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                active ? Color.accentColor.opacity(0.16) : Color(nsColor: .quaternaryLabelColor).opacity(0.16),
                in: Capsule()
            )
            .overlay(
                Capsule().stroke(active ? Color.accentColor.opacity(0.45) : Color.secondary.opacity(0.20), lineWidth: 1)
            )
            .foregroundStyle(active ? Color.accentColor : Color.primary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(active ? "\(title): \(activeValue!)" : "Filter by \(title.lowercased())")
        .accessibilityLabel(active ? "\(title), \(activeValue!)" : title)
        .accessibilityIdentifier(identifier)
    }
}

struct FilterMenu: View {
    @ObservedObject var model: Workspace
    var body: some View {
        Menu {
            picker("Material type", choices: model.scopedTypeCounts.map(\.name), selection: $model.filters.type)
            Toggle("CERN Document Server", isOn: $model.filters.cdsOnly)
            picker("Reading status", choices: ReadingState.allCases.map(\.rawValue), selection: $model.filters.reading)
            if !model.scopedTagCounts.isEmpty || model.filters.tag != nil {
                picker("Tag", choices: model.scopedTagCounts.map(\.name), selection: $model.filters.tag)
            }
            Menu("Library checks") {
                Picker("Library checks", selection: $model.filters.attention) {
                    Text("Any").tag(LibraryAttention?.none)
                    ForEach(LibraryAttention.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }.pickerStyle(.inline).labelsHidden()
            }
            Divider()
            Button("Clear Filters") { model.filters = CatalogFilters() }
        } label: {
            Image(systemName: model.filters.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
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

struct CustomMaterialTypeSheet: View {
    @ObservedObject var model: Workspace
    let request: CustomTypeRequest
    @State private var name: String = ""

    init(model: Workspace, request: CustomTypeRequest) {
        self.model = model
        self.request = request
        let existing = Set(request.items.map(\.metadata.typeName))
        if existing.count == 1, let single = existing.first, MaterialType(rawValue: single) == nil {
            _name = State(initialValue: single)
        }
    }

    private var trimmed: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Custom Material Type").font(.title3.bold())
            Text(request.items.count == 1
                 ? "Assign a custom material type to “\(request.items[0].displayTitle)”."
                 : "Assign a custom material type to \(request.items.count) selected materials.")
                .font(.callout).foregroundStyle(.secondary).lineLimit(2)

            TextField("e.g., Detector memo, White paper, Dataset", text: $name)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("customMaterialTypeField")

            if !model.customMaterialTypes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Existing custom types").font(.caption).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(model.customMaterialTypes, id: \.self) { existing in
                                Button(existing) { name = existing }
                                    .buttonStyle(.bordered).controlSize(.small)
                            }
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { model.customTypeRequest = nil }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    let target = trimmed
                    model.customTypeRequest = nil
                    model.changeMaterialType(request.items, to: target)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(trimmed.isEmpty)
                .accessibilityIdentifier("applyCustomMaterialType")
            }
        }
        .padding(18)
        .frame(width: 420)
    }
}

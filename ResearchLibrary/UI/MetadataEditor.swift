import SwiftUI

struct MetadataEditor: View {
    @ObservedObject var model: Workspace
    let session: EditorSession
    @State private var metadata: Metadata
    @State private var reading: ReadingState
    @State private var keepPending: Set<String>
    @State private var authors: String
    @State private var collections: String
    @State private var tags: String
    @State private var section = "Reference"

    init(model: Workspace, session: EditorSession) {
        self.model = model
        self.session = session
        _metadata = State(initialValue: session.metadata)
        _keepPending = State(initialValue: session.record?.metadata.pendingFields ?? [])
        _reading = State(initialValue: session.record?.reading ?? .unread)
        _authors = State(initialValue: session.metadata.authors.joined(separator: "\n"))
        _collections = State(initialValue: session.metadata.collections.joined(separator: "\n"))
        _tags = State(initialValue: session.metadata.tags.joined(separator: "\n"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: session.draft == nil ? "square.and.pencil" : "doc.viewfinder")
                    .font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.draft != nil ? "Review PDF" : (session.record == nil ? "New reference" : "Edit metadata")).font(.title2.bold())
                    if let draft = session.draft {
                        Text("\(draft.originalName) · \(draft.extraction.pageCount) pages").lineLimit(1).foregroundStyle(.secondary)
                    }
                }
            }.padding(16)
            Divider()
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Picker("Fields", selection: $section) {
                        ForEach(sections, id: \.self) { Text($0) }
                    }.pickerStyle(.segmented).labelsHidden().padding(14)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 11) {
                            switch section {
                            case "Reference":
                                Picker("Category", selection: Binding(get: { metadata.category }, set: { newCategory in
                                    metadata[.category] = newCategory.rawValue
                                    if !newCategory.types.contains(metadata[.type]) { metadata[.type] = "" }
                                })) { ForEach(Category.allCases) { Text($0.rawValue).tag($0) } }
                                field(.title)
                                if metadata.category == .analysis {
                                    lines("Short summary", value: binding(.summary))
                                    field(.noteID)
                                    field(.revisionLabel)
                                    field(.documentDate)
                                    field(.website)
                                } else {
                                lines("Authors", value: $authors, hint: "One author per line", source: session.metadata.origins["authors"])
                                field(.collaboration)
                                }
                                HStack(alignment: .top) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        caption("Material type")
                                        Picker("Material type", selection: binding(.type)) {
                                            Text("Unspecified").tag("")
                                            ForEach(metadata.category.types, id: \.self) { Text($0) }
                                        }.labelsHidden()
                                    }
                                    field(.year).frame(width: 92)
                                }
                                if metadata.category == .publications { field(.doi); field(.arxiv) }
                                if metadata.category == .other { field(.website) }
                            case "Overview":
                                if metadata.category != .analysis { lines("Short summary", value: binding(.summary), height: 90) }
                                lines("Abstract / extracted overview", value: binding(.abstract), source: metadata.origins["abstract"], height: 120)
                            case "Publication":
                                field(.journal)
                                HStack { field(.volume); field(.issue) }
                                field(.pages)
                                field(.inspire)
                                field(.website)
                                lines("Abstract", value: binding(.abstract), height: 98)
                            case "Review":
                                Text("Checked fields will be saved as confirmed.").font(.caption).foregroundStyle(.secondary)
                                Button("Confirm all fields") { keepPending.removeAll() }
                                ForEach(metadata.populatedKeys.sorted(), id: \.self) { key in
                                    Toggle(isOn: Binding(get: { !keepPending.contains(key) }, set: { checked in
                                        if checked { keepPending.remove(key) } else { keepPending.insert(key) }
                                    })) {
                                        VStack(alignment: .leading) {
                                            Text(Field(rawValue: key)?.label ?? key.capitalized)
                                            Text(metadata.origins[key]?.rawValue ?? "Source unrecorded").font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            case "Citation":
                                citationFields
                            default:
                                if metadata.category != .publications {
                                    DisclosureGroup("Optional citation") { citationFields }
                                }
                                Picker("Reading status", selection: $reading) {
                                    ForEach(ReadingState.allCases) { Text($0.rawValue).tag($0) }
                                }
                                lines("Collections", value: $collections, hint: "One collection per line")
                                lines("Tags", value: $tags, hint: "One tag per line")
                            }
                        }.padding(.horizontal, 16).padding(.bottom, 16)
                    }
                }.frame(maxWidth: .infinity)
                if let draft = session.draft {
                    Divider()
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Opening pages", systemImage: "text.alignleft").font(.headline)
                        Text("Suggestions come from first-page text. PDF attributes are labelled separately.")
                            .font(.caption).foregroundStyle(.secondary)
                        Divider()
                        ScrollView {
                            let text = draft.extraction.openingText
                            Text(text.isEmpty ? "No selectable text. Enter the available details manually." : text)
                                .font(.system(.callout, design: .serif)).lineSpacing(3).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.padding(14).frame(width: 244).background(Color(nsColor: .controlBackgroundColor))
                }
            }
            if session.record?.verified == false {
                HStack {
                    Text("Awaiting metadata review").foregroundStyle(.secondary)
                    Spacer()
                    Button("Confirm All and Save") { keepPending = []; save() }
                }.font(.callout).padding(.horizontal, 14)
            }
            if !session.matches.isEmpty {
                Text("Possible identifier match: " + model.records.filter { session.matches.contains($0.id) }.map(\.displayTitle).joined(separator: " · "))
                    .font(.callout).padding(.horizontal, 14).lineLimit(2)
            }
            Divider()
            HStack {
                if let error = model.editingError { Text(error).font(.callout).foregroundStyle(.red) }
                Spacer()
                Button("Cancel") { model.editor = nil }.keyboardShortcut(.cancelAction)
                Button(session.record == nil ? "Save Reference" : "Save Changes") { save() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).accessibilityIdentifier("saveMetadata")
            }.padding(14)
        }
        .frame(width: session.draft == nil ? 500 : 730, height: 562)
        .disabled(model.busy)
    }

    @ViewBuilder private var citationFields: some View {
        field(.citationKey)
        lines("BibTeX", value: binding(.bibtex), height: 150, monospaced: true)
        if var item = session.record {
            Button("Generate from saved metadata") {
                do {
                    item.metadata[.citationKey] = metadata[.citationKey]
                    item.metadata[.bibtex] = ""
                    let generated = try BibTeX.entry(for: item)
                    metadata[.bibtex] = generated.source
                    metadata[.citationKey] = generated.key
                    keepPending.subtract(["bibtex", "citationKey"])
                } catch { model.editingError = error.localizedDescription }
            }.disabled(!metadata[.bibtex].isEmpty)
            Button("Copy entry") {
                do {
                    _ = try BibTeX.key(in: metadata[.bibtex])
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(metadata[.bibtex], forType: .string)
                } catch { model.editingError = error.localizedDescription }
            }.disabled(metadata[.bibtex].isEmpty)
        }
    }
    private var sections: [String] {
        metadata.category == .publications ? ["Reference", "Publication", "Overview", "Citation", "Organize", "Review"] : ["Reference", "Overview", "Organize", "Review"]
    }

    private func binding(_ field: Field) -> Binding<String> {
        Binding(get: { metadata[field] }, set: { metadata[field] = $0 })
    }

    private func caption(_ title: String, source: Origin? = nil, hint: String? = nil) -> some View {
        HStack(spacing: 6) {
            Text(title).fontWeight(.medium)
            Spacer()
            if let info = source?.rawValue ?? hint {
                Text(info).font(.caption).foregroundStyle(.secondary)
            }
        }.font(.callout)
    }

    private func field(_ key: Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            caption(key.label, source: metadata[key] == session.metadata[key] ? session.metadata.origins[key.rawValue] : .manual)
            TextField(key.label, text: binding(key)).labelsHidden().textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("field-\(key.rawValue)")
        }
    }

    private func lines(_ title: String, value: Binding<String>, hint: String? = nil, source: Origin? = nil,
                       height: CGFloat = 47, monospaced: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            caption(title, source: source, hint: hint)
            TextEditor(text: value)
                .font(monospaced ? .system(.body, design: .monospaced) : .body)
                .padding(3).frame(height: height).background(Color(nsColor: .textBackgroundColor))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(.quaternary))
                .accessibilityLabel(title)
        }
    }

    private func save() {
        if !metadata[.year].isEmpty, metadata[.year].range(of: #"^[0-9]{4}$"#, options: .regularExpression) == nil {
            model.editingError = "Enter a four-digit year or leave it blank."
            section = "Reference"
            return
        }
        func entries(_ text: String) -> [String] {
            text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        metadata.authors = entries(authors)
        metadata.collections = NSOrderedSet(array: entries(collections)).array.compactMap { $0 as? String }
        metadata.tags = NSOrderedSet(array: entries(tags)).array.compactMap { $0 as? String }
        metadata.pendingFields = keepPending.intersection(metadata.populatedKeys)
        model.save(session, metadata, reading)
    }
}

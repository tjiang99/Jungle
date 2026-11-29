import SwiftUI

struct MetadataEditor: View {
    @ObservedObject var model: Workspace
    let session: EditorSession
    @State private var metadata: Metadata
    @State private var reading: ReadingState
    @State private var authors: String
    @State private var collections: String
    @State private var tags: String
    @State private var section = "Reference"

    init(model: Workspace, session: EditorSession) {
        self.model = model
        self.session = session
        _metadata = State(initialValue: session.metadata)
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
                        ForEach(["Reference", "Publication", "Citation", "Organize"], id: \.self) { Text($0) }
                    }.pickerStyle(.segmented).labelsHidden().padding(14)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 11) {
                            switch section {
                            case "Reference":
                                field(.title)
                                lines("Authors", value: $authors, hint: "One author per line", source: session.metadata.origins["authors"])
                                field(.collaboration)
                                HStack(alignment: .top) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        caption("Material type")
                                        Picker("Material type", selection: binding(.type)) {
                                            Text("Unspecified").tag("")
                                            ForEach(Metadata.materialTypes, id: \.self) { Text($0) }
                                        }.labelsHidden()
                                    }
                                    field(.year).frame(width: 92)
                                }
                                field(.doi)
                                field(.arxiv)
                            case "Publication":
                                field(.journal)
                                HStack { field(.volume); field(.issue) }
                                field(.pages)
                                field(.inspire)
                                field(.website)
                                lines("Abstract", value: binding(.abstract), height: 98)
                            case "Citation":
                                field(.citationKey)
                                lines("BibTeX", value: binding(.bibtex), height: 200, monospaced: true)
                            default:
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
        model.save(session, metadata, reading)
    }
}

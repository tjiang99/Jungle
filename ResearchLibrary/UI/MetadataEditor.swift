import SwiftUI

struct MetadataEditor: View {
    @ObservedObject var model: Workspace
    let session: EditorSession
    @State private var metadata: Metadata
    @State private var reading: ReadingState
    private var keepPending: Set<String> {
        get { metadata.pendingFields ?? [] }
        nonmutating set { metadata.pendingFields = newValue }
    }
    @State private var authors: String
    @State private var collections: String
    @State private var tags: String
    @State private var generatedSource: String?
    @State private var customType = false
    @State private var section = "Reference"
    @State private var autoMatchAfterSave = false

    init(model: Workspace, session: EditorSession) {
        self.model = model
        self.session = session
        _section = State(initialValue: model.editorSection)
        _metadata = State(initialValue: session.metadata)
        _reading = State(initialValue: session.record?.reading ?? .unread)
        _authors = State(initialValue: session.metadata.authors.joined(separator: "\n"))
        _collections = State(initialValue: session.metadata.collections.joined(separator: "\n"))
        _tags = State(initialValue: session.metadata.tags.joined(separator: "\n"))
    }

    @State private var compactPage = "Fields"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: session.draft == nil ? "square.and.pencil" : "doc.viewfinder")
                    .font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.draft != nil ? "Review PDF" : (session.record == nil ? "New reference" : "Edit metadata")).font(.title2.bold())
                    if let evidence = session.evidence {
                        Text("\(session.draft?.originalName ?? session.record?.originalName ?? "PDF") · \(evidence.pageCount) \(evidence.pageCount == 1 ? "page" : "pages")").lineLimit(1).foregroundStyle(.secondary)
                    }
                }
            }.padding(16)
            Divider()
            GeometryReader { bounds in
                if let evidence = session.evidence, bounds.size.width >= 680 {
                    HSplitView {
                        form.frame(minWidth: 342, maxWidth: .infinity)
                        openingPages(evidence).frame(minWidth: 208, idealWidth: bounds.size.width * 0.37, maxWidth: .infinity)
                    }
                } else if let evidence = session.evidence {
                    VStack(spacing: 0) {
                        Picker("Review panel", selection: $compactPage) {
                            Text("Fields").tag("Fields")
                            Text("Opening pages").tag("Opening pages")
                        }.pickerStyle(.segmented).labelsHidden().padding(10)
                        if compactPage == "Fields" { form } else { openingPages(evidence) }
                    }
                } else { form }
            }
            if session.record?.verified == false && session.record?.approvedAsIs != true && metadata.workflow != .slides {
                HStack {
                    Text("Awaiting metadata review").foregroundStyle(.secondary)
                    Spacer()
                    Button("Confirm All and Save") {
                        keepPending = []
                        let required = ["title", "type", "authors", "year", "noteID"]
                        let absent = required.filter { key in
                            if key == "type" { return metadata.kind == .unclassified }
                            if key == "authors" { return authors.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && metadata[.collaboration].isEmpty }
                            return metadata.fields[key, default: ""].isEmpty
                        }
                        metadata.acknowledgedMissing = (metadata.acknowledgedMissing ?? []).subtracting(required).union(absent)
                        save()
                    }.help("Accept the current metadata, including required fields left unknown.")
                }.font(.callout).padding(.horizontal, 14)
            }
            if !session.matches.isEmpty {
                Text("Possible identifier match: " + model.records.filter { session.matches.contains($0.id) }.map(\.displayTitle).joined(separator: " · "))
                    .font(.callout).padding(.horizontal, 14).lineLimit(2)
            }
            if session.record?.approvedAsIs != true && metadata.workflow == .reference && !PublicIdentifier.isInternalMetadata(metadata) && metadata[.bibtex].isEmpty {
                Toggle("Authorize public lookup & auto-match after saving", isOn: $autoMatchAfterSave)
                    .font(.callout)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .accessibilityIdentifier("autoMatchAfterSave")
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
        .frame(minWidth: 360, idealWidth: session.evidence == nil ? 520 : 731, maxWidth: .infinity,
               minHeight: 340, idealHeight: 557, maxHeight: .infinity)
        .disabled(model.busy)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("Fields", selection: $section) {
                ForEach(sections, id: \.self) { Text($0) }
            }.pickerStyle(.menu).accessibilityIdentifier("editorFields").padding(.horizontal, 16).padding(.vertical, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    switch section {
                    case "Reference":
                        typePicker
                        field(.title)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Supports inline TeX math (for example, $\\Lambda_b^0 \\to \\eta_c(1S)pK^-$).")
                                .font(.caption2).foregroundStyle(.secondary)
                            if ScientificText.hasMathMarkup(metadata[.title]) || metadata[.title].contains("$") {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Rendered preview").font(.caption2).foregroundStyle(.secondary)
                                    ScientificTitle(value: metadata[.title], size: 15)
                                        .font(.headline)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(7)
                                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                                        .accessibilityIdentifier("editorTitlePreview")
                                    if let err = ScientificText.validateTeX(metadata[.title]) {
                                        Label(err + " Editable source preserved.", systemImage: "exclamationmark.triangle")
                                            .font(.caption).foregroundStyle(.orange)
                                            .accessibilityIdentifier("editorTitleTeXWarning")
                                    }
                                }
                            }
                            HStack(spacing: 10) {
                                if metadata.workflow != .slides && !metadata[.sourceTitle].isEmpty && metadata[.title] != metadata[.sourceTitle] {
                                    Button("Restore Provider Title") {
                                        metadata[.title] = metadata[.sourceTitle]
                                        keepPending.remove("title")
                                    }.controlSize(.small)
                                }
                                if let extracted = session.evidence?.metadata[.title], !extracted.isEmpty, metadata[.title] != extracted {
                                    Button("Reset to Extracted Title") {
                                        metadata[.title] = extracted
                                    }.controlSize(.small)
                                }
                            }
                        }
                        if metadata.workflow != .slides, let candidates = session.evidence?.metadata.titleCandidates ?? metadata.titleCandidates, !candidates.isEmpty {
                            DisclosureGroup("Title candidates") {
                                ForEach(candidates) { c in
                                    Button { metadata[.title] = c.text; keepPending.remove("title") } label: {
                                        VStack(alignment: .leading) {
                                            ScientificTitle(value: c.text, size: 13)
                                            Text(c.provenance).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }.buttonStyle(.link)
                                }
                            }
                        }
                        if metadata.workflow == .analysis {
                            lines("Authors (optional)", value: $authors, hint: "One name per line")
                        } else {
                            let people = [.lecture, .presentation, .slides].contains(metadata.kind) ? "Authors / speakers" : "Authors"
                            lines(people, value: $authors, hint: "One name per line", source: session.metadata.origins["authors"])
                        }
                        if metadata.workflow == .analysis {
                            ForEach([Field.noteID, .revisionLabel, .documentDate, .cdsRecord]) { field($0) }
                        } else { ForEach(metadata.kind.specificFields) { field($0) } }
                        if metadata.kind == .unclassified && metadata.category == .publications {
                            field(.doi)
                            field(.arxiv)
                        }
                    case "Abstract":
                        MarkdownField(label: "Abstract", source: Binding(get: { metadata[.abstract] }, set: { metadata.editAbstract($0) }))
                    case "Publication":
                        field(.cdsRecord)
                        field(.publicationDate)
                        field(.publicationReference)
                        field(.arxivSubmitted)
                        field(.affiliation)
                        field(.journal)
                        field(.doi)
                        field(.arxiv)
                        HStack { field(.volume); field(.issue) }
                        field(.pages)
                        field(.inspire)
                        field(.reportNumber)
                        field(.pdfVersion)
                        field(.publicationStatus)
                        field(.website)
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
                        if metadata.workflow == .analysis {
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
        }
    }

    private func openingPages(_ evidence: Extraction) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Opening pages", systemImage: "text.alignleft").font(.headline)
            Text(evidence.ocrPages.isEmpty ? "PDF text from the opening pages." :
                    "Includes on-device OCR from " + (evidence.ocrPages.count == 1 ? "page " : "pages ") + evidence.ocrPages.map(String.init).joined(separator: ", ") + ".")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            ScrollView {
                let text = evidence.openingText
                Text(text.isEmpty ? "No readable opening-page text found. Review the PDF in the reader." : text)
                    .font(.system(.callout, design: .serif)).lineSpacing(3).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color(nsColor: .controlBackgroundColor))

    }
    @ViewBuilder private var citationFields: some View {
        field(.citationKey)
        lines("BibTeX", value: Binding(get: { metadata[.bibtex] }, set: { newValue in
            metadata[.bibtex] = newValue
            if let parsedKey = try? BibTeX.key(in: newValue) {
                metadata[.citationKey] = parsedKey
                keepPending.subtract(["bibtex", "citationKey"])
            }
        }), height: 150, monospaced: true)
        if !metadata[.bibtex].isEmpty {
            if let key = try? BibTeX.key(in: metadata[.bibtex]) {
                if let warn = BibTeX.fieldWarning(in: metadata[.bibtex]) {
                    Label(warn, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                } else {
                    Label("Valid BibTeX entry · key “\(key)”", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.green)
                }
            } else {
                Label("Invalid BibTeX syntax — check entry type, key, braces and commas.", systemImage: "xmark.octagon").font(.caption).foregroundStyle(.red)
            }
        }
        if var item = session.record {
            HStack(spacing: 10) {
                if metadata[.bibtex].isEmpty {
                    Button("Generate from saved metadata") {
                        do {
                            item.metadata[.citationKey] = metadata[.citationKey]
                            item.metadata[.bibtex] = ""
                            let generated = try BibTeX.entry(for: item)
                            metadata[.bibtex] = generated.source
                            generatedSource = generated.source
                            metadata[.citationKey] = generated.key
                            keepPending.subtract(["bibtex", "citationKey"])
                        } catch { model.editingError = error.localizedDescription }
                    }
                }
                Button("Copy entry") {
                    do {
                        _ = try BibTeX.key(in: metadata[.bibtex])
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(metadata[.bibtex], forType: .string)
                    } catch { model.editingError = error.localizedDescription }
                }.disabled(metadata[.bibtex].isEmpty)
            }
        }
    }
    private var sections: [String] {
        if metadata.workflow == .slides { return ["Reference", "Organize"] }
        return metadata.workflow == .analysis ? (section == "Citation" ? ["Reference", "Abstract", "Citation", "Organize", "Review"] : ["Reference", "Abstract", "Organize", "Review"]) : ["Reference", "Publication", "Abstract", "Citation", "Organize", "Review"]
    }

    private var typePicker: some View {
        VStack(alignment: .leading, spacing: 5) {
            Picker("Material type", selection: Binding(get: {
                customType || MaterialType(rawValue: metadata.typeName) == nil ? "Custom…" : metadata.typeName
            }, set: { value in
                if value == "Custom…" {
                    customType = true
                    let wasAnalysis = metadata.workflow == .analysis || metadata.kind == .analysis || metadata.category == .analysis
                    metadata[.type] = ""
                    metadata[.category] = Category.other.rawValue
                    if metadata.workflowOverride == .analysis { metadata.workflowOverride = nil }
                    if wasAnalysis { metadata.publicLookupAllowed = false }
                } else {
                    customType = false
                    metadata.setManualMaterialType(value)
                }
                keepPending.remove("type")
                keepPending.remove("category")
            })) {
                ForEach(MaterialType.allCases) { Text($0.rawValue).tag($0.rawValue) }
                Text("Custom…").tag("Custom…")
            }
            .accessibilityIdentifier("editorMaterialTypePicker")
            if customType || MaterialType(rawValue: metadata.typeName) == nil {
                TextField("Custom type", text: Binding(
                    get: { metadata[.type] },
                    set: { newValue in
                        let wasAnalysis = metadata.workflow == .analysis || metadata.kind == .analysis || metadata.category == .analysis
                        metadata[.type] = newValue
                        metadata[.category] = (MaterialType.legacy(newValue.trimmingCharacters(in: .whitespacesAndNewlines))?.category ?? .other).rawValue
                        if metadata.workflowOverride == .analysis { metadata.workflowOverride = nil }
                        if wasAnalysis { metadata.publicLookupAllowed = false }
                    }
                ))
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("editorCustomTypeField")
            }
        }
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
            TextField(key.label, text: binding(key), axis: .vertical).lineLimit(1...5).labelsHidden().textFieldStyle(.roundedBorder)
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
        if !metadata[.cdsRecord].isEmpty && metadata[.cdsRecord] != session.metadata[.cdsRecord] && Metadata.cdsURL(metadata[.cdsRecord]) == nil {
            model.editingError = "Enter the CERN Document Server record URL."
            section = metadata.workflow == .analysis ? "Reference" : "Publication"
            return
        }
        if metadata.workflow != .slides, !metadata[.year].isEmpty, metadata[.year].range(of: #"^[0-9]{4}$"#, options: .regularExpression) == nil {
            model.editingError = "Enter a four-digit year or leave it blank."
            section = "Reference"
            return
        }
        func entries(_ text: String) -> [String] {
            text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        metadata.authors = entries(authors)
        if metadata.workflow == .slides {
            if metadata.authors != session.metadata.authors { keepPending.remove("authors") }
            if metadata[.title] != session.metadata[.title] { keepPending.remove("title") }
        }
        metadata.collections = NSOrderedSet(array: entries(collections)).array.compactMap { $0 as? String }
        metadata.tags = NSOrderedSet(array: entries(tags)).array.compactMap { $0 as? String }
        if metadata[.type] != session.metadata[.type] {
            metadata.setManualMaterialType(metadata[.type])
        }
        metadata.pendingFields = keepPending.intersection(metadata.populatedKeys)
        let shouldAutoMatch = autoMatchAfterSave && metadata.workflow == .reference && !PublicIdentifier.isInternalMetadata(metadata) && metadata[.bibtex].isEmpty
        if shouldAutoMatch {
            metadata.publicLookupAllowed = true
        }
        model.save(session, metadata, reading, generatedCitation: generatedSource == metadata[.bibtex], autoMatchAfterSave: shouldAutoMatch)
    }
}

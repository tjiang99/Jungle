import SwiftUI
import PDFKit

struct MaterialDetail: View {
    @ObservedObject var model: Workspace
    let item: Material
    let url: URL?
    @State private var tab: String

    init(model: Workspace, item: Material, url: URL?) {
        self.model = model
        self.item = item
        self.url = url
        _tab = State(initialValue: url == nil ? "Metadata" : "PDF")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Label(item.metadata.typeName,
                          systemImage: "doc.text").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                    Menu {
                        ForEach(ReadingState.allCases) { status in
                            Button { model.changeState(item, to: status) } label: {
                                if status == item.reading { Label(status.rawValue, systemImage: "checkmark") }
                                else { Text(status.rawValue) }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: item.reading.symbol).accessibilityHidden(true)
                            Text(item.reading.rawValue)
                        }
                    }
                    .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Reading status, \(item.reading.rawValue)").accessibilityIdentifier("readingMenu")
                }
                ScientificTitle(value: item.displayTitle, size: 20).help(item.displayTitle).font(.title2.weight(.semibold)).lineLimit(3).textSelection(.enabled)
                if item.usesFilename { Text("Unverified filename · review the title").font(.caption).foregroundStyle(.secondary) }
                let byline = (item.metadata.authors + [item.metadata[.year]]).filter { !$0.isEmpty }.joined(separator: " · ")
                if !byline.isEmpty { Text(byline).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                if !item.metadata[.summary].isEmpty {
                    Text(item.metadata[.summary]).lineLimit(3).textSelection(.enabled)
                }
                if let site = URL(string: item.metadata[.website]), ["https","http"].contains(site.scheme?.lowercased() ?? ""), site.host != nil {
                    Link("Original website", destination: site)
                }
                if !item.metadata[.notePath].isEmpty {
                    Button { model.openNote(item) } label: { Label(item.metadata[.notePath], systemImage: "doc.text") }.buttonStyle(.link)
                }
                HStack {
                    Picker("View", selection: $tab) {
                        ForEach(item.metadata.kind == .analysis ? ["PDF", "Metadata"] : ["PDF", "Metadata", "Citation"], id: \.self) { Text($0) }
                    }.pickerStyle(.menu).labelsHidden().accessibilityIdentifier("detailTab")
                    Spacer()
                    Menu {
                        if !item.metadata[.notePath].isEmpty { Button("Open Linked Note") { model.openNote(item) } }
                        if item.location != nil {
                            Button("Create Mirrored Note") { model.noteAction(item, .create) }
                            Button("Link Existing Note…") { model.chooseNote(item) }
                            Button("Update Managed Properties") { model.noteAction(item, .refresh) }
                        } else {
                        Button("Link Existing Note…") { model.linkNote(item, create: false) }
                        Button("Create Note from Template…") { model.linkNote(item, create: true) }
                        }
                    } label: { Label("Note", systemImage: "link") }.fixedSize().accessibilityIdentifier("noteActions")
                    Button { model.edit(item) } label: { Label("Edit", systemImage: "pencil") }
                        .help("Edit metadata").accessibilityIdentifier("editMetadata")
                }.padding(.top, 5)
            }.padding(16)
            Divider()
            switch tab {
            case "PDF":
                if let url { PDFReader(url: url, preferences: model.preferences, recordID: item.id) }
                else { ContentUnavailableView("No PDF attached", systemImage: "doc") }
            case "Citation":
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            information(.citationKey)
                            Spacer()
                            Button("Copy BibTeX") { model.copyBib(item) }
                        }
                        Text(BibTeX.status(item)).font(.headline)
                        if let warning = BibTeX.fieldWarning(in: item.metadata[.bibtex]) { Text(warning).font(.callout) }
                        ViewThatFits(in: .horizontal) {
                            HStack { citationActions }
                            VStack(alignment: .leading) { citationActions }
                        }
                        if !item.metadata[.bibtex].isEmpty { Text(item.metadata[.bibtex]).font(.system(.body, design: .monospaced)) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(18).textSelection(.enabled)
                }
            default:
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        RepairActions(model: model, items: [item])
                        if !PublicIdentifier.options(item.metadata, includePending: true).isEmpty {
                            Button("Fetch Metadata…") { model.bibOnly = false; model.lookupItem = item }.accessibilityIdentifier("fetchMetadata")
                        }
                        information(.title)
                        if !item.metadata.authors.isEmpty { value("Authors", item.metadata.authors.joined(separator: "\n")) }
                        ForEach(metadataFields) {
                            if !item.metadata[$0].isEmpty { information($0) }
                        }
                        if !item.metadata.collections.isEmpty { value("Collections", item.metadata.collections.joined(separator: ", ")) }
                        if !item.metadata.tags.isEmpty { value("Tags", item.metadata.tags.joined(separator: ", ")) }
                        if !item.metadata[.notePath].isEmpty { information(.vault); information(.notePath) }
                        if let location = item.location { value("Finder path", location.relative); value("Indexed PDF", location.state.rawValue.capitalized) }
                        if let name = item.originalName { value("Imported file", name) }
                        value("Added", item.imported.formatted())
                        value("Modified", item.modified.formatted())
                        value("Metadata review", item.reviewReasons.isEmpty ? "Required fields reviewed" : item.reviewReasons.joined(separator: "\n"))
                        value("Citation", BibTeX.status(item))
                        value("PDF", url == nil ? "Unavailable" : "Available")
                        value("Obsidian", item.metadata[.notePath].isEmpty ? "No linked note" : item.metadata[.notePath])
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(18).textSelection(.enabled)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: item.metadata.category) { _, category in
            if category != .publications && tab == "Citation" { tab = "Metadata" }
        }
    }

    @ViewBuilder private var citationActions: some View {
        Button("Fetch BibTeX…") { model.bibOnly = true; model.lookupItem = item }
            .disabled(PublicIdentifier.options(item.metadata, includePending: true).isEmpty)
        Button("Generate BibTeX…") { model.repair = RepairRequest(items: [item], mode: .generate) }.disabled(!item.metadata[.bibtex].isEmpty)
        Button("Edit BibTeX…") { model.edit(item, section: "Citation") }
        Button("Export BibTeX…") { model.exportBib(.selection) }
    }
    private var metadataFields: [Field] {
        let details: [Field] = [.publicationStatus, .pdfVersion, .reportNumber, .publicationReference, .publicationDate, .affiliation, .collaboration, .contributorText, .journal, .volume, .issue, .pages, .doi, .arxiv, .arxivSubmitted, .inspire, .summary, .abstract]
        return (item.metadata.kind.specificFields + details).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
    private func information(_ field: Field) -> some View {
        let label = [field.label, item.metadata.origins[field.rawValue]?.rawValue,
                     item.metadata.pendingFields?.contains(field.rawValue) == true ? "Needs review" : nil].compactMap { $0 }.joined(separator: " · ")
        return value(label, item.metadata[field].isEmpty ? "—" : item.metadata[field])
    }
    private func value(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(text)
        }
    }
}

private struct PDFReader: View {
    let url: URL
    let preferences: UserDefaults
    let recordID: UUID
    private var pageKey: String { "lastPDFPage." + recordID.uuidString }
    @State private var document: PDFDocument?
    @State private var failed = false
    @State private var reader = PDFView()
    @State private var page = 1
    var body: some View {
        Group {
            if let document {
                VStack(spacing: 0) {
                    NativePDF(reader: reader, document: document, initialPage: preferences.integer(forKey: pageKey))
                    Divider()
                    HStack(spacing: 12) {
                        Button { reader.goToPreviousPage(nil) } label: { Image(systemName: "chevron.left") }
                            .disabled(page <= 1).accessibilityLabel("Previous page")
                        Text("Page \(page) of \(document.pageCount)").monospacedDigit().accessibilityIdentifier("pageCounter")
                        Button { reader.goToNextPage(nil) } label: { Image(systemName: "chevron.right") }
                            .disabled(page >= document.pageCount).accessibilityLabel("Next page")
                        Spacer()
                        Button { reader.zoomOut(nil) } label: { Image(systemName: "minus.magnifyingglass") }.accessibilityLabel("Zoom out")
                        Button { reader.autoScales = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.accessibilityLabel("Fit page")
                        Button { reader.zoomIn(nil) } label: { Image(systemName: "plus.magnifyingglass") }.accessibilityLabel("Zoom in")
                    }.buttonStyle(.borderless).font(.caption).padding(.horizontal, 14).padding(.vertical, 8)
                }
            } else if failed {
                ContentUnavailableView("PDF unavailable", systemImage: "doc.badge.ellipsis",
                                       description: Text("The managed file is missing, locked or unreadable."))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url) {
            let result = await Task.detached(priority: .userInitiated) { PDFDocument(url: url) }.value
            guard !Task.isCancelled else { return }
            if let result, !result.isLocked, result.pageCount > 0 { document = result }
            else { failed = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .PDFViewPageChanged, object: reader)) { _ in
            if let doc = reader.document, let current = reader.currentPage {
                let index = doc.index(for: current)
                guard (0..<doc.pageCount).contains(index) else { return }
                page = index + 1
                preferences.set(index, forKey: pageKey)
            }
        }
    }
}

private struct NativePDF: NSViewRepresentable {
    let reader: PDFView
    let document: PDFDocument
    let initialPage: Int
    func makeNSView(context: Context) -> PDFView {
        reader.displayMode = .singlePageContinuous
        reader.displaysPageBreaks = true
        reader.document = document
        reader.autoScales = true
        if let target = document.page(at: max(0, min(initialPage, document.pageCount - 1))) { reader.go(to: target) }
        return reader
    }
    func updateNSView(_ nsView: PDFView, context: Context) {}
}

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
        _tab = State(initialValue: item.pdfPath == nil ? "Metadata" : "PDF")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Label(item.metadata[.type].isEmpty ? "Reference" : item.metadata[.type],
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
                Text(item.displayTitle).font(.title2.weight(.semibold)).lineLimit(3).textSelection(.enabled)
                let byline = (item.metadata.authors + [item.metadata[.year]]).filter { !$0.isEmpty }.joined(separator: " · ")
                if !byline.isEmpty { Text(byline).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                HStack {
                    Picker("View", selection: $tab) {
                        ForEach(["PDF", "Metadata", "Citation"], id: \.self) { Text($0) }
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                    Button { model.edit(item) } label: { Label("Edit", systemImage: "pencil") }
                        .help("Edit metadata").accessibilityIdentifier("editMetadata")
                }.padding(.top, 5)
            }.padding(16)
            Divider()
            switch tab {
            case "PDF":
                if let url { PDFReader(url: url) }
                else { ContentUnavailableView("No PDF attached", systemImage: "doc") }
            case "Citation":
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        information(.citationKey)
                        Text("BibTeX").font(.headline)
                        if item.metadata[.bibtex].isEmpty { Text("No BibTeX entry").foregroundStyle(.secondary) }
                        else { Text(item.metadata[.bibtex]).font(.system(.body, design: .monospaced)) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(18).textSelection(.enabled)
                }
            default:
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        if !item.metadata.authors.isEmpty { value("Authors", item.metadata.authors.joined(separator: "\n")) }
                        ForEach([Field.collaboration, .year, .journal, .volume, .issue, .pages, .doi, .arxiv, .inspire, .website, .abstract]) {
                            if !item.metadata[$0].isEmpty { information($0) }
                        }
                        if !item.metadata.collections.isEmpty { value("Collections", item.metadata.collections.joined(separator: ", ")) }
                        if !item.metadata.tags.isEmpty { value("Tags", item.metadata.tags.joined(separator: ", ")) }
                        if !item.metadata[.notePath].isEmpty { information(.vault); information(.notePath) }
                        if let name = item.originalName { value("Imported file", name) }
                        value("Added", item.imported.formatted())
                        value("Modified", item.modified.formatted())
                        value("Metadata review", item.verified ? "Reviewed by user" : "Awaiting review")
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(18).textSelection(.enabled)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func information(_ field: Field) -> some View {
        value(field.label, item.metadata[field].isEmpty ? "—" : item.metadata[field])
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
    @State private var document: PDFDocument?
    @State private var failed = false
    @State private var reader = PDFView()
    @State private var page = 1
    var body: some View {
        Group {
            if let document {
                VStack(spacing: 0) {
                    NativePDF(reader: reader, document: document)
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
            if let doc = reader.document, let current = reader.currentPage { page = doc.index(for: current) + 1 }
        }
    }
}

private struct NativePDF: NSViewRepresentable {
    let reader: PDFView
    let document: PDFDocument
    func makeNSView(context: Context) -> PDFView {
        reader.displayMode = .singlePageContinuous
        reader.displaysPageBreaks = true
        reader.document = document
        reader.autoScales = true
        return reader
    }
    func updateNSView(_ nsView: PDFView, context: Context) {}
}

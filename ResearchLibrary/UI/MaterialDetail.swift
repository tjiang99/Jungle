import SwiftUI
import PDFKit

struct MaterialDetail: View {
    @ObservedObject var model: Workspace
    let item: Material
    let url: URL?
    @State private var tab: String
    @State private var localPDFEvidence = ""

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
                    Menu {
                        ForEach(MaterialType.allCases) { kind in
                            Button { model.changeMaterialType([item], to: kind.rawValue) } label: {
                                if kind.rawValue == item.metadata.typeName { Label(kind.rawValue, systemImage: "checkmark") }
                                else { Text(kind.rawValue) }
                            }
                        }
                        if !model.customMaterialTypes.isEmpty {
                            Divider()
                            ForEach(model.customMaterialTypes, id: \.self) { custom in
                                Button { model.changeMaterialType([item], to: custom) } label: {
                                    if custom == item.metadata.typeName { Label(custom, systemImage: "checkmark") }
                                    else { Text(custom) }
                                }
                            }
                        }
                        Divider()
                        Button("Custom Material Type…") { model.customTypeRequest = CustomTypeRequest(items: [item]) }
                        if item.pdfPath != nil || item.location != nil {
                            Button("Reclassify from PDF…") { model.repair = RepairRequest(items: [item], mode: .classification) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: materialTypeSymbol(item.metadata.kind)).accessibilityHidden(true)
                            Text(item.metadata.typeName)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(item.metadata.kind == .unclassified ? .orange : .secondary)
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help("Change material type")
                    .accessibilityLabel("Material type, \(item.metadata.typeName)")
                    .accessibilityIdentifier("materialTypeMenu")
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
                ScientificTitle(value: item.displayTitle, size: 20).help(ScientificText.plainUnicode(item.displayTitle)).font(.title2.weight(.semibold)).lineLimit(3).textSelection(.enabled)
                if item.metadata.workflow != .slides && item.usesFilename { Text("Filename fallback · check the printed title").font(.caption).foregroundStyle(.secondary) }
                else if item.metadata.workflow == .analysis && item.metadata.pendingFields?.contains("title") == true {
                    Label("Printed title awaiting confirmation", systemImage:"text.magnifyingglass").font(.caption).foregroundStyle(.secondary)
                }
                let byline = (item.metadata.authors + (item.metadata.workflow == .slides ? [] : [item.metadata[.year]])).filter { !$0.isEmpty }.joined(separator: " · ")
                if !byline.isEmpty { Text(byline).font(.callout).foregroundStyle(.secondary).lineLimit(2) }

                if item.metadata.workflow != .slides, let site = URL(string: item.metadata[.website]), ["https","http"].contains(site.scheme?.lowercased() ?? ""), site.host != nil {
                    Link("Original website", destination: site)
                }
                if !item.metadata[.notePath].isEmpty {
                    Button { model.openNote(item) } label: { Label(item.metadata[.notePath], systemImage: "doc.text") }.buttonStyle(.link)
                }
                ViewThatFits(in:.horizontal) {
                    detailActions.labelStyle(.titleAndIcon)
                    detailActions.labelStyle(.iconOnly)
                }.padding(.top, 5)
            }.padding(16)
            Divider()
            switch tab {
            case "PDF":
                if let url { PDFReader(url: url, preferences: model.preferences, recordID: item.id, savedTitle: item.metadata[.title], sourceTitle: item.metadata[.sourceTitle], titleCandidates: item.metadata.titleCandidates ?? [], target:model.readerTarget, didJump: { token in
                    if model.readerTarget?.token == token { model.readerTarget = nil }
                }, find: { model.searchRequest = SearchRequest(document:item.id) }, recognize: { page in
                    guard let index = model.textIndex, let store = model.store else { return }
                    Task {
                        do {
                            try await Task.detached(priority:.userInitiated) { try index.recognizePage(page,item:item,store:store) }.value
                            model.refreshTextIndex()
                        } catch { model.message = error.localizedDescription }
                    }
                }) { title in model.performIndexWork { try await $0.confirmTitle(title, for: item) } } }
                else { ContentUnavailableView("No PDF attached", systemImage: "doc") }
            case "Abstract":
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Text("Abstract").font(.headline)
                        Spacer()
                        Button(item.metadata[.abstract].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Add Abstract…" : "Edit Abstract…") {
                            model.edit(item, section: "Abstract")
                        }
                        .accessibilityIdentifier("editAbstract")
                    }
                    if item.metadata[.abstract].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ContentUnavailableView("No abstract recorded", systemImage: "text.alignleft",
                                               description: Text("Add an abstract in Edit Metadata or retrieve one from a public bibliography provider."))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        MarkdownPreview(source: item.metadata[.abstract]).frame(maxHeight: .infinity)
                    }
                }.padding(14)
            case "Citation":
                ScrollView {
                    let isMatching = model.matchingIDs.contains(item.id)
                    let assessment = BibTeX.displayAssessment(item, isMatching: isMatching)
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .center, spacing: 8) {
                            HStack(spacing: 5) {
                                if isMatching {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: assessment.status.symbol)
                                }
                                Text(assessment.status.rawValue)
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(citationColor(assessment.status).opacity(0.14), in: Capsule())
                            .foregroundStyle(citationColor(assessment.status))
                            .accessibilityIdentifier("citationTabStatus")
                            Spacer()
                            Button("Copy BibTeX") { model.copyBib(item) }
                                .accessibilityIdentifier("copyBibTeX")
                                .disabled(!assessment.isExportable && item.metadata[.bibtex].isEmpty && (try? BibTeX.entry(for: item)) == nil)
                                .help(assessment.isExportable ? "Copy BibTeX entry to clipboard" : "Find a reference online, generate local BibTeX, or enter BibTeX manually first.")
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(assessment.summary).font(.headline)
                            Text(assessment.detail).font(.callout).foregroundStyle(.secondary)
                            if !assessment.nextAction.isEmpty && assessment.status != .ready && assessment.status != .notRequired && assessment.status != .matching {
                                Text("Next step: " + assessment.nextAction).font(.callout)
                                if item.metadata.kind == .publicNote || (item.metadata.kind == .report && item.metadata.cdsRecordURL != nil) {
                                    Text("For a public note, use Edit BibTeX to paste the CERN report citation. Check the authors, year, institution and report number. A journal or DOI is optional.")
                                        .font(.callout)
                                }
                            }
                        }
                        LocalReviewAction(model: model, item: item)
                        ForEach(assessment.warnings, id: \.self) { warning in
                            Label(warning, systemImage: "exclamationmark.triangle")
                                .font(.callout).foregroundStyle(.orange)
                        }
                        if assessment.status == .needsReview && !assessment.pendingCandidates.isEmpty {
                            sideBySideReviewPanel(assessment)
                        }
                        if !item.metadata[.citationKey].isEmpty {
                            information(.citationKey)
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack { citationActions(assessment) }
                            VStack(alignment: .leading) { citationActions(assessment) }
                        }
                        if let evidence = item.metadata.providerEvidence {
                            let visibleKeys = evidence.keys.filter { $0 != "Pending candidates JSON" }.sorted()
                            if !visibleKeys.isEmpty {
                                DisclosureGroup("Provider sources and provenance") {
                                    VStack(alignment: .leading, spacing: 8) {
                                        ForEach(visibleKeys, id: \.self) { key in
                                            if key.hasSuffix("JSON") || key.hasSuffix("XML") || key.hasSuffix("BibTeX") {
                                                Button("Copy " + key) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(evidence[key] ?? "", forType: .string) }
                                            } else { Text(key + ": " + (evidence[key] ?? "")).font(.caption) }
                                        }
                                    }
                                }
                            }
                        }
                        if !item.metadata[.bibtex].isEmpty {
                            Text(item.metadata[.bibtex])
                                .font(.system(.body, design: .monospaced))
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                                .accessibilityIdentifier("savedBibTeXText")
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(18).textSelection(.enabled)
                }
                .clipped()
                .task(id: item.id) {
                    guard let url else { localPDFEvidence = ""; return }
                    localPDFEvidence = await Task.detached { EditionEvidence.read(url) }.value
                }
            default:
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        if item.metadata.workflow != .slides { RepairActions(model: model, items: [item]) }
                        if !PublicIdentifier.isInternalMetadata(item.metadata) {
                            Button("Find Reference Online…") { model.lookupItem = item }
                                .accessibilityIdentifier("fetchMetadata")
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            let typeCaption = ["Material type", item.metadata.origins["type"]?.rawValue,
                                               item.metadata.workflow != .slides && !item.approvedAsIs && item.metadata.pendingFields?.contains("type") == true ? "Needs review" : nil]
                                .compactMap { $0 }.joined(separator: " · ")
                            Text(typeCaption).font(.caption).foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                Text(item.metadata.typeName)
                                Menu("Change…") {
                                    ForEach(MaterialType.allCases) { kind in
                                        Button { model.changeMaterialType([item], to: kind.rawValue) } label: {
                                            if kind.rawValue == item.metadata.typeName { Label(kind.rawValue, systemImage: "checkmark") }
                                            else { Text(kind.rawValue) }
                                        }
                                    }
                                    Divider()
                                    Button("Custom Material Type…") { model.customTypeRequest = CustomTypeRequest(items: [item]) }
                                }
                                .menuStyle(.borderlessButton).fixedSize()
                                .accessibilityIdentifier("metadataTabChangeType")
                            }
                        }
                        if item.metadata.workflow == .slides {
                            value("Title", item.displayTitle)
                            if !item.metadata.authors.isEmpty { value("Authors / speakers", item.metadata.authors.joined(separator: "\n")) }
                        } else {
                            if let record = item.metadata.cdsRecordURL {
                                Link("CERN Document Server record", destination: record)
                                if item.metadata[.journal].isEmpty && item.metadata[.publicationStatus].isEmpty {
                                    value("Journal publication", "Unconfirmed")
                                }
                            }
                            scientificInformation(.title)
                            if !item.metadata[.sourceTitle].isEmpty { scientificInformation(.sourceTitle) }
                            if !item.metadata[.abstract].isEmpty {
                                Text("Abstract").font(.headline)
                                MarkdownPreview(source: item.metadata[.abstract]).frame(height: 185)
                            }
                            if !item.metadata.authors.isEmpty { value("Authors", item.metadata.authors.joined(separator: "\n")) }
                            ForEach(metadataFields) {
                                if ![Field.abstract, .summary].contains($0) && !item.metadata[$0].isEmpty { information($0) }
                            }
                        }
                        if !item.metadata.collections.isEmpty { value("Collections", item.metadata.collections.joined(separator: ", ")) }
                        if !item.metadata.tags.isEmpty { value("Tags", item.metadata.tags.joined(separator: ", ")) }
                        if !item.metadata[.notePath].isEmpty { information(.vault); information(.notePath) }
                        if let location = item.location { value("Finder path", location.relative); value("Indexed PDF", location.state.rawValue.capitalized) }
                        if let name = item.originalName { value("Imported file", name) }
                        value("Added", item.imported.formatted())
                        value("Modified", item.modified.formatted())
                        if item.approvedAsIs {
                            value("Metadata review", "Approved as is on this Mac")
                        } else if item.metadata.workflow != .slides {
                            value("Metadata review", item.reviewReasons.isEmpty ? "Required fields reviewed" : item.reviewReasons.joined(separator: "\n"))
                            value("Citation", BibTeX.status(item))
                        }
                        value("PDF", url == nil ? "Unavailable" : "Available")
                        value("Obsidian", item.metadata[.notePath].isEmpty ? "No linked note" : item.metadata[.notePath])
                        if item.metadata.workflow != .slides && !item.metadata[.summary].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            DisclosureGroup("Legacy saved summary (read-only)") {
                                Text(item.metadata[.summary]).font(.callout).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                            }.font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(18).textSelection(.enabled)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: model.readerTarget, initial:true) { _, target in
            guard let target, target.document == item.id else { return }
            tab = target.page > 0 ? "PDF" : "Metadata"
        }
        .onChange(of: availableTabs) { _, tabs in
            if !tabs.contains(tab) { tab = "Metadata" }
        }
    }

    private var availableTabs: [String] {
        if item.metadata.workflow == .slides { return ["PDF", "Metadata"] }
        if item.metadata.workflow == .analysis && item.metadata[.bibtex].isEmpty { return ["PDF", "Abstract", "Metadata"] }
        return ["PDF", "Abstract", "Metadata", "Citation"]
    }

    private var detailActions: some View {
        HStack(spacing: 8) {
            Picker("View", selection: $tab) {
                ForEach(availableTabs, id: \.self) { Text($0) }
            }.pickerStyle(.menu).labelsHidden().fixedSize().accessibilityIdentifier("detailTab")
            let isMatching = model.matchingIDs.contains(item.id)
            let assessment = BibTeX.displayAssessment(item, isMatching: isMatching)
            if item.metadata.workflow == .reference {
                Button {
                    tab = "Citation"
                } label: {
                    HStack(spacing: 4) {
                        if isMatching {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: assessment.status.symbol)
                        }
                        Text(assessment.status.rawValue).lineLimit(1)
                    }
                    .font(.caption.weight(.medium))
                    .fixedSize()
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(citationColor(assessment.status).opacity(0.14), in: Capsule())
                    .foregroundStyle(citationColor(assessment.status))
                }
                .buttonStyle(.plain)
                .help(assessment.nextAction.isEmpty ? assessment.detail : assessment.summary + " — " + assessment.nextAction)
                .accessibilityIdentifier("citationStatusBadge")
            }
            Spacer(minLength: 4)
            if !PublicIdentifier.isInternalMetadata(item.metadata) {
            Button { model.lookupItem = item } label: { Label("Find Online…", systemImage: "magnifyingglass") }
                .fixedSize()
                .help("Find Reference Online…").accessibilityIdentifier("findReferenceOnline")
            }
            Menu {
                if !item.metadata[.notePath].isEmpty { Button("Open Linked Note") { model.openNote(item) } }
                if model.connection != nil {
                    Button("Create Note") { model.createConnectedNote(item) }
                    Button("Link Existing Note…") { model.linkConnectedNote(item) }
                    if !item.metadata[.notePath].isEmpty { Button("Reveal Note in Finder") { model.revealConnectedNote(item) } }
                } else if let location = item.location, !ResearchRoot.isIndividual(location.rootID) {
                    Button("Create Mirrored Note") { model.noteAction(item, .create) }
                    Button("Link Existing Note…") { model.chooseNote(item) }
                    Button("Update Managed Properties") { model.noteAction(item, .refresh) }
                } else {
                Button("Link Existing Note…") { model.linkNote(item, create: false) }
                Button("Create Note from Template…") { model.linkNote(item, create: true) }
                }
                Divider()
                Button("Connect Obsidian…") { model.showConnection = true }
            } label: { Label("Note", systemImage: "link") }.fixedSize().accessibilityIdentifier("noteActions")
            Button { model.edit(item) } label: { Label("Edit", systemImage: "pencil") }
                .fixedSize()
                .help("Edit metadata").accessibilityIdentifier("editMetadata")
        }
    }

    @ViewBuilder private func sideBySideReviewPanel(_ assessment: CitationAssessment) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Compare Local PDF Evidence vs. Proposed Online Metadata")
                .font(.headline)
                .accessibilityIdentifier("sideBySideReviewHeader")
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Local PDF Evidence", systemImage: "doc.text").font(.subheadline.weight(.semibold))
                    Divider()
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Title").font(.caption2).foregroundStyle(.secondary)
                        ScientificTitle(value: item.displayTitle, size: 11).font(.caption)
                    }
                    let creators = !item.metadata.authors.isEmpty ? item.metadata.authors.joined(separator: "; ") : item.metadata[.collaboration]
                    if !creators.isEmpty { evidenceRow("Authors / Collab", creators) }
                    if !item.metadata[.year].isEmpty { evidenceRow("Year", item.metadata[.year]) }
                    if !item.metadata[.edition].isEmpty { evidenceRow("Edition", item.metadata[.edition]) }
                    if !item.metadata[.doi].isEmpty { evidenceRow("DOI", item.metadata[.doi]) }
                    if !item.metadata[.arxiv].isEmpty { evidenceRow("arXiv", item.metadata[.arxiv]) }
                    if !item.metadata[.isbn].isEmpty { evidenceRow("ISBN", item.metadata[.isbn]) }
                    if !item.metadata[.reportNumber].isEmpty { evidenceRow("Report No.", item.metadata[.reportNumber]) }
                    if !item.metadata[.pdfVersion].isEmpty { evidenceRow("Local PDF Version", item.metadata[.pdfVersion]) }
                    if !localPDFEvidence.isEmpty {
                        Divider()
                        Text("Opening & Colophon Excerpt").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        ScrollView {
                            Text(localPDFEvidence).font(.caption2).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(maxHeight: 130)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))

                VStack(alignment: .leading, spacing: 6) {
                    Label("Proposed Online Candidates (\(assessment.pendingCandidates.count))", systemImage: "globe")
                        .font(.subheadline.weight(.semibold))
                    Divider()
                    ForEach(assessment.pendingCandidates.prefix(4)) { cand in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                ScientificTitle(value: cand.title, size: 12).font(.callout.weight(.semibold)).lineLimit(2)
                                Spacer(minLength: 4)
                                Button("Accept") {
                                    model.acceptPendingCandidate(cand, for: item)
                                }
                                .buttonStyle(.borderedProminent).controlSize(.small)
                                .fixedSize()
                                .accessibilityIdentifier("acceptCandidate-" + cand.id)
                            }
                            let creators = !cand.authors.isEmpty ? cand.authors.prefix(3).joined(separator: ", ") : cand.collaboration
                            let metaLine = [
                                creators,
                                cand.year,
                                cand.edition.isEmpty ? "" : "Ed. " + cand.edition,
                                cand.venue,
                                cand.origin
                            ].filter { !$0.isEmpty }.joined(separator: " · ")
                            if !metaLine.isEmpty {
                                Text(metaLine).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            let firstISBN = cand.isbn.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                            let ids = [
                                cand.doi.isEmpty ? "" : "DOI: " + cand.doi,
                                cand.arxiv.isEmpty ? "" : "arXiv: " + cand.arxiv,
                                firstISBN.isEmpty ? "" : "ISBN: " + firstISBN
                            ].filter { !$0.isEmpty }.joined(separator: " · ")
                            if !ids.isEmpty {
                                Text(ids).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .padding(7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
            }
            HStack(spacing: 10) {
                Button("Reject Proposals") { model.rejectPendingMatch(for: item) }
                    .accessibilityIdentifier("rejectPendingMatch")
                Button("Compare & Choose Alternative…") { model.lookupItem = item }
                Button("Enter BibTeX Manually…") { model.edit(item, section: "Citation") }
            }.controlSize(.small)
        }
        .padding(12)
        .background(Color.orange.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.orange.opacity(0.25)))
    }

    private func evidenceRow(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(text).font(.caption)
        }
    }

    @ViewBuilder private func citationActions(_ assessment: CitationAssessment) -> some View {
        if assessment.status == .matching {
            Button("Cancel Matching") { model.cancelAutoMatch() }
        } else if assessment.status == .notAuthorized {
            Button("Authorize & Auto-Match") { model.authorizeAndAutoMatch([item]) }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("authorizeAutoMatch")
        } else if assessment.status == .lookupFailed || (assessment.status == .needsReview && assessment.reason == "Awaiting bibliographic match") {
            Button(assessment.status == .lookupFailed ? "Retry Auto-Match" : "Auto-Match Now") {
                model.startAutoMatch([item])
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("retryAutoMatch")
        }
        if !PublicIdentifier.isInternalMetadata(item.metadata) { Button("Find Reference Online…") { model.lookupItem = item } }
        if item.metadata[.bibtex].isEmpty {
            Button("Generate BibTeX…") { model.repair = RepairRequest(items: [item], mode: .generate) }
                .help("Generate a local BibTeX entry from confirmed metadata fields.")
        }
        Button("Edit BibTeX…") { model.edit(item, section: "Citation") }
        Button("Export BibTeX…") { model.exportBib(.selection) }
            .disabled(!assessment.isExportable && (try? BibTeX.entry(for: item)) == nil)
            .help(assessment.isExportable ? "Export this BibTeX entry to a .bib file" : "Save or confirm a BibTeX entry before exporting.")
    }

    private func citationColor(_ status: CitationStatus) -> Color {
        switch status {
        case .ready: return .green
        case .matching: return .blue
        case .needsReview: return .orange
        case .lookupFailed: return .red
        case .notAuthorized, .notRequired, .approvedAsIs: return .secondary
        }
    }

    private func materialTypeSymbol(_ kind: MaterialType) -> String {
        switch kind {
        case .analysis: return "note.text"
        case .book, .chapter: return "book.closed"
        case .thesis: return "graduationcap"
        case .presentation, .lecture, .slides: return "rectangle.on.rectangle"
        case .unclassified: return "questionmark.circle"
        default: return "doc.text"
        }
    }
    private var metadataFields: [Field] {
        let details: [Field] = [.publicationStatus, .pdfVersion, .reportNumber, .publicationReference, .publicationDate, .affiliation, .collaboration, .contributorText, .journal, .volume, .issue, .pages, .doi, .arxiv, .arxivSubmitted, .inspire, .abstract]
        return (item.metadata.kind.specificFields + details).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
    private func scientificInformation(_ field: Field) -> some View {
        let label = [field.label, item.metadata.origins[field.rawValue]?.rawValue,
                     !item.approvedAsIs && item.metadata.pendingFields?.contains(field.rawValue) == true ? "Needs review" : nil].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            if item.metadata[field].isEmpty {
                Text("—")
            } else {
                ScientificTitle(value: item.metadata[field], size: 13)
            }
        }
    }
    private func information(_ field: Field) -> some View {
        let label = [field.label, item.metadata.origins[field.rawValue]?.rawValue,
                     !item.approvedAsIs && item.metadata.pendingFields?.contains(field.rawValue) == true ? "Needs review" : nil].compactMap { $0 }.joined(separator: " · ")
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
    let savedTitle: String
    let sourceTitle: String
    let titleCandidates: [TitleCandidate]
    let target: ReaderTarget?
    let didJump: (UUID) -> Void
    let find: () -> Void
    let recognize: (Int) -> Void
    var confirm: (String) -> Void
    @State private var navigate = false
    @State private var typedPage = ""
    @State private var outlines: [OutlineRow] = []
    private struct OutlineRow: Identifiable { let id: Int; let title: String; let page: Int; let level: Int }
    private func showNavigation(_ pdf: PDFDocument) {
        typedPage = String(page)
        var rows: [OutlineRow] = []
        func append(_ node: PDFOutline, level: Int) {
            guard level < 20, rows.count < 2000 else { return }
            for i in 0..<node.numberOfChildren {
                guard let child = node.child(at:i) else { continue }
                if let p = (child.destination ?? (child.action as? PDFActionGoTo)?.destination)?.page {
                    rows.append(OutlineRow(id:rows.count,title:child.label ?? "Section",page:pdf.index(for:p),level:level))
                }
                append(child,level:level+1)
            }
        }
        if let root = pdf.outlineRoot { append(root,level:0) }
        outlines = rows
        navigate = true
    }

    private func savePosition() {
        guard let pdf = reader.document, let dst = reader.currentDestination, let p = dst.page else { return }
        let index = pdf.index(for:p)
        guard (0..<pdf.pageCount).contains(index), dst.point.x.isFinite, dst.point.y.isFinite else { return }
        preferences.set([Double(index),dst.point.x,dst.point.y],forKey:pageKey+".position")
    }
    @State private var selecting = false
    @State private var selection: CGRect?
    @State private var titleDraft = ""
    @State private var titlePDFEvidence = ""
    @State private var titleOCREvidence = ""
    @State private var titleCorruptedWarning = false
    @State private var titleReview = false
    @State private var titleMessage = ""
    private var pageKey: String { "lastPDFPage." + recordID.uuidString }
    @State private var document: PDFDocument?
    @State private var failed = false
    @State private var reader = PDFView()
    @State private var page = 1
    var body: some View {
        Group {
            if let document {
                VStack(spacing: 0) {
                    NativePDF(reader: reader, document: document, initialPage: preferences.integer(forKey:pageKey),
                              position:preferences.array(forKey:pageKey+".position") as? [Double],
                              target:target?.document == recordID ? target : nil, didJump:didJump)
                        .overlay {
                            if selecting {
                                GeometryReader { geometry in
                                    ZStack(alignment:.topLeading) {
                                        Color.clear.contentShape(Rectangle())
                                        if let r = selection {
                                            Rectangle().stroke(Color.accentColor,lineWidth:2).background(Color.accentColor.opacity(0.15))
                                                .frame(width:r.width,height:r.height).offset(x:r.minX,y:r.minY)
                                        }
                                    }.gesture(DragGesture(minimumDistance:2).onChanged { v in
                                        selection = CGRect(x:v.startLocation.x,y:v.startLocation.y,width:v.location.x-v.startLocation.x,height:v.location.y-v.startLocation.y).standardized
                                    }.onEnded { _ in
                                        defer { selecting = false; selection = nil }
                                        guard let r = selection else { return }
                                        let viewRect = CGRect(x:r.minX,y:reader.isFlipped ? r.minY : geometry.size.height-r.maxY,width:r.width,height:r.height)
                                        guard let p = reader.page(for:CGPoint(x:viewRect.midX,y:viewRect.midY),nearest:false) else { return }
                                        let bounds = reader.convert(viewRect,to:p)
                                        let number = document.index(for:p)
                                        Task {
                                            do {
                                                let comparison = try await Task.detached(priority: .userInitiated) {
                                                    guard let doc = PDFDocument(url: url), let page = doc.page(at: number) else {
                                                        throw LibraryError.message("The PDF page is unavailable.")
                                                    }
                                                    return SelectedTitle.compareRegion(page, bounds: bounds, in: doc)
                                                }.value
                                                titlePDFEvidence = comparison.pdfText
                                                titleOCREvidence = comparison.ocrText
                                                titleCorruptedWarning = comparison.pdfHasCorruptedGlyphs
                                                titleDraft = comparison.preferred
                                                if titleDraft.isEmpty {
                                                    titleMessage = "No text was found in that region. Select a closer region or enter the title below."
                                                } else if comparison.pdfHasCorruptedGlyphs {
                                                    titleMessage = "The PDF text layer in this region contains unreadable math-font symbols. Compare with on-device OCR or enter inline TeX."
                                                } else {
                                                    titleMessage = ""
                                                }
                                            } catch {
                                                titlePDFEvidence = ""; titleOCREvidence = ""; titleCorruptedWarning = false
                                                titleDraft = ""; titleMessage = error.localizedDescription
                                            }
                                            titleReview = true
                                        }
                                    })
                                }
                            }
                        }
                    Divider()
                    HStack(spacing: 12) {
                        Button { reader.goToPreviousPage(nil) } label: { Image(systemName: "chevron.left") }
                            .disabled(page <= 1).accessibilityLabel("Previous page")
                        Text("Page \(page) of \(document.pageCount)").monospacedDigit().accessibilityIdentifier("pageCounter")
                            .onTapGesture { showNavigation(document) }.help("Go to page or table of contents").popover(isPresented:$navigate) {
                            VStack(alignment:.leading,spacing:10) {
                                HStack {
                                    TextField("Page",text:$typedPage).frame(width:65).textFieldStyle(.roundedBorder)
                                    Button("Go") {
                                        if let n = Int(typedPage), let p = document.page(at:n-1) { reader.go(to:p); navigate = false }
                                    }.disabled(!(1...document.pageCount).contains(Int(typedPage) ?? 0)).keyboardShortcut(.defaultAction)
                                }
                                if !outlines.isEmpty {
                                    Text("Contents").font(.headline)
                                    List(outlines) { entry in
                                        Button(entry.title) {
                                            if let p = document.page(at:entry.page) { reader.go(to:p); navigate = false }
                                        }.buttonStyle(.plain).padding(.leading,CGFloat(min(6,entry.level))*8)
                                    }.frame(width:270,height:200)
                                }
                            }.padding()
                        }
                        Button { reader.goToNextPage(nil) } label: { Image(systemName: "chevron.right") }
                            .disabled(page >= document.pageCount).accessibilityLabel("Next page")
                        Spacer(minLength:2)
                        Menu {
                            Button("Find in PDF…", action:find)
                            Button("Recognize This Page for Search") { recognize(page) }
                                .disabled(!(reader.currentPage?.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                            Button("Go to Page or Contents…") { showNavigation(document) }
                            Button("Copy Selected Text") { reader.copy(nil) }.disabled(reader.currentSelection == nil)
                            Button("Open in Default PDF App") { NSWorkspace.shared.open(url) }
                            Button("Reveal PDF in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        } label: { Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("PDF actions")
                        Menu(selecting ? "Cancel region" : "Use as Title") {
                            Button("Use Selected Text as Title…") {
                                titlePDFEvidence = ""; titleOCREvidence = ""; titleCorruptedWarning = false
                                if let sel = reader.currentSelection, let doc = reader.document {
                                    let extracted = ScientificText.extractSelection(sel, in: doc)
                                    titlePDFEvidence = extracted.reconstructed
                                    titleCorruptedWarning = extracted.hasCorruptedGlyphs
                                    titleDraft = extracted.reconstructed
                                    if let region = extracted.pageBounds, extracted.hasCorruptedGlyphs {
                                        titleOCREvidence = (try? SelectedTitle.recognize(region.page, bounds: region.bounds)) ?? ""
                                        if !titleOCREvidence.isEmpty { titleDraft = titleOCREvidence }
                                        titleMessage = "The selected PDF text contains unreadable math-font glyphs. Compare with OCR, choose a candidate, or edit the TeX source."
                                    } else {
                                        titleMessage = titleDraft.isEmpty ? "Select text in the PDF, recognize a region, or type the title." : ""
                                    }
                                } else {
                                    titleDraft = savedTitle
                                    titleMessage = "Select text in the PDF, recognize a region, or edit the title below."
                                }
                                titleReview = true
                            }
                            Button(selecting ? "Cancel Region" : "Recognize Title Region…") { selecting.toggle(); selection = nil }
                        }.fixedSize()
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
        .sheet(isPresented: $titleReview) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Edit display title").font(.title2.bold())
                Text("Edit the canonical title below. Wrap mathematical notation in inline TeX (for example, $\\Lambda_b^0 \\to \\eta_c(1S)pK^-$). File paths, citation keys, and Obsidian links remain unchanged.")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("Title", text: $titleDraft, axis: .vertical)
                    .lineLimit(2...5)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("titleDraftField")
                if !titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Live preview").font(.caption).foregroundStyle(.secondary)
                        ScientificTitle(value: titleDraft, size: 16)
                            .font(.headline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                            .accessibilityIdentifier("titleLivePreview")
                        if let texError = ScientificText.validateTeX(titleDraft) {
                            Label(texError + " Raw source is preserved until fixed.", systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(.orange)
                                .accessibilityIdentifier("titleTeXWarning")
                        }
                    }
                }
                if !titleMessage.isEmpty {
                    Label(titleMessage, systemImage: titleCorruptedWarning ? "exclamationmark.triangle" : "info.circle")
                        .font(.callout)
                        .foregroundStyle(titleCorruptedWarning ? .orange : .secondary)
                }
                if !titlePDFEvidence.isEmpty || !titleOCREvidence.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Selected region comparison").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        if !titlePDFEvidence.isEmpty {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(titleCorruptedWarning ? "PDF text layer (corrupted symbols detected)" : "PDF text layer").font(.caption2).foregroundStyle(titleCorruptedWarning ? .orange : .secondary)
                                    ScientificTitle(value: titlePDFEvidence, size: 12).font(.callout).lineLimit(3)
                                }
                                Spacer()
                                Button("Use PDF Text") { titleDraft = titlePDFEvidence }.controlSize(.small)
                            }
                        }
                        if !titleOCREvidence.isEmpty && titleOCREvidence != titlePDFEvidence {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("On-device OCR").font(.caption2).foregroundStyle(.secondary)
                                    ScientificTitle(value: titleOCREvidence, size: 12).font(.callout).lineLimit(3)
                                }
                                Spacer()
                                Button("Use OCR") { titleDraft = titleOCREvidence }.controlSize(.small)
                            }
                        }
                    }
                    .padding(8)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                }
                if !sourceTitle.isEmpty || !titleCandidates.isEmpty {
                    DisclosureGroup("Original evidence & candidates") {
                        VStack(alignment: .leading, spacing: 6) {
                            if !sourceTitle.isEmpty {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text("Verified bibliographic title").font(.caption2).foregroundStyle(.secondary)
                                        ScientificTitle(value: sourceTitle, size: 12).font(.callout)
                                    }
                                    Spacer()
                                    Button("Use") { titleDraft = sourceTitle }.controlSize(.small)
                                }
                            }
                            ForEach(titleCandidates.prefix(4)) { c in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(c.provenance).font(.caption2).foregroundStyle(.secondary)
                                        ScientificTitle(value: c.text, size: 12).font(.callout).lineLimit(2)
                                    }
                                    Spacer()
                                    Button("Use") { titleDraft = c.text }.controlSize(.small)
                                }
                            }
                        }.padding(.top, 4)
                    }.font(.callout)
                }
                HStack {
                    Button("Cancel") { titleReview = false }.keyboardShortcut(.cancelAction)
                    if !savedTitle.isEmpty && titleDraft != savedTitle {
                        Button("Reset to Saved") { titleDraft = savedTitle }
                    } else if !sourceTitle.isEmpty && titleDraft != sourceTitle {
                        Button("Restore Provider Title") { titleDraft = sourceTitle }
                    }
                    Spacer()
                    Button("Use as Title") { confirm(titleDraft); titleReview = false }
                        .buttonStyle(.borderedProminent)
                        .disabled(titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .keyboardShortcut(.defaultAction)
                }
            }.padding(20).frame(minWidth: 520, idealWidth: 560)
        }
        .task(id: url) {
            let result = await Task.detached(priority: .userInitiated) { PDFDocument(url: url) }.value
            guard !Task.isCancelled else { return }
            if let result, !result.isLocked, result.pageCount > 0 { document = result }
            else { failed = true }
        }
        .onDisappear { savePosition() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.willResignActiveNotification)) { _ in savePosition() }
        .onReceive(NotificationCenter.default.publisher(for:NSView.boundsDidChangeNotification)) { note in
            if let clip = note.object as? NSClipView, clip === reader.documentView?.enclosingScrollView?.contentView { savePosition() }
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
    let position: [Double]?
    let target: ReaderTarget?
    let didJump: (UUID) -> Void
    final class Coordinator { var lastTarget: UUID? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> PDFView {
        reader.displayMode = .singlePageContinuous
        reader.displaysPageBreaks = true
        reader.document = document
        reader.autoScales = true
        reader.documentView?.enclosingScrollView?.contentView.postsBoundsChangedNotifications = true
        if let position, position.count == 3, position[0] == Double(initialPage), let page = document.page(at:initialPage) {
            reader.go(to:PDFDestination(page:page,at:NSPoint(x:position[1],y:position[2])))
        } else if let page = document.page(at:max(0,min(initialPage,document.pageCount-1))) { reader.go(to:page) }
        jump(context.coordinator)
        return reader
    }
    private func jump(_ coordinator: Coordinator) {
        guard let target, target.page > 0, target.token != coordinator.lastTarget, let page = document.page(at:target.page-1) else { return }
        coordinator.lastTarget = target.token
        reader.go(to:page)
        DispatchQueue.main.async { didJump(target.token) }
    }
    func updateNSView(_ nsView: PDFView, context: Context) { jump(context.coordinator) }
}

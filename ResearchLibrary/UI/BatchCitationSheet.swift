import SwiftUI

struct BatchCitationRequest: Identifiable {
    let id = UUID()
    let items: [Material]
}

struct BatchCitationSheet: View {
    @ObservedObject var model: Workspace
    let request: BatchCitationRequest

    struct Row: Identifiable {
        let id: UUID
        let item: Material
        var query: String
        var authors: String
        var status: RowStatus
        var proposal: CatalogProposal?
        var candidates: [CatalogProposal] = []
        var applySelected: Bool = false
        var detail: String = ""
    }

    enum RowStatus: String {
        case pending = "Pending"
        case skippedAnalysis = "Not required"
        case skippedExisting = "Preserved"
        case skippedNoEvidence = "Identification required"
        case running = "Searching…"
        case ready = "Ready"
        case multipleMatches = "Multiple matches"
        case noRecord = "No provider record"
        case failed = "Network or provider failure"

        var symbol: String {
            switch self {
            case .pending: return "clock"
            case .skippedAnalysis: return "minus.circle"
            case .skippedExisting: return "checkmark.seal.fill"
            case .skippedNoEvidence: return "magnifyingglass.circle"
            case .running: return "arrow.triangle.2.circlepath"
            case .ready: return "checkmark.circle.fill"
            case .multipleMatches: return "list.bullet.circle"
            case .noRecord: return "questionmark.circle"
            case .failed: return "wifi.exclamationmark"
            }
        }
    }

    @State private var rows: [Row] = []
    @State private var started = false
    @State private var running = false
    @State private var progress = 0
    @State private var publicConsent = false
    @State private var task: Task<Void, Never>?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Find references online (batch)").font(.title2.bold())
                Spacer()
                if started {
                    Text("\(progress) of \(eligibleCount) checked").font(.callout).foregroundStyle(.secondary)
                }
            }

            if !started {
                Text("Review what will be sent to public bibliography providers (INSPIRE-HEP, Crossref, DataCite, arXiv, Open Library). Analysis notes and records with valid saved BibTeX are skipped automatically.").font(.callout).foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(rows) { row in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: row.status.symbol)
                                    .foregroundStyle(color(for: row.status))
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.item.displayTitle).font(.headline).lineLimit(1)
                                    if row.status == .pending {
                                        Text("Public query: " + row.query + (row.authors.isEmpty ? "" : " · " + row.authors))
                                            .font(.caption).foregroundStyle(.secondary)
                                    } else {
                                        Text(row.status.rawValue + " · " + row.detail)
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Divider()
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Toggle("I confirm that the listed lookup queries are for public research materials", isOn: $publicConsent)
                    .disabled(eligibleCount == 0)
            } else {
                if running {
                    ProgressView(value: Double(progress), total: Double(max(1, eligibleCount)))
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach($rows) { $row in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .firstTextBaseline) {
                                    if row.status == .ready, row.proposal != nil {
                                        Toggle(isOn: $row.applySelected) {
                                            Text(row.item.displayTitle).font(.headline).lineLimit(2)
                                        }
                                    } else {
                                        Label(row.item.displayTitle, systemImage: row.status.symbol)
                                            .font(.headline).lineLimit(2)
                                    }
                                    Spacer()
                                    Text(row.status.rawValue)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 7).padding(.vertical, 2)
                                        .background(color(for: row.status).opacity(0.14), in: Capsule())
                                        .foregroundStyle(color(for: row.status))
                                }

                                if !row.detail.isEmpty {
                                    Text(row.detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                }

                                if let p = row.proposal, row.status == .ready {
                                    let m = p.metadata
                                    let summary = [
                                        m[.citationKey].isEmpty ? "" : "Key: " + m[.citationKey],
                                        m[.year],
                                        [m[.journal], m[.bookTitle], m[.publisher]].first(where: { !$0.isEmpty }) ?? "",
                                        m[.doi].isEmpty ? (m[.arxiv].isEmpty ? "" : "arXiv:" + m[.arxiv]) : "DOI:" + m[.doi],
                                        p.origin.rawValue
                                    ].filter { !$0.isEmpty }.joined(separator: " · ")
                                    Text(summary).font(.caption).foregroundStyle(.secondary)
                                    if let note = p.citationNote {
                                        Text(note).font(.caption2).foregroundStyle(.orange)
                                    }
                                }

                                if row.status == .multipleMatches && !row.candidates.isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Select the matching record:").font(.caption.bold())
                                        ForEach(row.candidates.prefix(5)) { cand in
                                            let cm = cand.metadata
                                            Button { selectCandidate(cand, for: row.id) } label: {
                                                HStack {
                                                    VStack(alignment: .leading, spacing: 1) {
                                                        Text(cm[.title]).font(.callout).lineLimit(1)
                                                        Text([cm.authors.prefix(2).joined(separator: ", "), cm[.year], cm[.edition].isEmpty ? "" : "Ed. " + cm[.edition], cm[.doi], cand.origin.rawValue].filter { !$0.isEmpty }.joined(separator: " · "))
                                                            .font(.caption2).foregroundStyle(.secondary)
                                                    }
                                                    Spacer()
                                                    Text("Select").font(.caption)
                                                }.padding(6).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
                                            }.buttonStyle(.plain).disabled(running)
                                        }
                                    }
                                }
                            }
                            Divider()
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if let errorMessage {
                Text(errorMessage).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }

            HStack {
                if running {
                    Button("Cancel Search") { task?.cancel() }
                }
                Button("Close") { task?.cancel(); model.batchCitation = nil }
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.busy)
                Spacer()
                if !started {
                    Button("Start Batch Lookup (\(eligibleCount))") { begin() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!publicConsent || eligibleCount == 0)
                        .keyboardShortcut(.defaultAction)
                } else {
                    let count = rows.filter { $0.applySelected && $0.proposal != nil }.count
                    Button("Apply Selected (\(count))") { applyAll() }
                        .buttonStyle(.borderedProminent)
                        .disabled(running || model.busy || count == 0)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(18)
        .frame(minWidth: 540, idealWidth: 720, minHeight: 420, idealHeight: 580)
        .onAppear(perform: prepareRows)
        .onDisappear { task?.cancel() }
    }

    private var eligibleCount: Int {
        rows.filter { $0.status == .pending || $0.status == .running || $0.status == .ready || $0.status == .multipleMatches || $0.status == .noRecord || $0.status == .failed }.count
    }

    private func prepareRows() {
        guard rows.isEmpty else { return }
        rows = request.items.map { item in
            let m = item.metadata
            if m.workflow == .analysis || PublicIdentifier.isInternalMetadata(m) {
                return Row(id: item.id, item: item, query: "", authors: "", status: .skippedAnalysis, detail: "Analysis notes do not require citations.")
            }
            if !m[.bibtex].isEmpty && BibTeX.assess(item).status == .ready {
                return Row(id: item.id, item: item, query: "", authors: "", status: .skippedExisting, detail: "Existing valid citation (\(m[.citationKey])) preserved.")
            }
            let exact = PublicIdentifier.options(m, includePending: true).first { $0.field != .title }
            let query = exact.map { $0.field == .inspire ? "INSPIRE " + $0.value : $0.value } ?? m[.title]
            let authors = !m.authors.isEmpty ? m.authors.prefix(3).joined(separator: "; ") : m[.collaboration]
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (exact == nil && TitleEvidence.rejected(query)) {
                return Row(id: item.id, item: item, query: "", authors: "", status: .skippedNoEvidence, detail: "Add a title, author, DOI, arXiv ID, or ISBN before searching.")
            }
            return Row(id: item.id, item: item, query: query, authors: authors, status: .pending)
        }
        let eligible = rows.filter { $0.status == .pending }
        publicConsent = !eligible.isEmpty && eligible.allSatisfy { $0.item.metadata.publicLookupAllowed == true }
    }

    private func begin() {
        started = true
        running = true
        errorMessage = nil
        task = Task {
            defer { running = false }
            let catalog = PublicCatalog()
            for index in rows.indices where rows[index].status == .pending {
                do {
                    try Task.checkCancellation()
                    rows[index].status = .running
                    let row = rows[index]
                    let discovery = try await catalog.discover(query: row.query, authors: row.authors, localMetadata: row.item.metadata)
                    try Task.checkCancellation()
                    switch discovery.outcome {
                    case .exact(let p):
                        let completed = try await catalog.complete(p)
                        rows[index].proposal = completed.keepingSavedKey(row.item.metadata)
                        rows[index].status = .ready
                        rows[index].applySelected = !completed.metadata[.bibtex].isEmpty
                        rows[index].detail = completed.matchSummary.isEmpty ? "Verified via " + completed.origin.rawValue : completed.matchSummary
                    case .likely(let p, let alts):
                        if alts.isEmpty {
                            let completed = try await catalog.complete(p)
                            rows[index].proposal = completed.keepingSavedKey(row.item.metadata)
                            rows[index].status = .ready
                            rows[index].applySelected = !completed.metadata[.bibtex].isEmpty
                            rows[index].detail = completed.matchSummary.isEmpty ? "Likely match via " + completed.origin.rawValue : completed.matchSummary
                        } else {
                            rows[index].candidates = [p] + alts
                            rows[index].status = .multipleMatches
                            rows[index].detail = "Multiple plausible candidates found. Pick the right work below."
                        }
                    case .ambiguous(let list):
                        rows[index].candidates = list
                        rows[index].status = .multipleMatches
                        rows[index].detail = "\(list.count) matching candidates found. Choose one below."
                    case .unresolved(let reason):
                        rows[index].status = discovery.hadNetworkFailure ? .failed : .noRecord
                        rows[index].detail = reason
                    }
                } catch {
                    if Task.isCancelled {
                        errorMessage = "Batch lookup cancelled. Completed matches below can still be applied."
                        rows[index].status = .pending
                        break
                    }
                    if case CatalogFailure.missing = error {
                        rows[index].status = .noRecord
                    } else if case CatalogFailure.ambiguous = error {
                        rows[index].status = .multipleMatches
                    } else {
                        rows[index].status = .failed
                    }
                    rows[index].detail = error.localizedDescription
                }
                progress += 1
            }
        }
    }

    private func selectCandidate(_ cand: CatalogProposal, for rowID: UUID) {
        guard let idx = rows.firstIndex(where: { $0.id == rowID }) else { return }
        running = true
        rows[idx].status = .running
        task = Task {
            defer { running = false }
            do {
                let completed = try await PublicCatalog().complete(cand)
                rows[idx].proposal = completed.keepingSavedKey(rows[idx].item.metadata)
                rows[idx].status = .ready
                rows[idx].applySelected = true
                rows[idx].detail = "Selected · " + completed.origin.rawValue
            } catch {
                rows[idx].status = .failed
                rows[idx].detail = error.localizedDescription
            }
        }
    }

    private func applyAll() {
        guard let store = model.store else { return }
        model.busy = true
        errorMessage = nil
        Task {
            defer { model.busy = false }
            do {
                let latestByID = Dictionary(uniqueKeysWithValues: try await store.records().map { ($0.id, $0) })
                for row in rows where row.applySelected {
                    guard let prop = row.proposal, let latest = latestByID[row.item.id] else { continue }
                    let defaults = prop.defaults(for: latest.metadata)
                    var toApply = defaults
                    if !prop.metadata[.bibtex].isEmpty && latest.metadata[.bibtex].isEmpty {
                        toApply.insert("bibtex")
                    }
                    try await store.applyCatalog(prop, selected: toApply, to: latest)
                }
                // Record non-destructive lookup diagnostics for unresolved/ambiguous rows
                let refreshedByID = Dictionary(uniqueKeysWithValues: try await store.records().map { ($0.id, $0) })
                for row in rows where !row.applySelected {
                    guard let latest = refreshedByID[row.item.id], latest.metadata[.bibtex].isEmpty else { continue }
                    switch row.status {
                    case .multipleMatches:
                        try? await store.recordLookupDiagnostic(.multipleMatches, detail: row.detail, for: latest)
                    case .noRecord:
                        try? await store.recordLookupDiagnostic(.noProviderRecord, detail: row.detail, for: latest)
                    case .failed:
                        try? await store.recordLookupDiagnostic(.providerFailure, detail: row.detail, for: latest)
                    default: break
                    }
                }
                model.records = try await store.records()
                model.batchCitation = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func color(for status: RowStatus) -> Color {
        switch status {
        case .ready, .skippedExisting: return .green
        case .skippedAnalysis, .pending: return .secondary
        case .running: return .blue
        case .multipleMatches, .skippedNoEvidence: return .orange
        case .noRecord, .failed: return .red
        }
    }
}

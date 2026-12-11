import SwiftUI

struct BatchCitationRequest: Identifiable {
    let id = UUID()
    let items: [Material]

    init(items: [Material]) {
        self.items = items.filter { $0.metadata.workflow != .slides && !$0.approvedAsIs }
    }
}

struct BatchCitationSheet: View {
    @ObservedObject var model: Workspace
    let request: BatchCitationRequest

    struct Row: Identifiable {
        let id: UUID
        let item: Material
        var evidenceSummary: String
        var authorized: Bool
        var status: RowStatus
        var candidates: [CatalogProposal] = []
        var appliedKey: String = ""
        var detail: String = ""
    }

    enum RowStatus: String {
        case eligible = "Ready to match"
        case skippedAnalysis = "Not required"
        case skippedExisting = "Verified / Ready"
        case skippedNoEvidence = "Insufficient evidence"
        case matching = "Matching"
        case autoAccepted = "Verified / Ready (auto)"
        case needsReview = "Needs review"
        case lookupFailed = "Lookup failed"

        var symbol: String {
            switch self {
            case .eligible: return "clock"
            case .skippedAnalysis: return "minus.circle"
            case .skippedExisting, .autoAccepted: return "checkmark.seal.fill"
            case .skippedNoEvidence, .needsReview: return "exclamationmark.circle.fill"
            case .matching: return "arrow.triangle.2.circlepath.circle"
            case .lookupFailed: return "wifi.exclamationmark"
            }
        }
    }

    @State private var rows: [Row] = []
    @State private var started = false
    @State private var running = false
    @State private var progress = 0
    @State private var totalSelected = 0
    @State private var task: Task<Void, Never>?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Authorize & auto-match public references").font(.title2.bold())
                Spacer()
                if started {
                    Text("\(progress) of \(totalSelected) checked").font(.callout).foregroundStyle(.secondary)
                }
            }

            if !started {
                Text("Check the public Reference materials you want to authorize for online bibliographic matching. Reliable matches apply verified metadata and BibTeX automatically; ambiguous or conflicting records are routed to Needs review. Analysis notes and existing verified citations are never sent externally.")
                    .font(.callout).foregroundStyle(.secondary)

                if eligibleRowsCount > 0 {
                    HStack(spacing: 10) {
                        Button("Select All References (\(eligibleRowsCount))") {
                            for i in rows.indices where rows[i].status == .eligible { rows[i].authorized = true }
                        }
                        .controlSize(.small)
                        .accessibilityIdentifier("selectAllReferences")
                        Button("Deselect All") {
                            for i in rows.indices where rows[i].status == .eligible { rows[i].authorized = false }
                        }
                        .controlSize(.small)
                        Spacer()
                        Text("\(selectedCount) selected").font(.caption).foregroundStyle(.secondary)
                    }
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach($rows) { $row in
                            HStack(alignment: .top, spacing: 8) {
                                if row.status == .eligible {
                                    Toggle(isOn: $row.authorized) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                ScientificTitle(value: row.item.displayTitle, size: 13).font(.headline).lineLimit(2)
                                                if row.item.metadata.publicLookupAllowed == true {
                                                    Text("Authorized")
                                                        .font(.caption2.weight(.medium))
                                                        .padding(.horizontal, 6).padding(.vertical, 1)
                                                        .background(Color.blue.opacity(0.14), in: Capsule())
                                                        .foregroundStyle(.blue)
                                                }
                                            }
                                            Text(row.item.metadata.typeName + " · " + row.evidenceSummary)
                                                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                        }
                                    }
                                    .accessibilityIdentifier("authorizeRow-" + row.item.id.uuidString)
                                } else {
                                    Image(systemName: row.status.symbol)
                                        .foregroundStyle(color(for: row.status))
                                        .frame(width: 18)
                                    VStack(alignment: .leading, spacing: 2) {
                                        ScientificTitle(value: row.item.displayTitle, size: 13).font(.headline).lineLimit(2)
                                        Text(row.status.rawValue + " · " + row.detail)
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Divider()
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                if running {
                    ProgressView(value: Double(progress), total: Double(max(1, totalSelected)))
                }
                let autoCount = rows.filter { $0.status == .autoAccepted }.count
                let reviewCount = rows.filter { $0.status == .needsReview || $0.status == .skippedNoEvidence }.count
                let failCount = rows.filter { $0.status == .lookupFailed }.count
                Text("\(autoCount) automatically verified · \(reviewCount) needs review · \(failCount) lookup failed")
                    .font(.callout).foregroundStyle(.secondary)

                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(rows) { row in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .firstTextBaseline) {
                                    if row.status == .matching {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: row.status.symbol).foregroundStyle(color(for: row.status))
                                    }
                                    ScientificTitle(value: row.item.displayTitle, size: 13).font(.headline).lineLimit(2)
                                    Spacer()
                                    Text(row.status == .autoAccepted ? "Verified / Ready" : row.status.rawValue)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 7).padding(.vertical, 2)
                                        .background(color(for: row.status).opacity(0.14), in: Capsule())
                                        .foregroundStyle(color(for: row.status))
                                }

                                if !row.detail.isEmpty {
                                    Text(row.detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                }
                                if !row.appliedKey.isEmpty {
                                    Text("Saved citation key: " + row.appliedKey).font(.caption).foregroundStyle(.green)
                                }

                                if row.status == .needsReview && !row.candidates.isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Select the matching record now, or close to compare side-by-side in Needs review:")
                                            .font(.caption.bold())
                                        ForEach(row.candidates.prefix(4)) { cand in
                                            let cm = cand.metadata
                                            Button { selectCandidate(cand, for: row.id) } label: {
                                                HStack {
                                                    VStack(alignment: .leading, spacing: 1) {
                                                        ScientificTitle(value: cm[.title], size: 12).font(.callout).lineLimit(2)
                                                        Text([cm.authors.prefix(2).joined(separator: ", "), cm[.year], cm[.edition].isEmpty ? "" : "Ed. " + cm[.edition], cm[.doi], cand.origin.rawValue].filter { !$0.isEmpty }.joined(separator: " · "))
                                                            .font(.caption2).foregroundStyle(.secondary)
                                                    }
                                                    Spacer()
                                                    Text("Accept").font(.caption.weight(.medium))
                                                }.padding(6).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(running)
                                            .accessibilityIdentifier("batchAccept-" + cand.candidateIdentifier)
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
                    Button("Cancel Matching") { task?.cancel() }
                        .accessibilityIdentifier("cancelBatchAutoMatch")
                }
                if !started {
                    Button("Close") { task?.cancel(); model.batchCitation = nil }
                        .keyboardShortcut(.cancelAction)
                }
                Spacer()
                if !started {
                    Button("Authorize & Auto-Match (\(selectedCount))") { begin() }
                        .buttonStyle(.borderedProminent)
                        .disabled(selectedCount == 0)
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("startAutoMatchBatch")
                } else {
                    Button(running ? "Close" : "Done") { task?.cancel(); model.batchCitation = nil }
                        .buttonStyle(.borderedProminent)
                        .disabled(running)
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("doneAutoMatchBatch")
                }
            }
        }
        .padding(18)
        .frame(minWidth: 580, idealWidth: 740, minHeight: 440, idealHeight: 600)
        .onAppear(perform: prepareRows)
        .onDisappear { task?.cancel() }
    }

    private var eligibleRowsCount: Int {
        rows.filter { $0.status == .eligible }.count
    }

    private var selectedCount: Int {
        rows.filter { $0.status == .eligible && $0.authorized }.count
    }

    private func prepareRows() {
        guard rows.isEmpty else { return }
        rows = request.items.map { item in
            let m = item.metadata
            if m.workflow == .analysis || PublicIdentifier.isInternalMetadata(m) {
                return Row(id: item.id, item: item, evidenceSummary: "", authorized: false, status: .skippedAnalysis, detail: "Analysis notes stay local and do not require citations.")
            }
            if !m[.bibtex].isEmpty && BibTeX.assess(item).status == .ready {
                return Row(id: item.id, item: item, evidenceSummary: "", authorized: false, status: .skippedExisting, detail: "Existing verified citation (\(m[.citationKey])) preserved.")
            }
            let route = AutoMatchEngine.preferredRoute(for: m)
            let evidence: String
            switch route {
            case .exactIdentifier(let field, let value):
                evidence = "\(field.label): \(value)"
            case .isbn(let value):
                evidence = "ISBN: \(value)"
            case .titleAndCreator(let title, let creator):
                evidence = "Title + authors: \(title) · \(creator)"
            case .titleOnly(let title):
                evidence = "Title only (will require review): \(title)"
            case .insufficient:
                return Row(id: item.id, item: item, evidenceSummary: "", authorized: false, status: .skippedNoEvidence, detail: "No reliable title, author, or public identifier extracted yet.")
            }
            // Privacy rule: pre-check ONLY records already authorized by the user! Never assume all references are public.
            return Row(
                id: item.id,
                item: item,
                evidenceSummary: evidence,
                authorized: m.publicLookupAllowed == true,
                status: .eligible
            )
        }
    }

    private func begin() {
        guard let store = model.store else { return }
        let selectedIndices = rows.indices.filter { rows[$0].status == .eligible && rows[$0].authorized }
        guard !selectedIndices.isEmpty else { return }
        totalSelected = selectedIndices.count
        progress = 0
        started = true
        running = true
        errorMessage = nil

        let itemsToAuthorize = selectedIndices.map { rows[$0].item }
        task = Task {
            defer { running = false }
            do {
                try await store.setPublicLookup(itemsToAuthorize, allowed: true)
                model.records = try await store.records()
            } catch {
                errorMessage = error.localizedDescription
                return
            }

            let catalog = PublicCatalog()
            for index in selectedIndices {
                do {
                    try Task.checkCancellation()
                    rows[index].status = .matching
                    rows[index].detail = "Querying public providers and verifying against local PDF evidence…"
                    let latest = try await store.records().first(where: { $0.id == rows[index].item.id }) ?? rows[index].item
                    let decision = try await AutoMatchEngine.match(item: latest, pdfURL: store.pdfURL(for: latest), catalog: catalog)
                    try Task.checkCancellation()
                    try await store.applyAutoMatch(decision, to: latest)
                    let refreshed = try await store.records()
                    model.records = refreshed
                    let updated = refreshed.first(where: { $0.id == latest.id })
                    switch decision {
                    case .autoAccept(_, let reason):
                        rows[index].status = .autoAccepted
                        rows[index].appliedKey = updated?.metadata[.citationKey] ?? ""
                        rows[index].detail = reason
                    case .needsReview(let reason, let detail, let candidates, _):
                        rows[index].status = .needsReview
                        rows[index].candidates = candidates
                        rows[index].detail = reason + " · " + detail
                    case .lookupFailed(let reason, let detail, _):
                        rows[index].status = .lookupFailed
                        rows[index].detail = reason + " · " + detail
                    case .preserved(let reason):
                        rows[index].status = .skippedExisting
                        rows[index].detail = reason
                    case .notAuthorized:
                        rows[index].status = .eligible
                        rows[index].detail = "Public lookup not authorized."
                    case .notRequired:
                        rows[index].status = .skippedAnalysis
                        rows[index].detail = "Not required."
                    }
                } catch is CancellationError {
                    errorMessage = "Automatic matching cancelled. Already verified matches remain saved."
                    if rows[index].status == .matching { rows[index].status = .eligible; rows[index].detail = "Cancelled" }
                    break
                } catch {
                    rows[index].status = .lookupFailed
                    rows[index].detail = error.localizedDescription
                    if let latest = try? await store.records().first(where: { $0.id == rows[index].item.id }) {
                        try? await store.recordLookupDiagnostic(.lookupFailed, reason: "Network or provider failure", detail: error.localizedDescription, for: latest)
                        if let refreshed = try? await store.records() { model.records = refreshed }
                    }
                }
                progress += 1
            }
        }
    }

    private func selectCandidate(_ cand: CatalogProposal, for rowID: UUID) {
        guard let store = model.store, let idx = rows.firstIndex(where: { $0.id == rowID }) else { return }
        running = true
        rows[idx].status = .matching
        rows[idx].detail = "Retrieving verified metadata and BibTeX…"
        task = Task {
            defer { running = false }
            do {
                _ = try await store.lookupEvidence(for: rows[idx].item)
                let completed = try await PublicCatalog().complete(cand)
                let latest = try await store.records().first(where: { $0.id == rows[idx].item.id }) ?? rows[idx].item
                var toApply = completed.defaults(for: latest.metadata)
                if !completed.metadata[.bibtex].isEmpty && latest.metadata[.bibtex].isEmpty { toApply.insert("bibtex") }
                try await store.applyCatalog(completed, selected: toApply, to: latest)
                let refreshed = try await store.records()
                model.records = refreshed
                rows[idx].status = .autoAccepted
                rows[idx].candidates = []
                rows[idx].appliedKey = refreshed.first(where: { $0.id == latest.id })?.metadata[.citationKey] ?? ""
                rows[idx].detail = "Verified and saved via " + completed.origin.rawValue
            } catch {
                rows[idx].status = .lookupFailed
                rows[idx].detail = error.localizedDescription
            }
        }
    }

    private func color(for status: RowStatus) -> Color {
        switch status {
        case .autoAccepted, .skippedExisting: return .green
        case .skippedAnalysis, .eligible: return .secondary
        case .matching: return .blue
        case .needsReview, .skippedNoEvidence: return .orange
        case .lookupFailed: return .red
        }
    }
}

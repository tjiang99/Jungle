import SwiftUI

struct CitationAuditSheet: View {
    @ObservedObject var model: Workspace
    let items: [Material]
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [Row] = []
    @State private var task: Task<Void,Never>?
    @State private var running = false
    private struct Row: Identifiable {
        let item: Material
        var id: UUID { item.id }
        var local: String
        var online: String?
        var proposal: CatalogProposal?
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Verify citations").font(.title2.bold())
            Text("Online verification checks references with saved permission. You can apply missing provider fields after comparison.").font(.callout)
            List(rows) { row in
                VStack(alignment:.leading,spacing:4) {
                    ScientificTitle(value: row.item.displayTitle, size: 13).font(.headline)
                    Text(row.local).font(.callout)
                    if let online = row.online { Text(online).foregroundStyle(.secondary) }
                    if let proposal = row.proposal {
                        let keys = Self.missing(proposal,for:row.item)
                        if !keys.isEmpty {
                            Button("Fill missing " + keys.sorted().joined(separator:", ")) { fill(proposal,row:row,keys:keys) }
                                .disabled(running)
                        }
                    }
                }.padding(.vertical,3)
            }
            HStack {
                if running { ProgressView().controlSize(.small); Button("Stop") { task?.cancel() } }
                else { Button("Check authorized references online") { verify() }.disabled(!rows.contains { eligible($0.item) }) }
                Spacer(); Button("Done") { task?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(18).frame(minWidth:500,minHeight:360)
        .task {
            let source = items.filter { !$0.deleted && $0.metadata.workflow == .reference }
            rows = await Task.detached {
                let pairs = source.compactMap { item -> (UUID,String)? in
                    guard let key = try? BibTeX.key(in:item.metadata[.bibtex]) else { return nil }
                    return (item.id,key.lowercased())
                }
                let counts = Dictionary(grouping:pairs,by:{ $0.1 }).mapValues(\.count)
                let keys = Dictionary(uniqueKeysWithValues:pairs)
                return source.map { item in
                    let cite = BibTeX.displayAssessment(item)
                    let duplicate = keys[item.id].map { (counts[$0] ?? 0) > 1 } ?? false
                    let text = ([cite.summary,cite.detail] + cite.warnings + (duplicate ? ["Duplicate key in selection"] : [])).joined(separator:" · ")
                    return Row(item:item,local:text)
                }
            }.value
        }.onDisappear { task?.cancel() }
    }

    private func eligible(_ item: Material) -> Bool {
        !item.approvedAsIs && item.metadata.publicLookupAllowed == true && !PublicIdentifier.isInternalMetadata(item.metadata)
    }

    private func verify() {
        guard let store = model.store else { return }
        running = true
        task = Task {
            defer { running = false }
            for i in rows.indices {
                guard !Task.isCancelled else { return }
                let item = rows[i].item
                guard eligible(item) else { continue }
                do {
                    let latest = try await store.records().first { $0.id == item.id }
                    guard let latest, !latest.deleted, latest.revision == item.revision, eligible(latest) else {
                        rows[i].online = "Record changed. Reopen verification."; continue
                    }
                    let decision = try await AutoMatchEngine.match(item:latest,pdfURL:store.pdfURL(for:latest),recheckExisting:true)
                    try Task.checkCancellation()
                    switch decision {
                    case .autoAccept(let proposal,let reason):
                        rows[i].online = proposal.origin.rawValue + " · " + reason
                        rows[i].proposal = proposal
                    case .needsReview(let reason,let detail,_,_), .lookupFailed(let reason,let detail,_):
                        rows[i].online = reason + " · " + detail
                    default: rows[i].online = decision.label
                    }
                } catch { if !Task.isCancelled { rows[i].online = error.localizedDescription } }
            }
        }
    }

    private static func missing(_ proposal: CatalogProposal, for item: Material) -> Set<String> {
        proposal.defaults(for:item.metadata).filter {
            !["title","sourceTitle","bibtex","citationKey"].contains($0) && proposal.value($0,in:item.metadata).isEmpty
        }
    }

    private func fill(_ proposal: CatalogProposal, row: Row, keys: Set<String>) {
        guard let store = model.store, let i = rows.firstIndex(where:{ $0.id == row.id }) else { return }
        running = true
        task = Task {
            defer { running = false }
            do {
                var updated = row.item.metadata
                for key in keys {
                    if key == "authors" { updated.authors = proposal.metadata.authors }
                    else { updated.fields[key] = proposal.metadata.fields[key] }
                    updated.origins[key] = proposal.metadata.origins[key] ?? proposal.origin
                    updated.pendingFields?.remove(key)
                }
                try await store.update(row.item,metadata:updated,reading:row.item.reading,confirmReview:false,catalogOrigins:updated.origins)
                model.records = try await store.records()
                rows[i].online = "Saved " + keys.sorted().joined(separator:", ") + " · " + proposal.origin.rawValue
                rows[i].proposal = nil
            } catch { rows[i].online = error.localizedDescription }
        }
    }
}

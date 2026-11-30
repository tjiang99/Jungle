import SwiftUI

struct RepairRequest: Identifiable {
    let id = UUID()
    let items: [Material]
    let mode: RepairMode
}

struct RepairSheet: View {
    @ObservedObject var model: Workspace
    let request: RepairRequest
    @State private var rows: [RepairProposal] = []
    @State private var progress = 0
    @State private var running = false
    @State private var task: Task<Void, Never>?
    @State private var error: String?
    @State private var started = false
    @State private var publicConsent = false
    private var batchLookup: Bool { request.mode == .fetch }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(request.mode.rawValue).font(.title2.bold())
            if batchLookup && !started {
                Text("The following confirmed lookup values will be sent to public bibliographic providers.").foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(request.items) { item in
                            Text(item.metadata[.bibtex].isEmpty ? PublicIdentifier.forBatch(item.metadata)?.label ?? "Skipped · no confirmed public lookup" : "Skipped · entry already saved")
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Toggle("I confirm that the listed lookup values are public", isOn: $publicConsent).onAppear { publicConsent = request.items.allSatisfy { $0.metadata.publicLookupAllowed == true } }
            } else {
                Text("\(progress) of \(request.items.count) reviewed").foregroundStyle(.secondary)
                if running { ProgressView(value: Double(progress), total: Double(max(1, request.items.count))) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach($rows) { $row in
                            VStack(alignment: .leading, spacing: 6) {
                                ScientificTitle(value: row.item.displayTitle, size: 13).font(.headline)
                                if let detail = row.explanation { Text(detail).font(.callout).foregroundStyle(.secondary) }
                                if row.keys.isEmpty && row.explanation == nil { Text("No changes proposed").foregroundStyle(.secondary) }
                                ForEach(row.keys, id: \.self) { key in
                                    let old = RepairProposal.value(key, in: row.item.metadata)
                                    let new = RepairProposal.value(key, in: row.proposed)
                                    Toggle(isOn: Binding(get: { row.selected.contains(key) }, set: { on in
                                        if on { row.selected.insert(key) } else { row.selected.remove(key) }
                                    })) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(Field(rawValue: key)?.label ?? key.capitalized).font(.subheadline.bold())
                                            if old != new {
                                                if key == "title" {
                                                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                                                        Text("Saved ·").foregroundStyle(.secondary)
                                                        ScientificTitle(value: old.isEmpty ? "Empty" : old, size: 12).foregroundStyle(.secondary)
                                                    }
                                                } else {
                                                    Text("Saved · " + (old.isEmpty ? "Empty" : old)).foregroundStyle(.secondary)
                                                }
                                            }
                                            if key == "title" {
                                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                                    Text(old == new ? "Confirm ·" : "Proposed ·")
                                                    ScientificTitle(value: new.isEmpty ? "Unresolved" : new, size: 13)
                                                }
                                            } else {
                                                Text((old == new ? "Confirm · " : "Proposed · ") + (new.isEmpty ? "Unresolved" : new))
                                            }
                                            if let source = row.proposed.origins[key] { Text(source.rawValue).font(.caption).foregroundStyle(.secondary) }
                                        }.textSelection(.enabled)
                                    }.accessibilityIdentifier("repairField-" + key)
                                    .disabled(!RepairProposal.isRepairableField(key, old: old, in: row.item.metadata))
                                }
                                if let candidates = row.proposed.titleCandidates, !candidates.isEmpty, [.title, .metadata].contains(request.mode) {
                                    DisclosureGroup("Title candidates") {
                                        ForEach(candidates) { c in
                                            VStack(alignment: .leading, spacing: 1) {
                                                ScientificTitle(value: c.text, size: 12).font(.callout).textSelection(.enabled)
                                                Text(c.provenance).font(.caption).foregroundStyle(.secondary)
                                            }
                                        }
                                    }
                                }
                            }
                            Divider()
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Spacer()
                if running { Button("Cancel Preview") { task?.cancel() } }
                Button("Close") { task?.cancel(); model.repair = nil }.keyboardShortcut(.cancelAction).disabled(model.busy)
                if !started && batchLookup {
                    Button("Fetch BibTeX") { begin() }.disabled(!publicConsent)
                } else {
                    Button("Apply Selected Changes") { apply() }
                        .disabled(running || model.busy || !rows.contains { !$0.selected.isEmpty })
                        .keyboardShortcut(.defaultAction)
                }
            }
        }.padding(18).frame(minWidth: 430, idealWidth: 660, maxWidth: .infinity, minHeight: 340, idealHeight: 530, maxHeight: .infinity)
        .onAppear { if !started && !batchLookup { begin() } }
        .onDisappear { task?.cancel() }
    }

    private func begin() {
        guard let store = model.store else { return }
        running = true; started = true
        task = Task {
            defer { running = false }
            for item in request.items {
                do {
                    try Task.checkCancellation()
                    let row: RepairProposal
                    if batchLookup {
                        if !item.metadata[.bibtex].isEmpty { row = RepairProposal(item: item, mode: .fetch, explanation: "Existing entry preserved") }
                        else if let id = PublicIdentifier.forBatch(item.metadata) {
                            if item.metadata.kind == .book && id.field != .doi {
                                row = RepairProposal(item:item,mode:.fetch,explanation:"Use Find Reference Online to compare the book’s editions.")
                            } else {
                                let service = PublicCatalog()
                                var source = Metadata(); source[.doi] = id.value; source[.type] = MaterialType.book.rawValue
                                let fetched = item.metadata.kind == .book ? try await service.complete(.init(origin:.crossrefCatalog,metadata:source)) : try await service.fetch(id)
                                let p = fetched.keepingSavedKey(item.metadata)
                                var m = p.metadata
                                m.origins["bibtex"] = p.bibliographyOrigin ?? p.origin
                                m.providerEvidence = p.evidence
                                row = RepairProposal(item:item,mode:.fetch,proposed:m,explanation:p.bibliographyWarning)
                            }
                        } else { row = RepairProposal(item: item, mode: .fetch, explanation: BibTeX.status(item)) }
                    } else { row = try await store.previewRepair(item, mode: request.mode) }
                    try Task.checkCancellation()
                    rows.append(row)
                } catch {
                    if Task.isCancelled { self.error = "Preview cancelled. Completed proposals are available below."; break }
                    rows.append(RepairProposal(item: item, mode: request.mode, explanation: error.localizedDescription))
                }
                progress += 1
            }
        }
    }
    private func apply() {
        guard let store = model.store else { return }
        model.busy = true
        Task {
            defer { model.busy = false }
            do {
                try await store.applyRepairs(rows)
                model.records = try await store.records()
                model.repair = nil
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct RepairActions: View {
    @ObservedObject var model: Workspace
    let items: [Material]
    var body: some View {
        Menu("Repair Selected Records") {
            Button("Identify and Repair Locally…") { model.identificationRequest = IdentificationRequest(items:items) }
            Divider()
            ForEach([RepairMode.title, .metadata, .classification], id: \.self) { mode in
                Button(mode.rawValue + "…") { model.repair = RepairRequest(items: items, mode: mode) }
            }
            Divider()
            Button("Fetch Missing Citations Online…") {
                model.batchCitation = BatchCitationRequest(items: items)
            }
        }.disabled(items.isEmpty).accessibilityIdentifier("repairActions")
    }
}

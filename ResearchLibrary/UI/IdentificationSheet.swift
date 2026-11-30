import SwiftUI
import UniformTypeIdentifiers

struct IdentificationRequest: Identifiable {
    let id = UUID()
    let items: [Material]
}
struct IdentificationSheet: View {
    @ObservedObject var model: Workspace
    let request: IdentificationRequest
    @State private var report: [IdentificationRow] = []
    @State private var status = "Checking the local covers…"
    @State private var running = true
    @State private var checkNames = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Identify and repair").font(.title2.bold())
            Text(status).textSelection(.enabled)
            if running { ProgressView().controlSize(.small) }
            List(report.filter { !$0.remainingActions.isEmpty || $0.bylineCheck != nil }, id: \.uuid) { row in
                VStack(alignment: .leading) {
                    ScientificTitle(value: row.revisedTitle, size: 13).font(.headline)
                    Text(row.remainingActions.joined(separator: " ")).font(.callout)
                    if let check = row.bylineCheck {
                        DisclosureGroup("Local author-line evidence") {
                            VStack(alignment:.leading,spacing:4) {
                                Text(check.source).font(.caption)
                                if !check.supportingEvidence.isEmpty { Text("Both checks suggest an author · " + check.supportingEvidence.joined(separator:" / ")) }
                                if !check.contradictoryEvidence.isEmpty { Text("Checks disagree · " + check.contradictoryEvidence.joined(separator:" / ")) }
                                Text(check.unresolvedQuestions.joined(separator:" "))
                                Text(check.recommendedAction)
                            }.font(.callout).textSelection(.enabled)
                        }
                    }
                    Button("Inspect record") {
                        model.scope = .all; model.filters = CatalogFilters(); model.search = ""; model.selectedID = row.uuid
                        model.identificationRequest = nil
                    }
                }
            }
            HStack {
                Button("Export Local Report…", action: export).disabled(report.isEmpty)
                if LocalBylineCheck.available {
                    Button("Check Author Lines") { checkNames = true }
                        .disabled(report.isEmpty || running || checkNames)
                        .help("Compare cover lines using English name recognition on this Mac.")
                }
                Spacer()
                Button(running ? "Cancel" : "Done") { model.identificationRequest = nil }.keyboardShortcut(.cancelAction)
            }
        }.padding().frame(minWidth: 510, minHeight: 340)
        .task(id:checkNames) {
            guard checkNames, let store = model.store else { return }
            running = true
            defer { running = false }
            do {
                let requested = Set(report.map(\.uuid))
                let checks = try await store.checkBylines(model.records.filter { requested.contains($0.id) })
                for i in report.indices { report[i].bylineCheck = checks[report[i].uuid] }
                let covers = checks.count == 1 ? "readable cover" : "readable covers"
                status = "Checked author lines on " + String(checks.count) + " " + covers + ". Open the evidence to inspect the suggestions."
            } catch { status = error.localizedDescription }
        }
        .task {
            guard let store = model.store else { return }
            do {
                report = try await store.identify(request.items, apply:true)
                model.records = try await store.records()
                let changed = report.filter { !$0.appliedFields.isEmpty }.count
                status = "Checked " + String(report.count) + " records locally. Updated fields in " + String(changed) + "."
            } catch { status = error.localizedDescription }
            running = false
        }
    }
    private func export() {
        let panel = NSSavePanel(); panel.allowedContentTypes = [.json]; panel.nameFieldStringValue = "Jungle identification review.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
            try encoder.encode(report).write(to:url,options:.atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch { status = error.localizedDescription }
    }
}

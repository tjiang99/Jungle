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
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Identify and repair").font(.title2.bold())
            Text(status).textSelection(.enabled)
            if running { ProgressView().controlSize(.small) }
            List(report.filter { !$0.remainingActions.isEmpty }, id: \.uuid) { row in
                VStack(alignment: .leading) {
                    Text(row.revisedTitle).font(.headline)
                    Text(row.remainingActions.joined(separator: " ")).font(.callout)
                    Button("Inspect record") {
                        model.scope = .all; model.filters = CatalogFilters(); model.search = ""; model.selectedID = row.uuid
                        model.identificationRequest = nil
                    }
                }
            }
            HStack {
                Button("Export Local Report…", action: export).disabled(report.isEmpty)
                Spacer()
                Button(running ? "Cancel" : "Done") { model.identificationRequest = nil }.keyboardShortcut(.cancelAction)
            }
        }.padding().frame(minWidth: 490, minHeight: 340)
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
        let panel = NSSavePanel(); panel.allowedContentTypes = [.json]; panel.nameFieldStringValue = "Library identification review.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
            try encoder.encode(report).write(to:url,options:.atomic)
        } catch { status = error.localizedDescription }
    }
}

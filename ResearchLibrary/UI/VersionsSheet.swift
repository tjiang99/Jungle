import SwiftUI

struct VersionsSheet: View {
    @ObservedObject var model: Workspace
    let item: Material
    @State private var matches: [RelatedVersion]?
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack { Text("Related versions").font(.title2.bold()); Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
            ScientificTitle(value: item.displayTitle, size: 13).lineLimit(3)
            if let matches {
                if matches.isEmpty {
                    ContentUnavailableView("No related versions found",systemImage:"doc.on.doc")
                } else {
                    List(matches) { match in
                        Button {
                            model.versionsItem = nil
                            model.reveal(match.id)
                        } label: {
                            VStack(alignment:.leading,spacing:4) {
                                ScientificTitle(value: match.item.displayTitle, size: 13).font(.headline)
                                Text(match.reason).font(.callout)
                                let values = [match.item.metadata[.pdfVersion],match.item.metadata[.edition],match.item.metadata[.arxiv],match.item.metadata[.revisionLabel],match.item.location?.relative ?? match.item.originalName ?? ""]
                                Text(values.filter { !$0.isEmpty }.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            } else { ProgressView() }
        }.padding(18).frame(minWidth:440,minHeight:300)
        .task(id:item.id) {
            let items = model.records
            matches = await Task.detached(priority:.userInitiated) { RelatedVersion.find(for:item,among:items) }.value
        }
    }
}

import SwiftUI

struct CollectionBranch: Identifiable {
    let path: String
    var id: String { path }
    var name: String { path.components(separatedBy: "/").last ?? path }
    var children: [CollectionBranch]?

    static func roots(_ paths: [String]) -> [Self] {
        var children: [String: Set<String>] = [:]
        for path in paths {
            var parent = ""
            for component in path.split(separator: "/") {
                let child = parent.isEmpty ? String(component) : parent + "/" + component
                children[parent, default: []].insert(child)
                parent = child
            }
        }
        func branches(_ path: String) -> [Self]? {
            children[path]?.sorted().map { CollectionBranch(path: $0, children: branches($0)) }
        }
        return branches("") ?? []
    }
}

struct LocalReviewAction: View {
    @ObservedObject var model: Workspace
    let item: Material

    var body: some View {
        if item.canApproveAsIs && !model.matchingIDs.contains(item.id) {
            Button(item.approvedAsIs ? "Reopen Review" : "Approve As Is") {
                model.toggleLocalApproval(for: item)
            }
            .help(item.approvedAsIs ? "Restore citation checks for this reference." :
                    "Keep this reference unchanged and stop citation reminders on this Mac.")
            .accessibilityIdentifier(item.approvedAsIs ? "reopenReview" : "approveAsIs")
        }
    }
}

struct ManagementActions: View {
    @ObservedObject var model: Workspace
    let items: [Material]
    var shortcuts = false
    var body: some View {
        Group {
            if model.scope == .deleted {
                Button("Restore to Library") { model.manage(items, .restore) }
                    .keyboardShortcut(shortcuts ? KeyboardShortcut("r", modifiers: [.command, .shift]) : nil)
                Button("Delete Permanently…", role: .destructive) { model.purgeSelection = items }
            } else {
                Button("Move To…") { model.moveRequest = CustomTypeRequest(items: items) }
                    .keyboardShortcut(shortcuts ? KeyboardShortcut("m", modifiers: [.command, .option]) : nil)
                Menu("Change Material Type") {
                    let currentTypes = Set(items.map(\.metadata.typeName))
                    ForEach(MaterialType.allCases) { kind in
                        Button {
                            model.changeMaterialType(items, to: kind.rawValue)
                        } label: {
                            if currentTypes.count == 1 && currentTypes.contains(kind.rawValue) {
                                Label(kind.rawValue, systemImage: "checkmark")
                            } else {
                                Text(kind.rawValue)
                            }
                        }
                    }
                    if !model.customMaterialTypes.isEmpty {
                        Divider()
                        ForEach(model.customMaterialTypes, id: \.self) { custom in
                            Button {
                                model.changeMaterialType(items, to: custom)
                            } label: {
                                if currentTypes.count == 1 && currentTypes.contains(custom) {
                                    Label(custom, systemImage: "checkmark")
                                } else {
                                    Text(custom)
                                }
                            }
                        }
                    }
                    Divider()
                    Button("Custom Material Type…") {
                        model.customTypeRequest = CustomTypeRequest(items: items)
                    }
                }
                .accessibilityIdentifier("changeMaterialTypeMenu")
                if items.count == 1, let item = items.first {
                    LocalReviewAction(model: model, item: item)
                }
                let reviewable = items.filter { $0.metadata.workflow != .slides }
                if !reviewable.isEmpty {
                    RepairActions(model: model, items: reviewable)
                    Button("Verify Selected Citations…") { model.citationAudit = IdentificationRequest(items: reviewable) }
                }
                if let item = items.first, items.count == 1 {
                    Button("Related Versions…") { model.versionsItem = item }
                    if let url = model.store?.pdfURL(for: item) {
                        Button("Open PDF in Default App") {
                            if !NSWorkspace.shared.open(url) { model.message = "macOS could not open the managed PDF." }
                        }
                        Button("Reveal PDF in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }
                    if let location=item.location {
                        if let directory = try? PhysicalPath.child(location.relative,in:location.rootURL).deletingLastPathComponent() {
                            Button("Reveal Containing Directory") { NSWorkspace.shared.activateFileViewerSelecting([directory]) }
                        }
                        if location.state == .missing || location.state == .superseded {
                            Button("Relink Missing PDF…") { model.relinkPDF(item) }
                        }
                    } else if item.hash != nil {
                        Button("Follow Original PDF…") { model.relinkPDF(item) }
                    }
                    if !item.metadata[.notePath].isEmpty { Button("Open Associated Note") { model.openNote(item) } }
                    if item.canAutoMatch {
                        if item.metadata.publicLookupAllowed == true {
                            Button("Auto-Match Citation") { model.startAutoMatch([item]) }
                        } else {
                            Button("Authorize & Auto-Match") { model.authorizeAndAutoMatch([item]) }
                        }
                    }
                    if !PublicIdentifier.isInternalMetadata(item.metadata) { Button("Find Reference Online…") { model.lookupItem = item } }
                    if item.metadata.workflow != .slides {
                        if item.metadata[.bibtex].isEmpty {
                            Button("Generate BibTeX…") { model.repair = RepairRequest(items: [item], mode: .generate) }
                        }
                        Button("Edit BibTeX…") { model.edit(item, section: "Citation") }
                        Button("Copy BibTeX") { model.copyBib(item) }
                    }
                    if let url = URL(string: item.metadata[.website]), ["http","https"].contains(url.scheme?.lowercased()), url.host != nil {
                        Button("Copy Website Link") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(url.absoluteString, forType: .string)
                        }
                    }
                    Divider()
                } else if items.count > 1 {
                    let eligible = items.filter(\.canAutoMatch)
                    if !eligible.isEmpty {
                        Button("Authorize & Auto-Match (\(eligible.count))…") {
                            model.batchCitation = BatchCitationRequest(items: eligible)
                        }
                    }
                    let authorized = eligible.filter { $0.metadata.publicLookupAllowed == true }
                    if !authorized.isEmpty {
                        Button("Auto-Match Authorized (\(authorized.count))") {
                            model.startAutoMatch(authorized)
                        }
                    }
                    Divider()
                }
                if !reviewable.isEmpty {
                    Button("Allow Online Lookup for Selection…") { model.lookupGrant = reviewable }
                    Button("Revoke Online Lookup for Selection") { model.setLookupPermission(reviewable, false) }
                }
                if case .collection(let name) = model.scope {
                    Button("Remove from This Collection") { model.manage(items, .removeFromCollection(name)) }
                }
                Button("Move to Recently Deleted") { model.requestTrash(items) }
                    .keyboardShortcut(shortcuts ? KeyboardShortcut(.delete, modifiers: .command) : nil)
            }
        }.disabled(items.isEmpty || model.busy)
    }
}

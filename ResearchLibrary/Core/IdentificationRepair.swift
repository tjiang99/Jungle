import Foundation

struct IdentificationRow: Codable {
    let uuid: UUID
    let previousTitle, revisedTitle, proposedTitle, titleCompleteness: String
    let previousWorkflow, revisedWorkflow, secondaryType, confidentiality: String
    let classificationEvidence: [String]
    let confirmedTitle: Bool
    let citationApplicable: Bool
    let citationAssessment, citationEvidence: String
    let lookupPermissionSaved, lookupPermitted: Bool
    let obsidianAssociation: String?
    var associatedNoteExists: Bool?
    let appliedFields, remainingActions: [String]
    var bylineCheck: LocalBylineCheck? = nil
}

extension LibraryStore {
    /// Every proposal is based on the same record revision and physical file that will be updated.
    /// Missing files are reported individually. A stale revision rolls back all writes.
    func identify(_ items: [Material], apply: Bool, inspectVault: Bool = true) throws -> [IdentificationRow] {
        var updates: [(Material, Metadata, (id: String, stamp: String))] = []
        var report: [IdentificationRow] = []
        for item in items where !item.deleted {
            try Task.checkCancellation()
            let before = item.metadata
            var after = before
            var actions: [String] = []
            var fields: [String] = []
            var proposed = ""
            var quality = "Source PDF unavailable"
            do {
                let preview = try previewRepair(item, mode: .metadata)
                let m = preview.proposed
                after.identification = m.identification
                let best = m.titleCandidates?.first
                proposed = m[.title]
                let reliable = best.map { $0.score >= 70 && $0.page != nil } ?? false
                let protected = before.origins["title"] == .manual || (!before[.title].isEmpty && before.pendingFields?.contains("title") != true && !TitleEvidence.rejected(before[.title]) && !ScientificText.hasCorruptedGlyphs(before[.title]) && !ScientificText.isDegradedASCIIFormula(before[.title]))
                quality = proposed.isEmpty ? "Filename fallback; no reliable title" : reliable ? "Prominent opening-page title block" : "Candidate needs local confirmation"
                if !reliable && !protected { actions.append("Inspect the title block or use the PDF reader’s Use as Title action.") }
                var eligible: [Field] = [.noteID, .documentDate, .revisionLabel, .pdfVersion, .journal, .volume, .pages, .year, .publicationReference, .publicationStatus, .doi, .arxiv]
                if reliable { eligible.append(.title) }
                if m.identification?.disposition == .internalNote || m.kind != .unclassified { eligible += [.type,.category] }
                for field in eligible where !m[field].isEmpty && m[field] != before[field] {
                    let key = field.rawValue
                    let canUpdate = RepairProposal.isRepairableField(key, old: before[field], in: before)
                    guard canUpdate else {
                        actions.append("Compare the protected " + field.label + " with the printed cover.")
                        continue
                    }
                    after[field] = m[field]
                    after.origins[key] = m.origins[key]
                    after.pendingFields?.remove(key)
                    fields.append(key)
                }
                if before.workflowOverride != nil && m.workflow != before.workflow { actions.append("Check the explicitly chosen workflow against the cover evidence.") }
                if let candidates = m.titleCandidates { after.titleCandidates = candidates }
                if after != before, let source = preview.sourceIdentity { updates.append((item, after, source)) }
            } catch is CancellationError { throw CancellationError() }
            catch { actions.append(error.localizedDescription) }
            var revised = item; revised.metadata = after
            let cite = BibTeX.assess(revised)
            let privateMaterial = PublicIdentifier.isInternalMetadata(after)
            if !privateMaterial && after[.bibtex].isEmpty {
                actions.append(after.publicLookupAllowed == true ? "Auto-match or compare the public candidates." : "Authorize online matching only if this reference is public.")
            }
            let identity = after.identification
            report.append(IdentificationRow(uuid:item.id, previousTitle:item.displayTitle, revisedTitle:revised.displayTitle, proposedTitle:proposed, titleCompleteness:quality,
                previousWorkflow:before.workflow.rawValue, revisedWorkflow:after.workflow.rawValue, secondaryType:after.typeName,
                confidentiality:identity?.disposition.rawValue ?? "Unknown", classificationEvidence:identity?.reasons ?? [],
                confirmedTitle:after.origins["title"] == .manual || (!after[.title].isEmpty && after.pendingFields?.contains("title") != true),
                citationApplicable:after.workflow == .reference && !privateMaterial, citationAssessment:cite.summary,
                citationEvidence:cite.provenance ?? cite.detail, lookupPermissionSaved:after.publicLookupAllowed == true,
                lookupPermitted:after.publicLookupAllowed == true && !privateMaterial,
                obsidianAssociation:after[.notePath].isEmpty ? nil : after[.notePath],
                associatedNoteExists:!inspectVault || after[.notePath].isEmpty || after[.vault].isEmpty ? nil : FileManager.default.fileExists(atPath: URL(fileURLWithPath:after[.vault]).appendingPathComponent(after[.notePath]).path),
                appliedFields:apply ? fields : [], remainingActions:actions))
        }
        if apply && !updates.isEmpty {
            _ = try makeBackup()
            try db.transaction {
                for (item, metadata, source) in updates {
                    try Task.checkCancellation()
                    guard let pdf = pdfURL(for:item), try PhysicalPath.info(pdf) == source else {
                        throw LibraryError.message("The source PDF changed while identifying the selection. Run the check again.")
                    }
                    try update(item, metadata:metadata, reading:item.reading, confirmReview:false, catalogOrigins:metadata.origins)
                }
            }
        }
        return report
    }
}

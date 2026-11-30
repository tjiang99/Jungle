import PDFKit
import Vision

enum SelectedTitle {
    struct RegionComparison {
        let pdfText: String
        let ocrText: String
        let pdfHasCorruptedGlyphs: Bool
        var preferred: String {
            if !pdfText.isEmpty && !pdfHasCorruptedGlyphs { return pdfText }
            return ocrText.isEmpty ? pdfText : ocrText
        }
    }

    static func compareRegion(_ page: PDFPage, bounds: CGRect, in document: PDFDocument) -> RegionComparison {
        let crop = bounds.standardized.intersection(page.bounds(for: .cropBox))
        var pdfText = ""
        var corrupted = false
        if crop.width > 2, crop.height > 2, let sel = page.selection(for: crop) {
            let extracted = ScientificText.extractSelection(sel, in: document)
            pdfText = extracted.reconstructed
            corrupted = extracted.hasCorruptedGlyphs
        }
        let ocrText = (try? recognize(page, bounds: bounds)) ?? ""
        return RegionComparison(pdfText: pdfText, ocrText: ocrText, pdfHasCorruptedGlyphs: corrupted)
    }

    static func recognize(_ page: PDFPage, bounds: CGRect) throws -> String {
        let crop = bounds.standardized.intersection(page.bounds(for:.cropBox))
        guard crop.width > 2, crop.height > 2, let copy = page.copy() as? PDFPage else {
            throw LibraryError.message("Select a visible title region on one page.")
        }
        copy.setBounds(crop,for:.cropBox)
        let scale = min(4,2000 / max(crop.width,crop.height))
        let rotated = page.rotation % 180 != 0
        let size = CGSize(width:(rotated ? crop.height : crop.width)*scale,height:(rotated ? crop.width : crop.height)*scale)
        let bitmap = copy.thumbnail(of:size,for:.cropBox)
        guard let cg = bitmap.cgImage(forProposedRect:nil,context:nil,hints:nil) else { throw LibraryError.message("Could not render this region. Select it again.") }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate; request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage:cg).perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator:" ")
        guard !text.isEmpty else { throw LibraryError.message("No text recognized in that region. Try a closer selection or enter the title.") }
        return text
    }
}
extension LibraryStore {
    func confirmTitle(_ title: String, for item: Material) throws {
        let text = title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty else { throw LibraryError.message("Enter a title before confirming.") }
        var m = item.metadata
        m[.title] = text; m.pendingFields?.remove("title"); m.origins["title"] = .manual
        try update(item,metadata:m,reading:item.reading,catalogOrigins:["title":.manual])
    }
}

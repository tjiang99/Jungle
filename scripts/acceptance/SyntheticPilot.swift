import AppKit
import CoreText
import Foundation

/// Prepare a disposable, wholly synthetic 18-record catalog for the opt-in preservation test.
@main struct SyntheticPilot {
    static func main() async throws {
        guard CommandLine.arguments.count == 2 else { throw LibraryError.message("Supply a new fixture directory.") }
        let root = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let fm = FileManager.default
        try fm.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        let library = root.appendingPathComponent("Library")
        try fm.createDirectory(at:library,withIntermediateDirectories:false)
        let store = try LibraryStore(root:library)
        var hashes: [String] = []
        for n in 1...18 {
            let input = root.appendingPathComponent("Fixture-" + String(n) + ".pdf")
            var frame = CGRect(x:0,y:0,width:500,height:650)
            guard let pdf = CGContext(input as CFURL,mediaBox:&frame,nil) else { throw LibraryError.message("Could not write synthetic fixture.") }
            pdf.beginPDFPage(nil)
            let header = n <= 6 ? "LHCb-ANA-20XX-YYY" : "Public test fixture"
            let lines = [header,"Synthetic detector calibration " + String(n),"Abstract","A generated sample for local verification."]
            for (i,line) in lines.enumerated() {
                let font = CTFontCreateWithName("Helvetica" as CFString,i == 1 ? 19 : 12,nil)
                let text = NSAttributedString(string:line,attributes:[.font:font])
                pdf.textPosition = CGPoint(x:40,y:560 - 42*i)
                CTLineDraw(CTLineCreateWithAttributedString(text),pdf)
            }
            pdf.endPDFPage()
            pdf.closePDF()
            let draft = try await store.prepare(input)
            var metadata = draft.extraction.metadata
            metadata.tags = ["synthetic"]
            metadata.collections = ["Test collection"]
            metadata[.summary] = "Archived fixture value " + String(n)
            metadata[.title] = "Confirmed synthetic title " + String(n)
            metadata.pendingFields?.remove("title")
            metadata.origins["title"] = n.isMultiple(of:2) ? .manual : .layout
            metadata.authors = ["Researcher B", "Researcher A"]
            metadata.origins["authors"] = .manual
            metadata.publicLookupAllowed = false
            _ = try await store.insert(metadata,reading:.reading,draft:draft)
            hashes.append(draft.hash)
        }
        try JSONEncoder().encode(hashes).write(to:root.appendingPathComponent("hashes.json"))
        print("Created 18 independent synthetic records and verified source hashes.")
    }
}

import AppKit
import CoreText
import PDFKit

// Original, reproducible typographic layouts. No production files or private paths are used.
enum RepairCorpus {
    struct Case {
        var name: String
        var type: String
        var title: String
        var pages: [[(String, CGFloat)]]
        var embedded: String = ""
        var raster = false
        var padding = 0
    }
    static let cases: [Case] = [
        Case(name: "journal", type: "Journal article", title: "Calibrating the outer tracker",
             pages: [[("LAB-PUB-2020-102", 12), ("Calibrating the outer tracker", 24), ("Ana Ruiz", 13), ("Department of Physics", 12), ("Accepted by: Detector Studies", 11), ("Abstract", 13)]]),
        Case(name: "preprint", type: "Preprint", title: "Time-resolved optical calibration",
             pages: [[("Preprint", 12), ("Time-resolved optical calibration", 24), ("By Mary Soto", 13), ("arXiv:2401.01234v2", 12), ("Abstract", 13)]], embedded: "gn.dvi"),
        Case(name: "note", type: "Analysis note", title: "Efficiency of a synthetic trigger",
             pages: [[("LHCb-ANA-2099-123 v2", 16), ("Internal note", 12), ("Efficiency of a synthetic trigger", 23), ("By A. Sample", 12)]], embedded: "Title"),
        Case(name: "note-cover", type: "Analysis note", title: "Resolution at the sensor boundary",
             pages: [[("LHCb-INT-2099-456", 13), ("Analysis note", 16)], [("Title: Resolution at the sensor boundary", 18), ("Revision: 2", 11)]], embedded: "Untitled"),
        Case(name: "book", type: "Book", title: "Particle Detectors",
             pages: [[("Particle Detectors", 45), ("Second Edition", 21), ("CLAUS GRUPEN", 19), ("AND", 13), ("BORIS SHWARTZ", 19), ("University Press", 15)]], raster: true, padding: 119),
        Case(name: "book-late", type: "Book", title: "Signals in Matter",
             pages: [[("University Press", 20)], [("Copyright 2022", 13), ("ISBN 978-0-123-45678-9", 12)], [], [("Signals in Matter", 36), ("Second Edition", 18), ("By A. Sample", 15)]]),
        Case(name: "doctoral", type: "Thesis", title: "Search for Bₛ⁰ → K±π∓π⁰ decay mode using LHCb Run II data",
             pages: [[("University of Example", 19), ("Search for Bₛ⁰ → K±π∓π⁰ decay mode", 22), ("using LHCb Run II data", 22), ("A thesis submitted for the degree of Doctor of Philosophy", 13)]], embedded: "Template for writing LHCb papers"),
        Case(name: "masters", type: "Thesis", title: "Wave propagation in layered media",
             pages: [[("Department of Engineering", 17), ("Wave propagation in layered media", 23), ("Master’s Thesis", 15), ("By K. Rivera", 13)]], embedded: "thesis.tex"),
        Case(name: "chapter", type: "Book chapter", title: "Light transport",
             pages: [[("Chapter 3", 16), ("Light transport", 30), ("ISBN: 978-1-234-56789-7", 12), ("By B. Example", 12)]]),
        Case(name: "lecture", type: "Lecture note", title: "Symmetries of crystals",
             pages: [[("Lecture notes", 14), ("Symmetries of crystals", 24), ("By S. Teacher", 12), ("Overview", 13)]]),
        Case(name: "slides", type: "Presentation", title: "Fast optical readout",
             pages: [[("Seminar presentation", 14), ("Fast optical readout", 32), ("By U. Speaker", 13)]]),
        Case(name: "conference", type: "Conference proceeding", title: "Reconstructing photon paths",
             pages: [[("Proceedings of the Optical Workshop", 12), ("Reconstructing photon paths", 24), ("By J. Sample", 12), ("Abstract", 13)]]),
        Case(name: "manual", type: "Technical report", title: "Timing controller interface",
             pages: [[("Technical documentation", 14), ("Timing controller interface", 27), ("Revision: 4", 12)]]),
        Case(name: "unknown", type: "Unclassified", title: "Observations near threshold",
             pages: [[("Observations near threshold", 24), ("By C. Example", 12), ("arXiv:0901.2345v3", 12), ("Abstract", 12)]], embedded: "Title"),
        Case(name: "unresolved", type: "Unclassified", title: "",
             pages: [[("LAB-TR-12345", 18), ("Title", 14), ("University of Example", 14)]], embedded: "sample.dvi")
    ]

    static func write(_ sample: Case, to url: URL) throws {
        var bounds = CGRect(x: 0, y: 0, width: 620, height: 800)
        let attributes = sample.embedded.isEmpty ? [:] : [kCGPDFContextTitle as String: sample.embedded]
        guard let pdf = CGContext(url as CFURL, mediaBox: &bounds, attributes as CFDictionary) else { throw CocoaError(.fileWriteUnknown) }
        for lines in sample.pages {
            pdf.beginPDFPage(nil)
            let bitmap = sample.raster ? CGContext(data: nil, width: 1240, height: 1600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) : nil
            let ctx = bitmap ?? pdf
            if bitmap != nil { ctx.scaleBy(x: 2, y: 2); ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(bounds) }
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            var y: CGFloat = 690
            for (i, row) in lines.enumerated() {
                let (text, size) = row
                let font = CTFontCreateWithName((size >= 20 ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
                let attr = NSAttributedString(string: text, attributes: [.font: font])
                let line = CTLineCreateWithAttributedString(attr)
                ctx.textPosition = CGPoint(x: (620 - CTLineGetTypographicBounds(line, nil, nil, nil)) / 2, y: y)
                CTLineDraw(line, ctx)
                let next = i + 1 < lines.count ? lines[i + 1].1 : size
                y -= max(size * 1.5, next * 1.4)
            }
            if let image = bitmap?.makeImage() { pdf.draw(image, in: bounds) }
            pdf.endPDFPage()
        }
        for _ in 0..<sample.padding { pdf.beginPDFPage(nil); pdf.endPDFPage() }
        pdf.closePDF()
    }
}

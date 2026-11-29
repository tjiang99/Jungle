import AppKit
import SwiftUI
import XCTest
@testable import ResearchLibrary

extension LibraryTests {
    @MainActor func testCorrectedBookAndThesisReviewWindows() async throws {
        let store = try LibraryStore(root: root)
        for sample in RepairCorpus.cases where ["book", "doctoral"].contains(sample.name) {
            try RepairCorpus.write(sample, to: source)
            let draft = try await store.prepare(source)
            XCTAssertEqual(draft.extraction.metadata[.title], sample.title)
            try await render(MetadataEditor(model: Workspace(), session: EditorSession(draft: draft)),
                             name: "041-" + sample.name, width: 850, height: 630, dark: false)
        }
    }

    @MainActor func testReviewAtCompactReportedAndWideSizes() async throws {
        let title = "Étude de la violation CP — 衰变振幅与不确定度 \\(B_s \\to K^+ K^-\\) " + String(repeating: "multi-channel analysis ", count: 5)
        try fixture([["Étude de la violation CP", "衰变振幅与不确定度",
                      "DOI: 10.5555/illustration", "arXiv: 2401.09999", "Abstract",
                      "A multilingual study of flavour and CP violation.",
                      "We compare estimates across decay channels.",
                      "Each uncertainty is reported independently."]], attributes: [
            kCGPDFContextTitle as String: title,
            kCGPDFContextAuthor as String: Array(repeating: "Zoë 李; René Muñoz", count: 12).joined(separator: "; ")
        ])
        let store = try LibraryStore(root: root)
        let draft = try await store.prepare(source)
        for (width, height, dark) in [(450, 410, true), (731, 557, false), (960, 650, true)] {
            try await render(MetadataEditor(model: Workspace(), session: EditorSession(draft: draft)),
                             name: "layout-\(width)x\(height)", width: width, height: height, dark: dark)
        }
    }

    @MainActor func testCatalogAtSmallAndLargeSizesAndTemplate() async throws {
        let model = Workspace()
        model.store = try LibraryStore(root: root)
        var m = Metadata()
        m[.title] = "Comportement des particules étranges — 衰变振幅与不确定度"
        m.authors = ["Joëlle Renard", "林楽", "Μαρία Παππά"]
        m[.type] = "Thesis"
        m[.institution] = "Université de Genève"
        m.tags = ["flavour"]
        m.collections = ["Doctorat/Cours"]
        model.selectedID = try await model.store!.insert(m, reading: .reading)
        model.records = try await model.store!.records()
        for (width, height) in [(880, 520), (1320, 800)] {
            try await render(LibraryWindow(model: model), name: "catalog-\(width)x\(height)", width: width, height: height, dark: width == 880)
        }
        try await render(TemplateSheet(model: model, text: "A synthetic note for {{title}}"), name: "template-sheet",
                         width: 435, height: 305, dark: false)
    }

    @MainActor private func render<V: View>(_ view: V, name: String, width: Int, height: Int, dark: Bool) async throws {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.setContentSize(NSSize(width: width, height: height))
        window.center()
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(240))
        // A real catalog installs its frame restoration after it joins the window.
        window.setContentSize(NSSize(width: width, height: height))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.bounds.width, CGFloat(width), accuracy: 1)
        if let path = ProcessInfo.processInfo.environment["RESEARCHLIBRARY_VISUAL_DIRECTORY"] {
            let folder = URL(fileURLWithPath: path)
            try "window \(window.windowNumber)".write(to: folder.appendingPathComponent(name + ".request"), atomically: true, encoding: .utf8)
            for _ in 0..<60 where !FileManager.default.fileExists(atPath: folder.appendingPathComponent(name + ".done").path) {
                try await Task.sleep(for: .milliseconds(100))
            }
            let attachment = XCTAttachment(contentsOfFile: folder.appendingPathComponent(name + ".png"))
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

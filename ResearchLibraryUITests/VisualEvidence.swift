import AppKit
import XCTest

extension XCTestCase {
    @MainActor func capture(_ name: String, _ window: XCUIElement) {
        let environment = ProcessInfo.processInfo.environment
        guard let run = environment["RESEARCHLIBRARY_VISUAL_DIRECTORY"] else {
            // Xcode's multi-display screenshot service can fail even for a visible
            // window. Reproducible visual runs use the window-ID capture driver.
            return
        }
        let expected = environment["RESEARCHLIBRARY_VISUAL_APP"]
        let candidates = NSWorkspace.shared.runningApplications.filter {
            ["Jungle", "ResearchLibrary"].contains($0.localizedName ?? "") && (expected == nil ? $0.bundleURL?.deletingLastPathComponent().lastPathComponent == "Debug" : $0.bundleURL?.path == expected)
        }
        let testedPID = window.debugDescription.firstMatch(of: #/\bpid:\s*(\d+)/#).flatMap { Int32($0.1) }
        let app = testedPID.flatMap { pid in candidates.first { $0.processIdentifier == pid } }
            ?? candidates.first(where: \.isActive) ?? (candidates.count == 1 ? candidates.first : nil)
        guard let app else {
            return XCTFail("Cannot locate the isolated app for " + name)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(URL(fileURLWithPath: run).lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "pid \(app.processIdentifier)".write(to: folder.appendingPathComponent(name + ".request"), atomically: true, encoding: .utf8)
            let done = folder.appendingPathComponent(name + ".done")
            for _ in 0..<60 where !FileManager.default.fileExists(atPath: done.path) {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            let bytes = try Data(contentsOf: folder.appendingPathComponent(name + ".png"))
            XCTAssertFalse(bytes.isEmpty)
            let attachment = XCTAttachment(data: bytes, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        } catch { XCTFail("Could not capture " + name + " · " + error.localizedDescription) }
    }
}

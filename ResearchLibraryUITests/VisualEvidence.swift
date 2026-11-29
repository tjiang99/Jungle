import AppKit
import XCTest

extension XCTestCase {
    @MainActor func capture(_ name: String, _ window: XCUIElement) {
        // A window-ID capture excludes overlapping windows on multi-display desktops.
        if let run = ProcessInfo.processInfo.environment["RESEARCHLIBRARY_VISUAL_DIRECTORY"],
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: "org.researchlibrary.ResearchLibrary")
            .first(where: { $0.bundleURL?.deletingLastPathComponent().lastPathComponent == "Debug" }) {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(URL(fileURLWithPath: run).lastPathComponent)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try "pid \(app.processIdentifier)".write(to: folder.appendingPathComponent(name + ".request"), atomically: true, encoding: .utf8)
                for _ in 0..<30 where !FileManager.default.fileExists(atPath: folder.appendingPathComponent(name + ".done").path) {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
                }
            } catch { XCTFail(error.localizedDescription) }
        }
        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

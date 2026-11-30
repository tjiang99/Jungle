#!/usr/bin/env swift
import CoreGraphics
import Foundation

// Run from the project root. Extra arguments are passed to xcodebuild.
let files = FileManager.default
let run = "QA-" + UUID().uuidString
let folder = URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent("build/" + run)
try files.createDirectory(at: folder, withIntermediateDirectories: true)
let runnerFolder = files.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Containers/org.researchlibrary.ResearchLibraryUITests.xctrunner/Data/tmp/" + run)

func windowID(for request: String) -> Int? {
    let parts = request.split(separator: " ")
    guard parts.count == 2, let number = Int(parts[1]) else { return nil }
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for window in windows where ["Jungle", "ResearchLibrary"].contains(window[kCGWindowOwnerName as String] as? String ?? "") {
        guard let id = window[kCGWindowNumber as String] as? Int else { continue }
        if parts[0] == "window", id == number { return id }
        if parts[0] == "pid", window[kCGWindowOwnerPID as String] as? Int == number,
           window[kCGWindowLayer as String] as? Int == 0,
           let rect = window[kCGWindowBounds as String] as? [String: Double],
           (rect["Width"] ?? 0) >= 350, (rect["Height"] ?? 0) >= 230 { return id }
    }
    return nil
}

let tests = Process()
tests.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
tests.arguments = ["xcodebuild", "test", "-scheme", "ResearchLibrary", "-destination", "platform=macOS",
                   "-derivedDataPath", ".build", "-parallel-testing-enabled", "NO"] + CommandLine.arguments.dropFirst()
var environment = ProcessInfo.processInfo.environment
environment["TEST_RUNNER_RESEARCHLIBRARY_VISUAL_DIRECTORY"] = folder.path
environment["TEST_RUNNER_RESEARCHLIBRARY_VISUAL_APP"] = files.currentDirectoryPath + "/.build/Build/Products/Debug/Jungle.app"
tests.environment = environment
try tests.run()
var failed = false
while tests.isRunning {
    for source in [folder, runnerFolder] {
        let requests = (try? files.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)) ?? []
        for request in requests where request.pathExtension == "request" {
            let base = request.deletingPathExtension()
            let done = base.appendingPathExtension("done")
            if files.fileExists(atPath: done.path) { continue }
            let text = try String(contentsOf: request, encoding: .utf8)
            if let id = windowID(for: text) {
                let shot = Process()
                shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                shot.arguments = ["-x", "-o", "-l" + String(id), folder.appendingPathComponent(base.lastPathComponent + ".png").path]
                try shot.run()
                shot.waitUntilExit()
                if shot.terminationStatus != 0 { failed = true }
                else if source != folder {
                    let capture = folder.appendingPathComponent(base.lastPathComponent + ".png")
                    try files.copyItem(at:capture,to:base.appendingPathExtension("png"))
                }
            } else { failed = true }
            try Data().write(to: done)
        }
    }
    Thread.sleep(forTimeInterval: 0.06)
}
print("Window captures saved in " + folder.path)
exit(tests.terminationStatus == 0 && failed ? 1 : tests.terminationStatus)

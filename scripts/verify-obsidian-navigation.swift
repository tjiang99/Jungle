import AppKit
import ApplicationServices
import Foundation

// Compile with the app's Core sources, excluding ImportDiagnostics, as described in the release report.
// This opt-in desktop regression exercises the installed apps with a separate Obsidian profile.
@main struct ObsidianNavigationCheck {
    struct Note {
        let title: String
        let uri: URL
        let record: URL
        var relative: String { "Nested Ω/" + title + ".md" }
    }

    static func attr(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success else { return nil }
        return value
    }
    static func windows(_ pid: pid_t) -> [AXUIElement] {
        attr(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement] ?? []
    }
    static func find(_ nodes: [AXUIElement], matching test: (AXUIElement) -> Bool) -> AXUIElement? {
        for node in nodes {
            if test(node) { return node }
            if let children = attr(node, kAXChildrenAttribute) as? [AXUIElement],
               let found = find(children, matching: test) { return found }
        }
        return nil
    }
    static func link(_ name: String, in pid: pid_t) -> AXUIElement? {
        find(windows(pid)) { node in
            guard attr(node, kAXRoleAttribute) as? String == "AXLink" else { return false }
            return [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].contains { attr(node, $0) as? String == name }
                || (attr(node, kAXURLAttribute) as? URL)?.absoluteString == name
        }
    }
    static func confirmation(for url: URL, in pid: pid_t) -> AXUIElement? {
        let appWindows = windows(pid)
        let sheets = appWindows.flatMap { attr($0, "AXSheets") as? [AXUIElement] ?? [] }
        for surface in sheets + appWindows {
            let address = find([surface]) { node in
                [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute].contains {
                    (attr(node, $0) as? String)?.contains(url.absoluteString) == true
                }
            }
            guard address != nil else { continue }
            if let button = find([surface], matching: { node in
                let title = (attr(node, kAXTitleAttribute) as? String)?.lowercased() ?? ""
                return attr(node, kAXRoleAttribute) as? String == "AXButton" && ["open link", "open external link"].contains(title)
            }) { return button }
        }
        return nil
    }
    @MainActor static func wait(_ description: String, until condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(30)
        while !condition() {
            guard Date() < end else { throw LibraryError.message("Timed out waiting for " + description) }
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    static func createNote(_ title: String, store: LibraryStore, vault: URL) async throws -> Note {
        var metadata = Metadata()
        metadata[.title] = title
        metadata[.type] = "Book"
        let id = try await store.insert(metadata, reading: .reading)
        guard let item = try await store.records().first(where: { $0.id == id }) else { throw LibraryError.message("Synthetic record was not saved.") }
        let file = vault.appendingPathComponent("Nested Ω/" + title + ".md")
        try await store.linkManaged(item, vault: vault, target: file, create: true, template: VaultNotes.defaultTemplate)
        let body = try String(contentsOf: file, encoding: .utf8)
        let needle = #/\[Open in (?:Jungle|ResearchLibrary)\]\(<([^>]+)>\)/#
        guard let address = body.firstMatch(of: needle)?.1, let url = URL(string: String(address)),
              url.scheme == NoteFiles.linkScheme, NoteFiles.recordID(url)?.id == id else { throw LibraryError.message("Note has no matching return link.") }
        return Note(title: title, uri: try VaultNotes.uri(for: file), record: url)
    }

    @MainActor static func run() async throws {
        let fm = FileManager.default
        let workspace = NSWorkspace.shared
        guard AXIsProcessTrusted() else { throw LibraryError.message("The desktop test runner needs Accessibility access.") }
        guard CommandLine.arguments.count == 2 else { throw LibraryError.message("Pass the exact isolated candidate app bundle path.") }
        let expected = URL(fileURLWithPath:CommandLine.arguments[1]).resolvingSymlinksInPath().standardizedFileURL
        let scheme = NoteFiles.linkScheme
        guard ["researchlibrary-qa","researchlibrary-rc"].contains(scheme),
              let qa = workspace.urlForApplication(toOpen:URL(string:scheme + "://open")!),
              qa.resolvingSymlinksInPath().standardizedFileURL.path == expected.path,
              let identifier = Bundle(url:qa)?.bundleIdentifier, identifier.hasPrefix("org.researchlibrary.ResearchLibrary.candidate"),
              NSRunningApplication.runningApplications(withBundleIdentifier:identifier).isEmpty else {
            throw LibraryError.message("The isolated URL scheme must resolve to the specified, closed candidate.")
        }
        guard let app = workspace.urlForApplication(toOpen: URL(string: "obsidian://open")!),
              let binary = Bundle(url: app)?.executableURL else { throw LibraryError.message("Install Obsidian before running this regression.") }

        let temporary = fm.temporaryDirectory.appendingPathComponent("RL041-Navigation-" + UUID().uuidString)
        try fm.createDirectory(at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: temporary) }
        let catalog = temporary.appendingPathComponent("Catalog"), vault = temporary.appendingPathComponent("Navigation Vault")
        let profile = temporary.appendingPathComponent("Profile")
        for folder in [catalog, vault.appendingPathComponent("Nested Ω"), vault.appendingPathComponent(".obsidian"), profile] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let store = try LibraryStore(root: catalog)
        let first = try await createNote("First α & β", store: store, vault: vault)
        let second = try await createNote("Second Δ + CP", store: store, vault: vault)
        let userProfile = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/obsidian")
        let archives = (try? fm.contentsOfDirectory(at: userProfile, includingPropertiesForKeys: nil)) ?? []
        if let latest = archives.filter({ $0.lastPathComponent.hasPrefix("obsidian-") && $0.pathExtension == "asar" })
            .max(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            try fm.copyItem(at: latest, to: profile.appendingPathComponent(latest.lastPathComponent))
        }
        let preferences: [String: Any] = ["updateDisabled": true, "language": "en",
            "vaults": ["0123456789abcdef": ["path": vault.path, "ts": Int(Date().timeIntervalSince1970 * 1000), "open": true] as [String: Any]]]
        try JSONSerialization.data(withJSONObject: preferences).write(to: profile.appendingPathComponent("obsidian.json"))
        try JSONSerialization.data(withJSONObject: ["defaultViewMode": "preview", "livePreview": false] as [String: Any])
            .write(to: vault.appendingPathComponent(".obsidian/app.json"))

        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.arguments = ["-libraryLocation", catalog.path]
        let suite = "org.researchlibrary.tests.navigation." + UUID().uuidString
        config.environment = ["RESEARCHLIBRARY_TEST_PREFERENCES": suite]
        let research = try await workspace.open([second.record], withApplicationAt: qa, configuration: config)
        defer { research.terminate(); UserDefaults.standard.removePersistentDomain(forName: suite) }
        try await wait("cold ResearchLibrary record") { link(second.relative, in: research.processIdentifier) != nil }

        func openNote(_ note: Note) throws -> Process {
            let process = Process()
            process.executableURL = binary
            process.arguments = ["--user-data-dir=" + profile.path, "--disable-background-networking",
                                 "--force-renderer-accessibility", "--disable-updates", note.uri.absoluteString]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            return process
        }
        let obsidian = try openNote(second)
        defer { if obsidian.isRunning { obsidian.terminate(); obsidian.waitUntilExit() } }
        let pid = obsidian.processIdentifier
        func hasTitle(_ note: Note) -> Bool {
            windows(pid).contains { (attr($0, kAXTitleAttribute) as? String)?.hasPrefix(note.title + " - Navigation Vault") == true }
        }
        try await wait("cold Obsidian note") { hasTitle(second) }
        let warm = try openNote(first)
        defer { if warm.isRunning { warm.terminate() } }
        try await wait("warm Obsidian note") { hasTitle(first) && link(first.record.absoluteString, in: pid) != nil }
        NSRunningApplication(processIdentifier: pid)?.activate(options: [])
        guard let anchor = link(first.record.absoluteString, in: pid),
              AXUIElementPerformAction(anchor, kAXPressAction as CFString) == .success else {
            throw LibraryError.message("The rendered Markdown return link could not be activated.")
        }
        try await wait("Obsidian's first-use confirmation for the synthetic link") { confirmation(for: first.record, in: pid) != nil }
        guard let button = confirmation(for: first.record, in: pid),
              AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
            throw LibraryError.message("The expected external-link prompt could not be confirmed.")
        }
        try await wait("return to the first ResearchLibrary record") { link(first.relative, in: research.processIdentifier) != nil }
        let title = windows(pid).compactMap { attr($0, kAXTitleAttribute) as? String }.first ?? "Obsidian"
        print("Passed cold and warm note opens, first-use confirmation, and the Markdown return link in " + title)
    }

    static func main() async {
        do { try await run() } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
}

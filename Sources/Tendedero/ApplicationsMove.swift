import AppKit

/// Offers to put a freshly downloaded Heybe into Applications and opens it there.
enum ApplicationsMove {
    enum Failure: Error { case otherApp }

    /// Only places a download is opened from. A copy someone keeps elsewhere on purpose is left alone.
    static func isTemporary(_ app: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        guard app.pathExtension == "app" else { return false }
        let path = app.standardizedFileURL.path
        // macOS runs a downloaded app from a hidden copy until it is moved.
        return path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
            || ["Downloads", "Desktop"].contains { path.hasPrefix(home.appendingPathComponent($0).path + "/") }
    }
    /// Copies the app and returns the new place. An older copy there goes to the Trash.
    static func install(_ app: URL, in folder: URL, trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws -> URL {
        let files = FileManager.default, target = folder.appendingPathComponent(app.lastPathComponent)
        let staged = folder.appendingPathComponent(".\(UUID().uuidString).app")
        defer { try? files.removeItem(at: staged) }
        if files.fileExists(atPath: target.path) {
            guard let there = identifier(target), there == identifier(app) else { throw Failure.otherApp }
        }
        try files.copyItem(at: app, to: staged)
        // The person already allowed this copy to open and has just asked for the move.
        removeQuarantine(staged)
        if files.fileExists(atPath: target.path) { try trash(target) }
        try files.moveItem(at: staged, to: target)
        return target
    }
    private static func identifier(_ app: URL) -> String? {
        (NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")))?["CFBundleIdentifier"] as? String
    }
    private static func removeQuarantine(_ app: URL) {
        let inside = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for url in [app] + inside { removexattr(url.path, "com.apple.quarantine", XATTR_NOFOLLOW) }
    }

    /// Before anything is opened. Returns true when the copy in Applications takes over.
    @MainActor static func offer(_ app: URL = Bundle.main.bundleURL) -> Bool {
        guard isTemporary(app) else { return false }
        let alert = NSAlert()
        alert.messageText = L("Move Heybe to Applications?")
        alert.informativeText = L("Heybe then opens from there, can update itself and keeps its permissions. You can eject or delete the download afterwards.")
        alert.addButton(withTitle: L("Move and open")); alert.addButton(withTitle: L("Not now"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        do {
            try quitOtherCopies()
            let moved = try install(app, in: URL(fileURLWithPath: "/Applications", isDirectory: true))
            try LanguagePreferences.openAfterQuitting(moved)
            return true
        } catch {
            log.error("Could not move to Applications: \(error.localizedDescription, privacy: .private)")
            let failed = NSAlert(); failed.messageText = L("Heybe could not be moved")
            failed.informativeText = L("Quit any other copy of Heybe, then drag Heybe to the Applications folder in Finder.")
            failed.runModal()
            return false
        }
    }
    /// Two copies would write to the same history.
    @MainActor private static func quitOtherCopies() throws {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").filter { $0.processIdentifier != getpid() }
        others.forEach { $0.terminate() }
        let end = Date().addingTimeInterval(8)
        while others.contains(where: { !$0.isTerminated }), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        if others.contains(where: { !$0.isTerminated }) { throw CocoaError(.fileWriteFileExists) }
    }
}

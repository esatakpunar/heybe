import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor
private final class SyntheticBoard: ClipboardSource {
    var changeCount = 400
    var values: [NSPasteboard.PasteboardType: Data] = [:]
    var dataReads = 0
    var itemTypes: [[NSPasteboard.PasteboardType]] { [Array(values.keys)] }
    func data(forType type: NSPasteboard.PasteboardType, at index: Int) -> Data? { dataReads += 1; return values[type] }
    func copy(_ text: String) { values = [.string: Data(text.utf8)]; changeCount += 1 }
    func copy(png: Data) { values = [.png: png]; changeCount += 1 }
}

@MainActor final class CaptureControlTests: HistoryTestCase {
    private let bank = "com.example.bank", editor = "com.example.editor"

    /// Real watchers on a synthetic clipboard, connected as the app connects them.
    private func withCapture(_ body: (CaptureControl, SyntheticBoard, SyntheticFixture, _ poll: () -> Void, _ saved: () -> [String]) throws -> Void) throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        try FileManager.default.createDirectory(at: f.inbox, withIntermediateDirectories: true)
        let board = SyntheticBoard(), control = CaptureControl(defaults: f.defaults, now: { f.date })
        var saved: [String] = []
        let texts = TextClipboardWatcher(source: board, onText: { saved.append($0) }, isAllowed: { control.allowsCapture })
        let images = ClipboardWatcher(source: board, folder: f.inbox, isAllowed: { control.allowsCapture }) { _ in saved.append("image") }
        control.connect([texts, images])
        texts.start(); images.start(); defer { texts.stop(); images.stop() }
        control.applicationActivated(editor)
        try body(control, board, f, { texts.check(); images.check() }, { saved })
    }

    func testCopiesFromAnExcludedAppAreNeverReadOrSaved() throws {
        try withCapture { control, board, f, poll, saved in
            control.exclude([bank])
            control.applicationActivated(bank)
            board.copy("bank secret"); poll()
            board.copy(png: try Data(contentsOf: f.image())); poll()
            XCTAssertEqual(saved(), []); XCTAssertEqual(board.dataReads, 0, "The content must not even be read")
            control.applicationActivated(editor); poll()
            XCTAssertEqual(saved(), [], "Leaving the app must not import its last copy")
            board.copy("normal"); poll()
            XCTAssertEqual(saved(), ["normal"])
        }
    }

    func testACopyBelongsToTheAppThatWasInFrontWhenItWasMade() throws {
        try withCapture { control, board, _, poll, saved in
            control.exclude([bank])
            // Both switches happen between two polls of the clipboard.
            board.copy("from the editor"); control.applicationActivated(bank); poll()
            XCTAssertEqual(saved(), ["from the editor"])
            board.copy("bank secret"); control.applicationActivated(editor); poll()
            XCTAssertEqual(saved(), ["from the editor"])
        }
    }

    func testRemovingAnAppFromTheListSavesItsNextCopy() throws {
        try withCapture { control, board, f, poll, saved in
            control.exclude([bank, bank, editor])
            XCTAssertEqual(control.excludedApps, [bank, editor])
            control.include(bank); control.applicationActivated(bank)
            board.copy("allowed again"); poll()
            XCTAssertEqual(saved(), ["allowed again"])
            XCTAssertEqual(CaptureControl(defaults: f.defaults).excludedApps, [editor], "The list survives a restart")
        }
    }

    func testPauseSkipsCopiesAndResumesByItselfAfterAnHour() throws {
        try withCapture { control, board, f, poll, saved in
            board.copy("just before"); control.pause()
            XCTAssertEqual(saved(), ["just before"], "A copy made before pausing is kept")
            board.copy("while paused"); poll()
            f.date.addTimeInterval(3599); control.endPauseIfDue(); XCTAssertNotNil(control.pausedUntil)
            f.date.addTimeInterval(1); board.copy("last paused copy"); control.endPauseIfDue(); poll()
            XCTAssertNil(control.pausedUntil)
            XCTAssertEqual(saved(), ["just before"], "Nothing copied during the pause may be imported later")
            board.copy("after"); poll()
            XCTAssertEqual(saved(), ["just before", "after"])
        }
    }

    func testResumingEarlyStartsWithTheNextCopy() throws {
        try withCapture { control, board, _, poll, saved in
            control.pause(); board.copy("while paused"); control.resume(); poll()
            XCTAssertEqual(saved(), [])
            board.copy("after"); poll(); XCTAssertEqual(saved(), ["after"])
        }
    }

    func testAPauseSurvivesARestartAndNeverLastsLongerThanAnHour() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let make = { CaptureControl(defaults: f.defaults, now: { f.date }) }
        make().pause()
        f.date.addTimeInterval(600)
        XCTAssertFalse(make().allowsCapture); XCTAssertNotNil(make().pausedUntil)
        // The clock is set back a day: the pause must not grow with it.
        f.date.addTimeInterval(-86_400)
        let moved = make(); XCTAssertEqual(moved.pausedUntil, f.date.addingTimeInterval(3600))
        f.date.addTimeInterval(3601)
        XCTAssertTrue(make().allowsCapture); XCTAssertNil(make().pausedUntil)
        let running = make(); running.pause()
        f.date.addTimeInterval(-86_400); running.endPauseIfDue()
        XCTAssertEqual(running.pausedUntil, f.date.addingTimeInterval(3600))
    }

    func testTheMenuPausesAndResumes() throws {
        _ = NSApplication.shared
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let control = CaptureControl(defaults: f.defaults, now: { f.date })
        let delegate = AppDelegate(line: f.line(), watchesFiles: false, capture: control)
        func click(_ prefix: String) throws {
            let menu = NSMenu(); delegate.menuNeedsUpdate(menu)
            let item = try XCTUnwrap(menu.items.first { $0.title.hasPrefix(prefix) })
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        }
        try click(L("Pause clipboard for 1 hour")); XCTAssertNotNil(control.pausedUntil)
        try click(L("Resume clipboard")); XCTAssertNil(control.pausedUntil)
    }
}

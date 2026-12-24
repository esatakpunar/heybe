import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

/// Teaching the panel's keys: what counts, when a tip shows and when it stops.
@MainActor final class ShortcutCoachTests: HistoryTestCase {
    private struct Setup {
        let f: SyntheticFixture, store: LibraryStore, app: AppDelegate, panel: QuickPanelWindow, board: NSPasteboard
        @MainActor var model: QuickPanelModel { app.panelModel! }
        @MainActor var coach: ShortcutCoach { model.coach }
        @MainActor func open(fromMenu: Bool = false) { app.setRevealed(true, fromMenu: fromMenu); settle(model) }
        @MainActor func key(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = []) {
            panel.sendEvent(panelKey(code, text, flags, window: panel)); settle(model)
        }
        @MainActor func click(_ command: QuickPanelCommand) { panel.onPointerCommand(command); settle(model) }
        @MainActor func choose(_ id: String) throws {
            app.showCommands(origin: .panel)
            let palette = try XCTUnwrap(app.commandPalette)
            let index = try XCTUnwrap(palette.visibleCommands.firstIndex { $0.id == id })
            palette.table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            palette.executeSelected(); settle(model)
        }
        @MainActor func close() { app.commandPalette?.window.close(); app.previewWindow?.close(); app.setRevealed(false); panel.close(); board.releaseGlobally(); f.cleanup() }
    }
    private func setup(_ texts: [String] = ["a", "b", "c"]) throws -> Setup {
        _ = NSApplication.shared
        let f = try SyntheticFixture()
        let store = try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date }, moveToTrash: fixtureTrash(f.folder))
        for text in texts { f.date.addTimeInterval(1); try store.captureText(text) }
        let board = NSPasteboard(name: .init("shortcut-coach-\(UUID())"))
        let line = Line(defaults: f.defaults, inbox: f.inbox, now: { f.date }, library: store)
        let app = AppDelegate(line: line, watchesFiles: false, copyPasteboard: board, ownsKeyboardFocus: { true })
        return Setup(f: f, store: store, app: app, panel: try XCTUnwrap(app.installQuickPanel(reduceMotion: { true })), board: board)
    }

    // MARK: Rules

    func testAKeyIsLearnedAfterThreeUsesAndStaysLearned() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let coach = ShortcutCoach(defaults: f.defaults)
        coach.recordUse(.pin); coach.recordUse(.pin); XCTAssertFalse(coach.isLearned(.pin))
        coach.recordUse(.pin); XCTAssertTrue(coach.isLearned(.pin)); XCTAssertFalse(coach.isLearned(.edit))
        XCTAssertTrue(ShortcutCoach(defaults: f.defaults).isLearned(.pin))
        coach.startOpening(fromMenu: false); XCTAssertNil(coach.suggest(.pin))
    }
    func testOneTipPerOpeningAndTheNextOneWaits() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let coach = ShortcutCoach(defaults: f.defaults)
        XCTAssertNil(coach.startOpening(fromMenu: false))
        XCTAssertEqual(coach.suggest(.pin), .pin); XCTAssertNil(coach.suggest(.remove))
        XCTAssertEqual(coach.startOpening(fromMenu: false), .remove); XCTAssertNil(coach.startOpening(fromMenu: false))
    }
    func testACommandThatClosesThePanelIsTaughtAtTheNextOpening() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let coach = ShortcutCoach(defaults: f.defaults); coach.startOpening(fromMenu: false)
        XCTAssertNil(coach.suggest(.copy)); XCTAssertEqual(coach.startOpening(fromMenu: false), .copy)
    }
    func testAWaitingTipIsDroppedOnceItsKeyIsLearned() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let coach = ShortcutCoach(defaults: f.defaults); coach.startOpening(fromMenu: false); coach.suggest(.copy)
        for _ in 0..<3 { coach.recordUse(.copy) }
        XCTAssertNil(coach.startOpening(fromMenu: false))
    }
    func testATipThatIsIgnoredGivesUp() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let coach = ShortcutCoach(defaults: f.defaults)
        var shown = 0
        for _ in 0..<20 { coach.startOpening(fromMenu: false); if coach.suggest(.pin) != nil { shown += 1 } }
        XCTAssertEqual(shown, 8)
    }
    func testTurnedOffItNeitherCountsNorTeaches() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let coach = ShortcutCoach(defaults: f.defaults); XCTAssertTrue(coach.isEnabled)
        coach.isEnabled = false; coach.startOpening(fromMenu: true)
        XCTAssertNil(coach.suggest(.pin))
        for _ in 0..<3 { coach.recordUse(.pin) }
        coach.isEnabled = true; XCTAssertFalse(coach.isLearned(.pin))
    }

    // MARK: In the panel

    func testPinningFromActionsShowsItsKeyAndTheNextKeyClearsIt() throws {
        let s = try setup(); defer { s.close() }; s.open(); XCTAssertNil(s.model.tip)
        try s.choose("pin"); XCTAssertEqual(s.model.tip, .pin); XCTAssertTrue(s.model.rows[0].favorite)
        s.key(125, "\u{F701}", .function); XCTAssertNil(s.model.tip)
    }
    func testDoubleClickTeachesReturnAtTheNextOpening() throws {
        let s = try setup(); defer { s.close() }; s.open()
        s.click(.copyAndClose); XCTAssertFalse(s.app.isRevealed)
        s.open(); XCTAssertEqual(s.model.tip, .copy)
    }
    func testKeysCountOnlyWhenTheyDoSomething() throws {
        let s = try setup(); defer { s.close() }; s.open()
        for _ in 0..<3 { s.key(35, "p", .command) }
        XCTAssertTrue(s.coach.isLearned(.pin))
        for _ in 0..<3 { s.key(6, "z", .command); s.key(31, "o", .command) }
        XCTAssertFalse(s.coach.isLearned(.undo)); XCTAssertFalse(s.coach.isLearned(.openLink))
    }
    func testAHeldKeyCountsOnce() throws {
        let s = try setup(); defer { s.close() }; s.open()
        for index in 0..<4 {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: s.panel.windowNumber,
                context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: index > 0, keyCode: 48))
            s.panel.sendEvent(event); settle(s.model)
        }
        XCTAssertEqual(s.coach.uses(.filter), 1)
    }
    func testOpeningFromTheMenuTeachesTheGlobalShortcut() throws {
        let s = try setup(); defer { s.close() }
        guard Shortcut.current != nil else { return }
        s.open(fromMenu: true); XCTAssertEqual(s.model.tip, .open)
        s.app.setRevealed(false); s.open(); XCTAssertNil(s.model.tip)
    }

    // MARK: Holding Command

    private func flags(_ s: Setup, _ flags: NSEvent.ModifierFlags) throws {
        s.panel.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: s.panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)))
    }
    private func spin(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    func testHoldingCommandShowsTheKeysUntilItIsReleased() throws {
        let s = try setup(); defer { s.close() }; s.open()
        try flags(s, .command); XCTAssertFalse(s.model.showsKeys)
        spin(0.7); XCTAssertTrue(s.model.showsKeys)
        XCTAssertEqual(s.model.rows.map { s.model.visibleSlot(of: $0.id) }, [0, 1, 2])
        try flags(s, []); XCTAssertFalse(s.model.showsKeys); XCTAssertNil(s.model.visibleSlot(of: s.model.rows[0].id))
    }
    func testAQuickCommandKeyNeverFlashesTheKeys() throws {
        let s = try setup(); defer { s.close() }; s.open()
        try flags(s, .command); s.key(35, "p", .command); spin(0.7); XCTAssertFalse(s.model.showsKeys)
        try flags(s, []); try flags(s, .command); try flags(s, [.command, .shift]); spin(0.7); XCTAssertFalse(s.model.showsKeys)
    }
    func testTheNumbersFollowTheRowsOnScreenWhileScrolling() throws {
        let s = try setup((0..<40).map { "note \($0)" }); defer { s.close() }; s.open(); spin(0.1)
        try flags(s, .command); spin(0.7); XCTAssertEqual(s.model.firstSlot, 0)
        func scrollView(in view: NSView) -> NSScrollView? { view as? NSScrollView ?? view.subviews.lazy.compactMap(scrollView).first }
        let clip = try XCTUnwrap(s.panel.contentView.flatMap(scrollView)).contentView
        clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY + QuickPanelView.rowHeight * 10)); spin(0.2)
        XCTAssertEqual(s.model.firstSlot, 10)
        XCTAssertEqual(s.model.id(atVisibleSlot: 2), s.model.rows[12].id); XCTAssertEqual(s.model.visibleSlot(of: s.model.rows[12].id), 2)
    }
    func testClosingThePanelHidesTheKeys() throws {
        let s = try setup(); defer { s.close() }; s.open()
        try flags(s, .command); spin(0.7); s.app.setRevealed(false); XCTAssertFalse(s.model.showsKeys)
        s.open(); try flags(s, .command); s.app.setRevealed(false); spin(0.7); XCTAssertFalse(s.model.showsKeys)
    }
    func testTurnedOffHoldingCommandShowsNothing() throws {
        let s = try setup(); defer { s.close() }; s.coach.isEnabled = false; s.open()
        try flags(s, .command); spin(0.7); XCTAssertFalse(s.model.showsKeys)
    }

    // MARK: The list of shortcuts

    func testActionsOpensTheListAndEscapeReturnsToTheHistory() throws {
        let s = try setup(); defer { s.close() }; s.open()
        try s.choose("menu.shortcutList"); XCTAssertTrue(s.model.showsShortcuts); XCTAssertTrue(s.app.isRevealed)
        s.key(53, "\u{1b}"); XCTAssertFalse(s.model.showsShortcuts); XCTAssertTrue(s.app.isRevealed)
    }
    func testKeysNeverActOnRowsHiddenBehindTheList() throws {
        let s = try setup(); defer { s.close() }; s.open(); let ids = s.model.rows.map(\.id)
        for (code, text, flags) in [(UInt16(51), "\u{7f}", NSEvent.ModifierFlags.command), (36, "\r", [])] {
            s.model.showsShortcuts = true; s.key(code, text, flags)
            XCTAssertFalse(s.model.showsShortcuts); XCTAssertTrue(s.app.isRevealed); XCTAssertEqual(s.model.rows.map(\.id), ids)
        }
        XCTAssertEqual(s.coach.uses(.remove), 0)
    }
    func testTypingLeavesTheList() throws {
        let s = try setup(); defer { s.close() }; s.open()
        s.model.showsShortcuts = true; s.key(0, "a"); XCTAssertFalse(s.model.showsShortcuts); XCTAssertEqual(s.model.query, "a")
    }
    func testEveryTaughtShortcutHasATitleAndTheKeyThePanelAnswersTo() {
        let keys: [(TaughtShortcut, UInt16, String, NSEvent.ModifierFlags)] = [
            (.copy, 36, "\r", []), (.copyOnly, 8, "c", .command), (.paste, 36, "\r", .command), (.pasteText, 36, "\r", [.command, .shift]),
            (.copySlot, 18, "1", .command), (.preview, 49, " ", []), (.edit, 14, "e", .command), (.actions, 40, "k", .command),
            (.pin, 35, "p", .command), (.pinnedOnly, 3, "f", [.command, .shift]), (.remove, 51, "\u{7f}", .command), (.undo, 6, "z", .command),
            (.filter, 48, "\t", []), (.openLink, 31, "o", .command), (.library, 37, "l", .command), (.settings, 43, ",", .command)]
        let state = QuickPanelKeyState(queryIsEmpty: true, hasTextSelection: false, isComposing: false)
        for (shortcut, code, text, flags) in keys {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
            XCTAssertEqual(QuickPanelKey.command(for: event, state: state).flatMap(TaughtShortcut.init), shortcut)
        }
        XCTAssertEqual(Set(keys.map(\.0)).union([.open]), Set(TaughtShortcut.allCases))
        XCTAssertTrue(TaughtShortcut.allCases.allSatisfy { !$0.title.isEmpty })
        XCTAssertEqual(Set(TaughtShortcut.allCases.compactMap(\.key)).count, TaughtShortcut.allCases.compactMap(\.key).count)
    }
}

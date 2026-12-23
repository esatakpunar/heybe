import AppKit
import VisionKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor final class QuickPanelLifecycleTests: HistoryTestCase {
    @MainActor private final class Setup {
        let fixture: SyntheticFixture, store: LibraryStore, line: Line, app: AppDelegate, board: NSPasteboard
        var model: QuickPanelModel { app.panelModel! }
        var panel: QuickPanelWindow { app.quickPanel! }
        var frontmost: pid_t? = 101, field = NSObject(), written = 0, writtenText = [String](), pastedTo = [pid_t]()

        init(texts: [String] = ["older", "newer"]) throws {
            _ = NSApplication.shared
            let f = try SyntheticFixture(); fixture = f
            store = try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date }, moveToTrash: fixtureTrash(f.folder))
            line = Line(defaults: f.defaults, inbox: f.inbox, now: { f.date }, library: store)
            board = NSPasteboard(name: .init("quick-panel-lifecycle-\(UUID())"))
            weak var me: Setup?
            let environment = DirectPasteCoordinator.Environment(ownPID: ProcessInfo.processInfo.processIdentifier, trusted: { true },
                frontmostPID: { me?.frontmost }, running: { $0 == 101 },
                focusedField: { $0 == 101 ? me.map { .init(identity: $0.field, editable: true, secure: false) } : nil },
                sameField: { $0.identity === $1.identity }, activate: { me?.frontmost = $0; return true },
                write: { items in me?.written += 1; me?.writtenText += items.compactMap { $0.string(forType: .string) }; return true }, sendPaste: { me?.pastedTo.append($0); return true },
                pause: { await Task.yield() }, inputReleased: { true }, ownsKeyboardFocus: { false })
            app = AppDelegate(line: line, watchesFiles: false, copyPasteboard: board, directPaste: DirectPasteCoordinator(environment: environment), ownsKeyboardFocus: { false })
            me = self
            for text in texts { _ = try store.captureText(text); f.date.addTimeInterval(1) }
            app.installQuickPanel(reduceMotion: { true })
        }
        func open() { app.toggle(); settle(model) }
        func send(_ command: QuickPanelCommand) { panel.onCommand?(command); settle(model) }
        func spin(_ seconds: TimeInterval = 0.05) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        func close() {
            app.commandPalette?.window.close(); app.previewWindow?.close(); app.nameAndPinPicker?.window.close()
            app.setRevealed(false, restoreApplication: false); board.releaseGlobally(); fixture.cleanup()
        }
    }
    private func wait(_ predicate: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !predicate() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertTrue(predicate())
    }

    func testToggleOpensResetPanelAndTogglesClosed() throws {
        let s = try Setup(); defer { s.close() }
        s.open(); XCTAssertTrue(s.app.isRevealed); XCTAssertTrue(s.panel.isVisible)
        s.model.setQuery("older"); s.model.setKind(.text); settle(s.model)
        s.app.toggle(); XCTAssertFalse(s.app.isRevealed); XCTAssertFalse(s.panel.isVisible)
        s.open()
        XCTAssertEqual(s.model.query, ""); XCTAssertNil(s.model.kind)
        XCTAssertEqual(s.model.focusedID, s.model.rows.first?.id); XCTAssertEqual(s.model.rows.map(\.text), ["newer", "older"])
        XCTAssertNotNil(s.panel.searchField.currentEditor())
    }
    func testPasteTargetIsCapturedBeforePanelTakesFocus() throws {
        let s = try Setup(); defer { s.close() }
        let original = s.field
        s.open()
        s.send(.paste); wait { !s.pastedTo.isEmpty }
        XCTAssertEqual(s.pastedTo, [101]); XCTAssertEqual(s.written, 1); XCTAssertTrue(s.field === original)
        XCTAssertFalse(s.app.isRevealed); XCTAssertFalse(s.panel.isVisible)
    }
    func testEnterCopiesThenClosesAndFailedCopyStaysOpen() throws {
        let s = try Setup(texts: ["older"]); defer { s.close() }
        s.open(); s.send(.copyAndClose)
        XCTAssertEqual(s.board.string(forType: .string), "older"); XCTAssertFalse(s.app.isRevealed)
        let file = try s.fixture.image(), image = try s.store.captureImage(file)
        s.open(); XCTAssertEqual(s.model.focusedID, image.id)
        if let url = try s.store.item(image.id)?.fileURL { try FileManager.default.removeItem(at: url) }
        s.send(.copyAndClose)
        XCTAssertTrue(s.app.isRevealed); XCTAssertNotNil(s.model.notice)
        XCTAssertEqual(s.board.string(forType: .string), "older")
    }
    func testNumberedSlotCopiesThatRowAndCloses() throws {
        let s = try Setup(); defer { s.close() }
        s.open(); s.send(.copySlot(1))
        XCTAssertEqual(s.board.string(forType: .string), "older"); XCTAssertFalse(s.app.isRevealed)
        s.open(); s.send(.copySlot(7)); XCTAssertTrue(s.app.isRevealed)
    }
    func testReturnWhileResultsLoadCopiesTheNewQuerysFirstRow() throws {
        let s = try Setup(); defer { s.close() }
        s.open(); s.model.setQuery("older"); s.panel.onCommand?(.copyAndClose); settle(s.model)
        XCTAssertEqual(s.board.string(forType: .string), "older")
    }
    func testEscapeClearsQueryFirstThenCloses() throws {
        let s = try Setup(); defer { s.close() }
        s.open(); s.model.setQuery("older"); settle(s.model)
        s.send(.cancel); XCTAssertEqual(s.model.query, ""); XCTAssertTrue(s.app.isRevealed)
        s.send(.cancel); XCTAssertFalse(s.app.isRevealed)
    }
    func testLosingKeyClosesUnlessOwnedWindowTookIt() throws {
        let s = try Setup(); defer { s.close() }
        s.open(); s.send(.preview); s.spin()
        XCTAssertNotNil(s.app.previewWindow); XCTAssertTrue(s.app.isRevealed)
        s.app.previewWindow?.close(); s.spin(); XCTAssertTrue(s.app.isRevealed)
        s.send(.actions); s.spin()
        XCTAssertNotNil(s.app.commandPalette); XCTAssertTrue(s.app.isRevealed)
        s.app.commandPalette?.window.close(); s.spin(); XCTAssertTrue(s.app.isRevealed)
        s.app.showNameAndPin(s.model.actionIDs); s.spin()
        XCTAssertNotNil(s.app.nameAndPinPicker); XCTAssertTrue(s.app.isRevealed)
        s.app.nameAndPinPicker?.window.close(); s.spin(); XCTAssertTrue(s.app.isRevealed)
        let other = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 80, height: 40), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false; defer { other.close() }
        other.makeKeyAndOrderFront(nil); wait { !s.app.isRevealed }
        XCTAssertFalse(s.app.isRevealed); XCTAssertFalse(s.panel.isVisible)
    }
    func testNewCaptureNeverRevealsPanel() throws {
        let s = try Setup(); defer { s.close() }
        s.app.receiveCopiedText("fresh"); s.app.hangCapture(try s.fixture.image()); s.spin()
        XCTAssertFalse(s.app.isRevealed); XCTAssertFalse(s.panel.isVisible)
        settle(s.model); XCTAssertEqual(s.model.rows.count, 4)
    }
    func testActionBarPinsAndRemovesPanelSelection() throws {
        let s = try Setup(); defer { s.close() }
        func run(_ action: KeyboardAction) throws {
            s.send(.actions)
            let palette = try XCTUnwrap(s.app.commandPalette)
            let index = try XCTUnwrap(palette.visibleCommands.firstIndex { $0.id == action.rawValue })
            XCTAssertTrue(palette.visibleCommands[index].isEnabled)
            palette.table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false); palette.executeSelected()
            settle(s.model)
        }
        s.open(); let first = try XCTUnwrap(s.model.focusedID)
        try run(.pin); XCTAssertEqual(try s.store.item(first)?.favorite, true)
        try run(.removeFromLine); XCTAssertFalse(s.model.rows.contains { $0.id == first })
        XCTAssertEqual(s.model.rows.map(\.text), ["older"]); XCTAssertEqual(s.model.focusedID, s.model.rows.first?.id)
        try run(.undoRemoveFromLine); XCTAssertEqual(s.model.focusedID, first)
    }
    func testEditOpensTheEditorForTheSelectedKind() throws {
        let s = try Setup(texts: ["note"]); defer { s.close() }
        s.open(); XCTAssertEqual(s.model.editableRow?.kind, .text)
        s.send(.edit); XCTAssertEqual(s.app.textPreview?.isEditing, true)
        s.app.previewWindow?.close(); s.app.setRevealed(false); s.fixture.date.addTimeInterval(1)
        let image = try s.store.captureImage(s.fixture.image())
        s.open(); XCTAssertEqual(s.model.editableRow?.id, image.id)
        s.send(.edit); XCTAssertEqual(s.app.preview?.isMarkupEditing, true)
        s.app.previewWindow?.close(); s.app.setRevealed(false); s.fixture.date.addTimeInterval(1)
        try s.store.captureLink(URL(string: "https://example.com")!)
        s.open(); XCTAssertEqual(s.model.rows.first?.kind, .link); XCTAssertNil(s.model.editableRow)
        s.send(.edit); XCTAssertNil(s.app.previewWindow)
    }
    func testSeveralSelectedRowsCannotBeEditedTogether() throws {
        let s = try Setup(); defer { s.close() }
        s.open(); s.model.move(1, extending: true); XCTAssertNil(s.model.editableRow)
        s.send(.edit); XCTAssertNil(s.app.previewWindow)
    }
    private func recognized(_ text: String, _ record: LibraryRecord, _ store: LibraryStore) throws {
        let url = try XCTUnwrap(record.fileURL), key = try XCTUnwrap(ImageSearchWorker.fingerprint(url))
        try LibraryDatabase(url: store.databaseURL, verify: false).execute("INSERT OR REPLACE INTO image_analysis VALUES(?,?,?,?,?,?,?)",
            [.text(record.id.uuidString), .text(url.path), .text(key), .text("vision-ocr-v1"), .text(text.searchFolded), .text(text), .blob(Data())])
    }
    func testPasteTextSendsTheImagesTextInsteadOfTheImage() throws {
        let s = try Setup(texts: []); defer { s.close() }
        let image = try s.store.captureImage(s.fixture.image()); try recognized("error: 42", image, s.store)
        s.open(); s.send(.pasteText); wait { !s.pastedTo.isEmpty }
        XCTAssertEqual(s.pastedTo, [101]); XCTAssertEqual(s.writtenText, ["error: 42"]); XCTAssertFalse(s.app.isRevealed)
    }
    func testPasteTextWithoutTextStaysOpenAndPastesNothing() throws {
        let s = try Setup(texts: []); defer { s.close() }
        let image = try s.store.captureImage(s.fixture.image()); try recognized(" \n", image, s.store)
        s.open(); s.send(.pasteText); wait { s.model.notice == L("No text found in image") }
        XCTAssertTrue(s.app.isRevealed); XCTAssertEqual(s.written, 0); XCTAssertTrue(s.pastedTo.isEmpty)
    }
    func testClosingThePanelDropsAPendingTextPaste() throws {
        let s = try Setup(texts: []); defer { s.close() }
        let image = try s.store.captureImage(s.fixture.image()); try recognized("late", image, s.store)
        s.open(); s.panel.onCommand?(.pasteText); s.app.setRevealed(false); s.open(); s.spin(0.4)
        XCTAssertEqual(s.written, 0); XCTAssertTrue(s.pastedTo.isEmpty); XCTAssertTrue(s.app.isRevealed)
    }
    func testPasteFromPreviewSendsTheSelectedPartOfTheImagesText() throws {
        guard ImageAnalyzer.isSupported else { return }
        let s = try Setup(texts: []); defer { s.close() }
        let file = try s.fixture.image(); try textImage(file, lines: [("https://github.com/example/project", 200), ("Another line", 60)])
        try s.store.captureImage(file); s.open(); s.send(.preview)
        let preview = try XCTUnwrap(s.app.preview); wait { preview.textSelection.transcript.contains("github") }
        preview.textSelection.select("https://github.com/example/project")
        XCTAssertTrue(preview.routeKey(panelKey(8, "c", .command)))
        XCTAssertEqual(s.board.string(forType: .string), "https://github.com/example/project")
        XCTAssertTrue(preview.routeKey(panelKey(36, "\r", .command))); wait { !s.pastedTo.isEmpty }
        XCTAssertEqual(s.writtenText, ["https://github.com/example/project"])
    }
    func testPasteTextOnATextRowPastesIt() throws {
        let s = try Setup(texts: ["plain"]); defer { s.close() }
        s.open(); s.send(.pasteText); wait { !s.pastedTo.isEmpty }
        XCTAssertEqual(s.writtenText, ["plain"])
    }
    func testActionsNoLongerOfferShelves() throws {
        let s = try Setup(); defer { s.close() }
        s.open(); s.send(.actions)
        let ids = Set(try XCTUnwrap(s.app.commandPalette).visibleCommands.map(\.id))
        for id in ["toggleShelves", "toggleImages", "toggleTexts", "toggleLinks", "switchShelf", "select1", "select9", "menu.takeDownLeft", "menu.takeDownRight"] {
            XCTAssertFalse(ids.contains(id), id)
        }
        let hints = Dictionary(uniqueKeysWithValues: try XCTUnwrap(s.app.commandPalette).visibleCommands.map { ($0.id, $0.keyHint) })
        XCTAssertEqual(hints["copy"], "⌘C"); XCTAssertEqual(hints["pin"], "⌘P"); XCTAssertEqual(hints["library"], "⌘L")
    }
    func testFailedPasteAfterClosingIsShownAtTheNextOpening() throws {
        let s = try Setup(); defer { s.close() }
        s.line.notice = "Capture failed"; s.open()
        XCTAssertEqual(s.model.notice, "Capture failed")
        s.app.toggle(); s.open(); XCTAssertNil(s.model.notice)
    }
    func testPreviewWalksThePanelAndRemovesFromIt() throws {
        let s = try Setup(texts: ["a", "b", "c"]); defer { s.close() }
        s.open(); s.send(.preview)
        let session = try XCTUnwrap(s.app.previewSession), window = try XCTUnwrap(s.app.previewWindow)
        XCTAssertEqual(session.record?.text, "c")
        s.app.textPreview?.controls.onMove(1); XCTAssertEqual(s.model.focusedID, session.currentID); XCTAssertEqual(session.record?.text, "b")
        s.app.textPreview?.controls.onPin(); settle(s.model); XCTAssertTrue(session.pinned)
        XCTAssertTrue(s.app.previewWindow === window); XCTAssertEqual(s.app.textPreview?.controls.position.stringValue, "2 / 3")
    }
    private func scrollView(in view: NSView?) -> NSScrollView? {
        (view as? NSScrollView) ?? view?.subviews.lazy.compactMap { self.scrollView(in: $0) }.first
    }
    func testNumberedKeysCopyTheRowOnScreenAfterANewCopyArrives() throws {
        let s = try Setup(); defer { s.close() }
        s.open(); s.spin(0.2); s.app.toggle()
        s.fixture.date.addTimeInterval(1); s.app.receiveCopiedText("newest"); s.open(); s.spin(0.2)
        s.send(.copySlot(0)); XCTAssertEqual(s.board.string(forType: .string), "newest")
        s.open(); s.spin(0.2)
        s.fixture.date.addTimeInterval(1); s.app.receiveCopiedText("arrived while open"); settle(s.model); s.spin(0.2)
        s.send(.copySlot(0)); XCTAssertEqual(s.board.string(forType: .string), "arrived while open")
    }
    func testNumberedKeysFollowScrollingAndReopeningReturnsToTheTop() throws {
        let s = try Setup(texts: (0..<60).map { "row \($0)" }); defer { s.close() }
        s.open(); s.spin(0.2)
        let scroll = try XCTUnwrap(scrollView(in: s.panel.contentView)), top = scroll.contentView.bounds.origin.y
        scroll.contentView.scroll(to: NSPoint(x: 0, y: top + 440)); scroll.reflectScrolledClipView(scroll.contentView); s.spin(0.2)
        s.send(.copySlot(0)); XCTAssertEqual(s.board.string(forType: .string), "row 49")
        s.open(); s.spin(0.3)
        XCTAssertEqual(s.model.focusedID, s.model.rows.first?.id)
        XCTAssertEqual(try XCTUnwrap(scrollView(in: s.panel.contentView)).contentView.bounds.origin.y, top, accuracy: 8)
        s.send(.copySlot(0)); XCTAssertEqual(s.board.string(forType: .string), "row 59")
    }
    func testClosingWithTheShortcutClosesOpenPickers() throws {
        let s = try Setup(); defer { s.close() }
        s.open(); s.app.showNameAndPin(s.model.actionIDs); s.spin(); XCTAssertNotNil(s.app.nameAndPinPicker)
        s.app.toggle(); s.spin()
        XCTAssertNil(s.app.nameAndPinPicker); XCTAssertFalse(s.app.isRevealed)
        s.open(); s.send(.actions); s.spin(); XCTAssertNotNil(s.app.commandPalette)
        s.app.toggle(); s.spin()
        XCTAssertNil(s.app.commandPalette); XCTAssertFalse(s.app.isRevealed); XCTAssertFalse(s.panel.isVisible)
    }
    func testArrowPressedWhileResultsLoadIsKeptUntilTypingContinues() throws {
        let s = try Setup(texts: ["note a", "note b", "note c", "other"]); defer { s.close() }
        s.open(); s.model.setQuery("note"); s.panel.onCommand?(.move(1, extending: false)); s.panel.onCommand?(.copyAndClose); settle(s.model)
        XCTAssertEqual(s.board.string(forType: .string), "note b")
        s.open(); s.model.setQuery("not"); s.panel.onCommand?(.move(1, extending: false))
        s.model.setQuery("note"); s.panel.onCommand?(.copyAndClose); settle(s.model)
        XCTAssertEqual(s.board.string(forType: .string), "note c")
    }
}

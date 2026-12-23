import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

extension AppDelegate {
    /// Opens a preview over a freshly loaded, unfiltered panel list.
    func openPreview(_ id: UUID) {
        guard let panelModel else { return }
        panelModel.reset(); settle(panelModel); showPanelPreview(id)
    }
}

/// The app's preview window over the panel list: keys, copies and removals.
@MainActor final class PanelPreviewFlowTests: HistoryTestCase {
    @MainActor private struct Setup {
        let f: SyntheticFixture, store: LibraryStore, app: AppDelegate, board: NSPasteboard
        let image: LibraryRecord, text: LibraryRecord, link: LibraryRecord
        var model: QuickPanelModel { app.panelModel! }
        var all: [LibraryRecord] { [link, text, image] }
        func close() { app.textPreview?.onSave = { _ in true }; app.previewWindow?.close(); board.releaseGlobally(); f.cleanup() }
    }
    /// List order: link, text, image.
    private func setup() throws -> Setup {
        _ = NSApplication.shared
        let f = try SyntheticFixture()
        let store = try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date }, moveToTrash: fixtureTrash(f.folder))
        let image = try store.captureImage(f.image()); f.date += 1
        let text = try XCTUnwrap(store.captureText("Synthetic note")); f.date += 1
        let link = try store.captureLink(URL(string: "https://example.com/preview")!)
        let board = NSPasteboard(name: .init("panel-preview-\(UUID())")); board.clearContents()
        let line = Line(defaults: f.defaults, inbox: f.inbox, now: { f.date }, breeze: false, library: store)
        return Setup(f: f, store: store, app: AppDelegate(line: line, watchesFiles: false, copyPasteboard: board, ownsKeyboardFocus: { true }),
                     board: board, image: image, text: text, link: link)
    }
    private func key(_ code: UInt16, _ text: String = "", flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
    }
    private func type(_ s: Setup, _ code: UInt16, _ text: String = "", flags: NSEvent.ModifierFlags = []) -> Bool {
        let handled = s.app.previewWindow?.onKey?(key(code, text, flags: flags)) ?? false
        settle(s.model); return handled
    }
    private func assertShown(_ s: Setup, _ record: LibraryRecord, in panel: ActionPreviewPanel, line: UInt = #line) {
        XCTAssertTrue(s.app.previewWindow === panel, line: line); XCTAssertTrue(panel.isVisible, line: line)
        XCTAssertEqual(s.app.previewSession?.currentID, record.id, line: line)
        XCTAssertEqual(s.app.preview != nil, record.kind == .image, line: line)
        XCTAssertEqual(s.app.textPreview != nil, record.kind == .text, line: line)
        XCTAssertEqual(s.app.linkPreview != nil, record.kind == .link, line: line)
    }

    func testArrowsWalkEveryKindInOneWindow() throws {
        let s = try setup(); defer { s.close() }
        s.app.openPreview(s.link.id); let panel = try XCTUnwrap(s.app.previewWindow)
        for (code, record) in [(UInt16(125), s.text), (124, s.image), (125, s.image), (123, s.text), (126, s.link)] {
            XCTAssertTrue(type(s, code)); assertShown(s, record, in: panel); XCTAssertEqual(s.model.focusedID, record.id)
        }
    }
    func testReturnCopiesAndClosesWhileCommandCopyAndToolbarStayOpen() throws {
        let s = try setup(); defer { s.close() }
        for code: UInt16 in [36, 76] {
            for record in s.all {
                let expected = record.kind == .text ? record.text : record.kind == .link ? record.originalURL : record.fileURL?.absoluteString
                let kind: NSPasteboard.PasteboardType = record.kind == .image ? .fileURL : .string
                s.app.openPreview(record.id); let panel = try XCTUnwrap(s.app.previewWindow)
                (s.app.preview?.controls ?? s.app.textPreview?.controls ?? s.app.linkPreview?.controls)?.onCopy()
                XCTAssertEqual(s.board.string(forType: kind), expected); XCTAssertTrue(panel.isVisible)
                s.board.clearContents(); XCTAssertTrue(type(s, 8, "c", flags: .command))
                XCTAssertEqual(s.board.string(forType: kind), expected); XCTAssertTrue(panel.isVisible)
                s.board.clearContents(); XCTAssertTrue(type(s, code))
                XCTAssertEqual(s.board.string(forType: kind), expected); XCTAssertFalse(panel.isVisible)
                XCTAssertNil(s.app.previewWindow); XCTAssertNil(s.app.previewSession)
            }
        }
    }
    func testReturnKeepsUnreadableImagesAndDraftsOpen() throws {
        let s = try setup(); defer { s.close() }
        s.app.openPreview(s.image.id); let panel = try XCTUnwrap(s.app.previewWindow)
        try FileManager.default.removeItem(at: XCTUnwrap(s.image.fileURL))
        XCTAssertTrue(type(s, 36)); assertShown(s, s.image, in: panel)
        XCTAssertNil(try s.store.item(s.image.id)?.lastCopiedAt)

        s.app.openPreview(s.text.id)
        let text = try XCTUnwrap(s.app.textPreview), count = s.board.changeCount, save = text.onSave
        text.beginEditing(); text.textView.string = "Draft with s\nkept in the editor"
        text.textDidChange(Notification(name: NSText.didChangeNotification, object: text.textView))
        // The editor owns Return, arrows and the removal keys while typing.
        for (code, value) in [(UInt16(36), ""), (125, ""), (1, "s"), (51, "")] { XCTAssertFalse(type(s, code, value)); XCTAssertTrue(text.isEditing) }
        text.onSave = { _ in false }
        XCTAssertTrue(type(s, 36, flags: .command)); XCTAssertTrue(text.isEditing); XCTAssertEqual(s.board.changeCount, count)
        XCTAssertEqual(try s.store.item(s.text.id)?.text, "Synthetic note")
        text.onSave = save; XCTAssertTrue(text.finishEditing())
        XCTAssertTrue(type(s, 36)); XCTAssertEqual(s.board.string(forType: .string), "Draft with s\nkept in the editor")
        XCTAssertNil(s.app.previewSession)
    }
    func testRemoveAndUndoReuseTheWindowForEveryKind() throws {
        let s = try setup(); defer { s.close() }
        for (record, next) in [(s.link, s.text), (s.text, s.image), (s.image, s.text)] {
            s.app.openPreview(record.id); let panel = try XCTUnwrap(s.app.previewWindow)
            XCTAssertTrue(type(s, 1, "s")); assertShown(s, next, in: panel)
            XCTAssertEqual(try s.store.item(record.id)?.onShelf, false)
            XCTAssertTrue(type(s, 51)); assertShown(s, record, in: panel)
            XCTAssertEqual(try s.store.item(record.id)?.onShelf, true)
        }
    }
    func testLastRemovalKeepsAnUndoableEmptyWindowWithoutStaleActions() throws {
        let s = try setup(); defer { s.close() }
        s.model.setKind(.text); settle(s.model); s.app.showPanelPreview(s.text.id)
        let panel = try XCTUnwrap(s.app.previewWindow), count = s.board.changeCount
        XCTAssertTrue(type(s, 1, "s"))
        XCTAssertTrue(s.app.previewWindow === panel); XCTAssertTrue(panel.isVisible); XCTAssertNil(s.app.textPreview)
        _ = type(s, 36); _ = type(s, 35, "p"); _ = type(s, 1, "s")
        XCTAssertEqual(s.board.changeCount, count); XCTAssertEqual(try s.store.item(s.text.id)?.favorite, false)
        XCTAssertTrue(type(s, 51)); assertShown(s, s.text, in: panel)
    }
    func testFailedRemovalKeepsTheCurrentItemAndReportsIt() throws {
        let s = try setup(); defer { s.close() }
        let db = try LibraryDatabase(url: s.store.databaseURL)
        s.app.openPreview(s.text.id); let panel = try XCTUnwrap(s.app.previewWindow), surface = panel.contentView
        try db.execute("CREATE TRIGGER fail_remove BEFORE UPDATE ON items WHEN NEW.shelf=0 BEGIN SELECT RAISE(ABORT,'fixture'); END")
        XCTAssertTrue(type(s, 1, "s")); assertShown(s, s.text, in: panel)
        XCTAssertTrue(panel.contentView === surface); XCTAssertNotNil(s.model.notice); XCTAssertEqual(s.model.rows.count, 3)
        try db.execute("DROP TRIGGER fail_remove")
        XCTAssertTrue(type(s, 1, "s")); assertShown(s, s.image, in: panel)
    }
    func testUnreadableNeighborCanBePassedOrRemoved() throws {
        let s = try setup(); defer { s.close() }
        s.app.openPreview(s.text.id); let panel = try XCTUnwrap(s.app.previewWindow)
        try FileManager.default.removeItem(at: XCTUnwrap(s.image.fileURL))
        XCTAssertTrue(type(s, 125))
        XCTAssertTrue(panel.isVisible); XCTAssertNil(s.app.preview); XCTAssertNil(s.app.textPreview)
        XCTAssertTrue(type(s, 126)); assertShown(s, s.text, in: panel)
    }
    func testTrashingFromActionsAdvancesThePreview() throws {
        let s = try setup(); defer { s.close() }
        s.app.openPreview(s.link.id); let panel = try XCTUnwrap(s.app.previewWindow)
        try s.store.trash([s.link.id]); s.app.refreshPreview(); settle(s.model)
        assertShown(s, s.text, in: panel)
    }
}

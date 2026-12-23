import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor final class ActionBarRoutingTests: HistoryTestCase {
    private func setup() throws -> (SyntheticFixture, LibraryStore, Line, AppDelegate) {
        _ = NSApplication.shared
        let fixture = try SyntheticFixture()
        let store = try LibraryStore(defaults: fixture.defaults, inbox: fixture.inbox, now: { fixture.date })
        let line = Line(defaults: fixture.defaults, inbox: fixture.inbox, now: { fixture.date }, breeze: false,
            copyImage: { _ in }, copyText: { _ in }, library: store)
        let board = NSPasteboard(name: .init("action-bar-routing-\(UUID())"))
        return (fixture, store, line, AppDelegate(line: line, watchesFiles: false, copyPasteboard: board))
    }
    private func loaded(_ delegate: AppDelegate) -> QuickPanelModel {
        let model = delegate.panelModel!; model.reset(); settle(model); return model
    }
    private func run(_ action: KeyboardAction, palette: CommandPalette) throws {
        let index = try XCTUnwrap(palette.visibleCommands.firstIndex { $0.id == action.rawValue })
        XCTAssertTrue(palette.visibleCommands[index].isEnabled)
        palette.table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        palette.executeSelected()
    }

    func testLibraryActionsRestoreSelectsTheFirstRemainingTrashItem() throws {
        let (f, store, _, delegate) = try setup(); defer { f.cleanup() }
        let records = try ["first trashed note", "second trashed note", "third trashed note"].map { try XCTUnwrap(store.captureText($0)) }
        try store.trash(records.map(\.id))
        delegate.showLibrary()
        let model = try XCTUnwrap(delegate.libraryController).model
        defer { delegate.commandPalette?.window.close(); delegate.libraryController?.window?.close() }
        model.changeScope(.trash)
        let deadline = Date().addingTimeInterval(8)
        func wait(_ predicate: () -> Bool) { while !predicate() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.005)) } }
        wait { model.ids.count == 3 && !model.loading }
        let order = model.ids
        guard order.count == 3 else { return XCTFail("expected three trashed items, got \(order.count)") }
        XCTAssertTrue(model.select(order[1]))
        delegate.showCommands(origin: .library)
        let palette = try XCTUnwrap(delegate.commandPalette)
        let index = try XCTUnwrap(palette.visibleCommands.firstIndex { $0.id == "menu.restore" })
        XCTAssertTrue(palette.visibleCommands[index].isEnabled)
        palette.table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        palette.executeSelected()
        wait { model.ids.count == 2 && !model.loading }
        XCTAssertEqual(model.ids, [order[0], order[2]])
        XCTAssertEqual(model.focusedID, order[0]); XCTAssertEqual(model.inspected?.id, order[0])
    }

    func testLibraryActionsDeletePermanentlyAndEmptyTrashEraseOnlyAfterTheConfirmation() throws {
        let (f, store, _, delegate) = try setup(); defer { f.cleanup() }
        let records = try ["first trashed note", "second trashed note", "third trashed note"].map { try XCTUnwrap(store.captureText($0)) }
        try store.trash(records.map(\.id))
        delegate.showLibrary()
        let controller = try XCTUnwrap(delegate.libraryController), model = controller.model, window = try XCTUnwrap(controller.window)
        defer { delegate.commandPalette?.window.close(); window.close() }
        model.changeScope(.trash)
        let deadline = Date().addingTimeInterval(8)
        func wait(_ predicate: () -> Bool) { while !predicate() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.005)) } }
        func choose(_ id: String, answer: NSApplication.ModalResponse) throws -> String {
            delegate.showCommands(origin: .library)
            let palette = try XCTUnwrap(delegate.commandPalette)
            let index = try XCTUnwrap(palette.visibleCommands.firstIndex { $0.id == id })
            XCTAssertTrue(palette.visibleCommands[index].isEnabled)
            palette.table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            palette.executeSelected()
            wait { window.attachedSheet != nil }
            let sheet = try XCTUnwrap(window.attachedSheet, "\(id) asks before erasing")
            let question = sheet.contentView.map(Self.texts)?.joined(separator: "\n") ?? ""
            window.endSheet(sheet, returnCode: answer)
            wait { window.attachedSheet == nil }
            return question
        }
        wait { model.ids.count == 3 && !model.loading }
        let order = model.ids
        guard order.count == 3 else { return XCTFail("expected three trashed items, got \(order.count)") }
        XCTAssertTrue(model.select(order[1]))
        XCTAssertTrue(try choose("menu.deletePermanently", answer: .alertSecondButtonReturn).contains(String(format: L("Delete %d items permanently?"), 1)))
        XCTAssertEqual(try store.trashedIDs().count, 3, "Cancel keeps everything")
        _ = try choose("menu.deletePermanently", answer: .alertFirstButtonReturn)
        wait { model.ids.count == 2 && !model.loading }
        XCTAssertNil(try store.item(order[1])); XCTAssertEqual(Set(try store.trashedIDs()), [order[0], order[2]])
        // Empty Trash names the number of items it then erases.
        XCTAssertTrue(try choose("menu.emptyTrash", answer: .alertFirstButtonReturn).contains(String(format: L("Empty Trash and delete %d items permanently?"), 2)))
        wait { model.ids.isEmpty && !model.loading }
        XCTAssertTrue(try store.trashedIDs().isEmpty)
    }
    private static func texts(_ view: NSView) -> [String] {
        ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(texts)
    }

    func testPanelOriginWinsOverKeySettingsAndKeepsCapturedPinTarget() throws {
        let (f, store, line, delegate) = try setup(); defer { f.cleanup() }
        _ = line.texts.add("Captured pin target"); _ = line.texts.add("Different selection")
        let original = line.texts.entries[1].id, different = line.texts.entries[0].id
        let model = loaded(delegate); model.select(original)
        delegate.showSettings()
        defer { delegate.commandPalette?.window.close(); delegate.settingsController?.window?.close() }
        delegate.showCommands(origin: .panel)
        let palette = try XCTUnwrap(delegate.commandPalette)
        model.select(different)
        try run(.pin, palette: palette)
        XCTAssertEqual(try store.item(original)?.favorite, true)
        XCTAssertEqual(try store.item(different)?.favorite, false)
    }

    func testRemoveUsesCapturedIDsAndAdvancesFromCapturedFocusAfterSelectionChanges() throws {
        let (f, store, line, delegate) = try setup(); defer { f.cleanup() }
        for value in ["Oldest", "Middle", "Newest"] { _ = line.texts.add(value) }
        let model = loaded(delegate)
        let ordered = model.rows.map(\.id), target = ordered[0], replacement = ordered[2]
        model.select(target)
        delegate.showCommands(origin: .panel)
        defer { delegate.commandPalette?.window.close() }
        let palette = try XCTUnwrap(delegate.commandPalette)
        model.select(replacement)
        try run(.removeFromLine, palette: palette)
        XCTAssertEqual(try store.item(target)?.onShelf, false)
        XCTAssertEqual(try store.item(replacement)?.onShelf, true)
        XCTAssertEqual(model.focusedID, ordered[1])
        model.undoRemoval()
        XCTAssertEqual(try store.item(target)?.onShelf, true)
    }

    func testPreviewActionUsesFocusedItemWithinMultiSelection() throws {
        let (f, _, line, delegate) = try setup(); defer { f.cleanup() }
        for value in ["First", "Second", "Third"] { _ = line.texts.add(value) }
        let model = loaded(delegate)
        model.move(2, extending: true)
        let focused = try XCTUnwrap(model.rows.last?.id)
        XCTAssertEqual(model.focusedID, focused); XCTAssertEqual(model.selectedIDs.count, 3)
        delegate.showCommands(origin: .panel)
        defer { delegate.commandPalette?.window.close(); delegate.previewWindow?.close() }
        try run(.preview, palette: XCTUnwrap(delegate.commandPalette))
        XCTAssertEqual(delegate.previewSession?.currentID, focused)
    }

    func testCopyActionUsesCapturedTextAndRecordsCopyWithoutTouchingGeneralClipboard() throws {
        let (f, store, line, _) = try setup(); defer { f.cleanup() }
        _ = line.texts.add("Captured clipboard text"); _ = line.texts.add("New selection text")
        let original = line.texts.entries[1].id, different = line.texts.entries[0].id
        let board = NSPasteboard(name: .init("action-bar-copy-\(UUID())"))
        let delegate = AppDelegate(line: line, watchesFiles: false, copyPasteboard: board)
        let otherCopiedAt = try store.item(different)?.lastCopiedAt
        f.date.addTimeInterval(5)
        let model = loaded(delegate); model.select(original)
        delegate.showCommands(origin: .panel)
        defer { delegate.commandPalette?.window.close() }
        let palette = try XCTUnwrap(delegate.commandPalette)
        model.select(different)
        try run(.copy, palette: palette)
        XCTAssertEqual(board.string(forType: .string), "Captured clipboard text")
        XCTAssertEqual(try store.item(original)?.lastCopiedAt, f.date)
        XCTAssertEqual(try store.item(different)?.lastCopiedAt, otherCopiedAt)
    }
}

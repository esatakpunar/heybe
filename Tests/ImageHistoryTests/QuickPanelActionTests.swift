import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor final class QuickPanelActionTests: HistoryTestCase {
    private struct Setup { let store: LibraryStore; let model: QuickPanelModel; let ids: [UUID] }
    private let board = NSPasteboard(name: .init("quick-panel-actions"))
    /// Texts in capture order; the list shows them reversed.
    private func setup(_ f: SyntheticFixture, _ texts: [String]) throws -> Setup {
        let store = try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date }, moveToTrash: fixtureTrash(f.folder))
        let ids = try texts.map { text in f.date.addTimeInterval(1); return try XCTUnwrap(try store.captureText(text)).id }
        let model = QuickPanelModel(store: store, pasteboard: board, debounce: 0)
        model.reset(); settle(model)
        return Setup(store: store, model: model, ids: ids)
    }
    func testCopyWritesSelectionInListOrderAndKeepsRowOrder() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f, ["a", "b", "c"])
        s.model.move(1); s.model.move(1, extending: true)
        let order = s.model.rows.map(\.id); f.date.addTimeInterval(5)
        XCTAssertTrue(s.model.copy()); settle(s.model)
        XCTAssertEqual(board.string(forType: .string), "b\n\na")
        XCTAssertEqual(s.model.rows.map(\.id), order)
        XCTAssertNotNil(try s.store.item(s.ids[0])?.lastCopiedAt)
    }
    func testCopyingALinkKeepsRowOrder() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f, [])
        let link = try s.store.captureLink(URL(string: "https://example.com/a")!).id
        f.date.addTimeInterval(1); try s.store.captureText("newer"); settle(s.model); f.date.addTimeInterval(5)
        let order = s.model.rows.map(\.id)
        XCTAssertTrue(s.model.copy([link])); settle(s.model)
        XCTAssertEqual(board.string(forType: .string), "https://example.com/a")
        XCTAssertEqual(s.model.rows.map(\.id), order)
    }
    func testCopyMissingImageFailsWithoutTouchingPasteboard() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f, ["a"])
        f.date.addTimeInterval(1); let file = try f.image(owned: false), image = try s.store.captureImage(file).id
        settle(s.model); try FileManager.default.removeItem(at: file)
        board.clearContents(); board.setString("before", forType: .string); let count = board.changeCount
        XCTAssertFalse(s.model.copy([image]))
        XCTAssertNotNil(s.model.notice); XCTAssertEqual(board.changeCount, count)
    }
    func testCopyWithNothingSelectedDoesNothing() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f, [])
        let count = board.changeCount
        XCTAssertFalse(s.model.copy()); XCTAssertEqual(board.changeCount, count)
    }
    func testPinTogglesFavoriteForSelection() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f, ["a", "b", "c"])
        s.model.move(1, extending: true); s.model.togglePin(); settle(s.model)
        XCTAssertEqual(s.model.rows.map(\.favorite), [true, true, false])
        s.model.togglePin(); settle(s.model); XCTAssertEqual(s.model.rows.map(\.favorite), [false, false, false])
    }
    func testRemoveSelectsNextSurvivorAndUndoRestoresIt() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f, ["a", "b", "c"])
        s.model.move(1); s.model.removeFromList(); settle(s.model)
        XCTAssertEqual(s.model.rows.map(\.id), [s.ids[2], s.ids[0]]); XCTAssertEqual(s.model.actionIDs, [s.ids[0]])
        s.model.undoRemoval(); settle(s.model)
        XCTAssertEqual(s.model.rows.map(\.id), [s.ids[2], s.ids[1], s.ids[0]]); XCTAssertEqual(s.model.actionIDs, [s.ids[1]])
    }
    func testRemoveLastRowSelectsPrevious() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f, ["a", "b"])
        s.model.moveToBoundary(last: true); s.model.removeFromList(); settle(s.model)
        XCTAssertEqual(s.model.actionIDs, [s.ids[1]])
        s.model.removeFromList(); settle(s.model); XCTAssertNil(s.model.focusedID)
    }
    func testRemovingABatchSelectsTheRowAfterIt() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f, ["a", "b", "c", "d", "e"])
        s.model.move(1); s.model.move(1, extending: true); s.model.removeFromList(); settle(s.model)
        XCTAssertEqual(s.model.actionIDs, [s.ids[1]])
    }
    func testDragOutsideSelectionUsesOnlyDraggedRow() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f, ["a", "b", "c"])
        s.model.move(1, extending: true)
        XCTAssertEqual(s.model.dragItems(for: s.ids[0]).map(\.id), [s.ids[0]])
        XCTAssertEqual(s.model.dragItems(for: s.ids[1]).map(\.id), [s.ids[2], s.ids[1]])
    }
    func testVisibleSlotCountsFromFirstVisibleRow() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f, ["a", "b", "c"])
        XCTAssertEqual(s.model.id(atVisibleSlot: 0, firstVisible: s.ids[1]), s.ids[1])
        XCTAssertEqual(s.model.id(atVisibleSlot: 1, firstVisible: s.ids[1]), s.ids[0])
        XCTAssertNil(s.model.id(atVisibleSlot: 2, firstVisible: s.ids[1]))
        XCTAssertEqual(s.model.id(atVisibleSlot: 0, firstVisible: nil), s.ids[2])
    }
    func testRowsNeverShowTheGeneratedNameOfACopiedImage() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let store = try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date })
        let copied = try store.captureImage(f.image(owned: true)), saved = try store.captureImage(f.image(owned: false))
        XCTAssertEqual(QuickPanelRow.title(try XCTUnwrap(store.item(copied.id))), L("Image"))
        let file = try XCTUnwrap(store.item(saved.id))
        XCTAssertEqual(QuickPanelRow.title(file), file.displayTitle, "A real file keeps its name")
        try store.update(copied.id) { $0.title = "Receipt" }
        XCTAssertEqual(QuickPanelRow.title(try XCTUnwrap(store.item(copied.id))), "Receipt")
    }
}

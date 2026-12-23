import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor final class PanelPreviewSessionTests: HistoryTestCase {
    private struct Setup { let store: LibraryStore; let model: QuickPanelModel; let image: UUID; let text: UUID; let link: UUID }
    /// List order: link, text, image.
    private func setup(_ f: SyntheticFixture) throws -> Setup {
        let store = try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date }, moveToTrash: fixtureTrash(f.folder))
        let image = try store.captureImage(try f.image()).id; f.date.addTimeInterval(1)
        let text = try XCTUnwrap(try store.captureText("note")).id; f.date.addTimeInterval(1)
        let link = try store.captureLink(URL(string: "https://example.com/a")!).id
        let model = QuickPanelModel(store: store, pasteboard: NSPasteboard(name: .init("panel-preview")), debounce: 0)
        model.reset(); settle(model)
        return Setup(store: store, model: model, image: image, text: text, link: link)
    }
    func testMoveCrossesKindsInListOrder() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f)
        let session = PanelPreviewSession(model: s.model, id: s.link)
        XCTAssertEqual(session.kind, .link); XCTAssertEqual(session.position, "1 / 3")
        XCTAssertTrue(session.move(1)); XCTAssertEqual(session.kind, .text); XCTAssertEqual(s.model.focusedID, s.text)
        XCTAssertTrue(session.move(1)); XCTAssertEqual(session.kind, .image); XCTAssertEqual(session.position, "3 / 3")
        XCTAssertTrue(session.move(1)); XCTAssertEqual(session.currentID, s.image)
        XCTAssertTrue(session.moveToBoundary(last: false)); XCTAssertEqual(session.currentID, s.link)
        XCTAssertTrue(session.movePage(1)); XCTAssertEqual(session.currentID, s.image)
    }
    func testMoveSkipsRecordings() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f); f.date.addTimeInterval(1)
        let movie = f.folder.appendingPathComponent("clip.mov"); try Data("movie".utf8).write(to: movie)
        let recording = try s.store.captureImage(movie).id; f.date.addTimeInterval(1)
        let top = try XCTUnwrap(try s.store.captureText("top")).id; settle(s.model)
        XCTAssertTrue(s.model.rows.contains { $0.id == recording })
        let session = PanelPreviewSession(model: s.model, id: top)
        session.move(1); XCTAssertEqual(session.currentID, s.link); XCTAssertEqual(session.position, "2 / 4")
    }
    func testSearchAndFilterLimitPreviewIDs() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f)
        s.model.setKind(.text); settle(s.model)
        XCTAssertEqual(PanelPreviewSession(model: s.model, id: s.text).ids, [s.text])
    }
    func testRemoveAdvancesAtOnceAndUndoReturns() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f)
        let session = PanelPreviewSession(model: s.model, id: s.text)
        XCTAssertTrue(session.removeCurrent()); XCTAssertEqual(session.currentID, s.image); XCTAssertEqual(session.position, "2 / 2")
        var finished = false; session.undoRemoval { finished = true }; settle(s.model)
        XCTAssertTrue(finished); XCTAssertEqual(session.currentID, s.text)
    }
    func testRemovingTheOnlyItemLeavesNothingCurrent() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f)
        s.model.setKind(.link); settle(s.model); let session = PanelPreviewSession(model: s.model, id: s.link)
        XCTAssertTrue(session.removeCurrent()); XCTAssertFalse(session.hasCurrentItem)
        session.undoRemoval {}; settle(s.model); XCTAssertTrue(session.hasCurrentItem)
    }
    func testPinnedOnlyKeepsAPinnedItemAndOtherwiseShowsTheFirst() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f)
        let session = PanelPreviewSession(model: s.model, id: s.image)
        session.togglePin {}; settle(s.model); XCTAssertTrue(session.pinned)
        session.toggleFavorites {}; settle(s.model)
        XCTAssertEqual(session.ids, [s.image]); XCTAssertEqual(session.currentID, s.image); XCTAssertEqual(s.model.focusedID, s.image)
        session.toggleFavorites {}; settle(s.model); XCTAssertEqual(session.currentID, s.image)
        session.move(-1); session.toggleFavorites {}; settle(s.model); XCTAssertEqual(session.currentID, s.image)
    }
    func testEditedTextStaysCurrentAfterItLeavesTheSearch() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let s = try setup(f)
        s.model.setQuery("note"); settle(s.model); let session = PanelPreviewSession(model: s.model, id: s.text)
        XCTAssertTrue(session.saveText("changed")); settle(s.model)
        XCTAssertEqual(session.record?.text, "changed"); XCTAssertEqual(session.currentID, s.text); XCTAssertFalse(session.hasCurrentItem)
        XCTAssertTrue(session.copy()); XCTAssertEqual(s.model.pasteboard.string(forType: .string), "changed")
    }
}

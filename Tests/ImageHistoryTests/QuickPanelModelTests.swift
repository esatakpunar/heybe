import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor final class QuickPanelModelTests: HistoryTestCase {
    private func store(_ f: SyntheticFixture) throws -> LibraryStore {
        try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date }, moveToTrash: fixtureTrash(f.folder))
    }
    private func model(_ store: LibraryStore) -> QuickPanelModel {
        let model = QuickPanelModel(store: store, pasteboard: NSPasteboard(name: .init("quick-panel-\(UUID())")), debounce: 0.02)
        model.reset(); settle(model)
        return model
    }
    /// Captures texts one second apart; the last one is the newest.
    @discardableResult private func add(_ texts: [String], to store: LibraryStore, _ f: SyntheticFixture) throws -> [UUID] {
        try texts.map { text in f.date.addTimeInterval(1); return try XCTUnwrap(try store.captureText(text)).id }
    }
    func testRecopiedLinkMovesToFrontOfMixedList() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let store = try store(f)
        let link = try store.captureLink(URL(string: "https://example.com/a")!)
        f.date.addTimeInterval(1)
        let text = try XCTUnwrap(try store.captureText("later"))
        f.date.addTimeInterval(1)
        try store.captureLink(URL(string: "https://example.com/a")!)
        XCTAssertEqual(try store.query(LibraryQuery(scope: .shelf)).map(\.id), [link.id, text.id])
    }
    func testResetShowsMixedKindsNewestFirstAndSelectsFirst() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let store = try store(f)
        try store.captureImage(try f.image()); f.date.addTimeInterval(1)
        try store.captureText("text"); f.date.addTimeInterval(1)
        try store.captureLink(URL(string: "https://example.com")!)
        let model = model(store)
        XCTAssertEqual(model.rows.map(\.kind), [.link, .text, .image])
        XCTAssertEqual(model.focusedID, model.rows.first?.id)
        XCTAssertEqual(model.actionIDs, [model.rows.first?.id].compactMap { $0 })
    }
    func testQueryMatchesTextAndTurkishLetters() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let store = try store(f)
        let ids = try add(["ısı raporu", "other"], to: store, f); let model = model(store)
        model.setQuery("ISI"); settle(model)
        XCTAssertEqual(model.rows.map(\.id), [ids[0]])
        XCTAssertEqual(model.focusedID, ids[0])
    }
    func testKindCyclesAndWraps() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let model = model(try store(f))
        var seen = [LibraryKind?]()
        for _ in 0..<4 { model.cycleKind(1); seen.append(model.kind) }
        XCTAssertEqual(seen, [.image, .text, .link, nil])
        model.cycleKind(-1); XCTAssertEqual(model.kind, .link)
    }
    func testKindAndPinnedOnlyFilterRows() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let store = try store(f)
        let ids = try add(["a", "b"], to: store, f); f.date.addTimeInterval(1)
        let link = try store.captureLink(URL(string: "https://example.com")!).id
        try store.toggleFavorite([ids[0]]); let model = model(store)
        model.setKind(.link); settle(model); XCTAssertEqual(model.rows.map(\.id), [link])
        model.setKind(nil); model.togglePinnedOnly(); settle(model); XCTAssertEqual(model.rows.map(\.id), [ids[0]])
        model.togglePinnedOnly(); settle(model); XCTAssertEqual(model.rows.count, 3)
    }
    func testExtendingSelectionKeepsListOrder() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let store = try store(f)
        let ids = try add(["a", "b", "c", "d"], to: store, f); let model = model(store)
        model.move(1, extending: true); model.move(1, extending: true)
        XCTAssertEqual(model.actionIDs, [ids[3], ids[2], ids[1]])
        model.move(-1, extending: true); XCTAssertEqual(model.actionIDs, [ids[3], ids[2]])
        model.move(1); XCTAssertEqual(model.actionIDs, [ids[1]])
        model.move(9); XCTAssertEqual(model.focusedID, ids[0])
        model.moveToBoundary(last: false); XCTAssertEqual(model.focusedID, ids[3])
    }
    func testToggleSelectAddsAndRemovesOneRow() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let store = try store(f)
        let ids = try add(["a", "b", "c"], to: store, f); let model = model(store)
        model.select(ids[0], toggle: true); XCTAssertEqual(model.actionIDs, [ids[2], ids[0]])
        model.select(ids[2], toggle: true); XCTAssertEqual(model.actionIDs, [ids[0]])
        model.select(ids[1]); XCTAssertEqual(model.actionIDs, [ids[1]])
    }
    func testResetClearsQueryKindPinnedOnlyAndSelection() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let store = try store(f)
        let ids = try add(["a", "b"], to: store, f); let model = model(store)
        model.setKind(.text); model.togglePinnedOnly(); model.setQuery("zzz"); settle(model)
        XCTAssertTrue(model.rows.isEmpty); XCTAssertNil(model.focusedID)
        model.reset(); settle(model)
        XCTAssertEqual(model.query, ""); XCTAssertNil(model.kind); XCTAssertFalse(model.pinnedOnly)
        XCTAssertEqual(model.actionIDs, [ids[1]])
    }
    func testActionRequestedDuringSearchRunsOnNewResults() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let store = try store(f)
        let ids = try add(["beta", "alpha"], to: store, f); let model = model(store)
        var acted: [UUID]?
        model.setQuery("beta"); model.whenSettled { acted = model.actionIDs }
        XCTAssertNil(acted); settle(model)
        XCTAssertEqual(acted, [ids[0]])
        var immediate = false; model.whenSettled { immediate = true }; XCTAssertTrue(immediate)
    }
    func testResetDropsActionsWaitingForAnOldSearch() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let store = try store(f)
        try add(["a"], to: store, f); let model = model(store)
        var acted = false
        model.setQuery("a"); model.whenSettled { acted = true }; model.reset(); settle(model)
        XCTAssertFalse(acted)
    }
    func testNewCaptureKeepsSelectionOnSameItem() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let store = try store(f)
        let ids = try add(["a", "b", "c"], to: store, f); let model = model(store)
        model.move(1); try add(["new"], to: store, f); settle(model)
        XCTAssertEqual(model.rows.count, 4); XCTAssertEqual(model.actionIDs, [ids[1]])
    }
    func testVanishedSelectionMovesToTheSamePosition() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let store = try store(f)
        let ids = try add(["a", "b", "c"], to: store, f); let model = model(store)
        model.move(1); try store.trash([ids[1]]); settle(model)
        XCTAssertEqual(model.actionIDs, [ids[0]])
    }
    func testMovingDownCrossesPageBoundary() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let store = try store(f)
        let records = (0..<450).map { index -> LibraryRecord in
            var record = LibraryRecord(id: UUID(), kind: .text, createdAt: f.date.addingTimeInterval(Double(-index)), updatedAt: f.date)
            record.text = "note \(index)"; return record
        }
        try store.importRecords(records); let model = model(store)
        XCTAssertEqual(model.rows.count, QuickPanelModel.pageSize)
        // A held arrow key repeats without waiting for the next page.
        for _ in 0..<449 { model.move(1) }
        settle(model)
        XCTAssertEqual(model.focusedID, records[449].id)
    }
    func testStaleQueryResultNeverReplacesNewer() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let store = try store(f)
        let ids = try add(["beta", "alpha"], to: store, f); let model = model(store)
        model.setQuery("a"); RunLoop.current.run(until: Date().addingTimeInterval(0.021)); model.setQuery("beta")
        settle(model); RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(model.rows.map(\.id), [ids[0]])
    }
    func testVisibleLinkRequestsMetadataAndOtherKindsDoNot() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let store = try store(f)
        let text = try add(["a"], to: store, f)[0]; f.date.addTimeInterval(1)
        let link = try store.captureLink(URL(string: "https://example.com")!).id
        let model = model(store); var requested = [UUID]()
        model.onVisibleLinks = { requested += $0 }
        model.rowBecameVisible(text); model.rowBecameVisible(link)
        XCTAssertEqual(requested, [link])
    }
}

@MainActor func settle(_ model: QuickPanelModel, file: StaticString = #filePath, line: UInt = #line) {
    let end = Date().addingTimeInterval(5)
    while model.isLoading && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.002)) }
    XCTAssertFalse(model.isLoading, "The list did not settle", file: file, line: line)
}

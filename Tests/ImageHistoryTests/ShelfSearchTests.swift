import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor final class ShelfSearchTests: HistoryTestCase {
    private func wait(_ predicate: () -> Bool) {
        let end = Date().addingTimeInterval(10)
        while !predicate() && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(predicate(), "Background shelf search did not complete")
    }
    private func matches(_ store: LibraryStore, _ kind: LibraryKind, _ query: String, favoritesOnly: Bool = false) throws -> Set<UUID> {
        var result: Result<[UUID], Error>?
        var request = LibraryQuery(scope: .shelf, kind: kind, search: query)
        request.searchMode = .text; request.favoritesOnly = favoritesOnly
        store.queryIDsAsync(request) { result = $0 }
        wait { result != nil }
        return Set(try XCTUnwrap(result).get())
    }
    private func indexOCR(_ text: String, item: LibraryRecord, store: LibraryStore, path: String? = nil) throws {
        let db = try LibraryDatabase(url: store.databaseURL, verify: false)
        try db.execute("INSERT INTO image_analysis(item,path,fingerprint,version,content,ocr,vectors) VALUES(?,?,?,?,?,?,?) ON CONFLICT(item) DO UPDATE SET path=excluded.path,content=excluded.content,ocr=excluded.ocr", [
            .text(item.id.uuidString), .text(try XCTUnwrap(path ?? item.path)), .text("synthetic"), .text("vision-ocr-v1"), .text(text.searchFolded), .text(text), .blob(Data())
        ])
    }
    func testShelfSearchScopesTemporaryAndSavedMatchesToCurrentKindMembershipAndPins() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let store = try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date }, moveToTrash: fixtureTrash(f.folder))
        let temporary = try XCTUnwrap(store.captureText("shared temporary")), saved = try XCTUnwrap(store.captureText("shared saved"))
        let hidden = try XCTUnwrap(store.captureText("shared hidden")), deleted = try XCTUnwrap(store.captureText("shared deleted"))
        let link = try store.captureLink(try XCTUnwrap(URL(string: "https://example.com/shared")))
        try store.toggleFavorite([saved.id, hidden.id]); try store.removeFromShelf([hidden.id]); try store.trash([deleted.id])
        XCTAssertEqual(try matches(store, .text, "shared"), Set([temporary.id, saved.id]))
        XCTAssertEqual(try matches(store, .text, "shared", favoritesOnly: true), Set([saved.id]))
        XCTAssertEqual(try matches(store, .link, "shared"), Set([link.id]))
        XCTAssertTrue(try matches(store, .image, "shared").isEmpty)
        XCTAssertTrue(try store.item(hidden.id)?.retainedAt != nil)
        XCTAssertTrue(try store.item(deleted.id)?.deletedAt != nil)
    }
    func testShelfSearchKeepsAVoicedKanaAndAHangulSyllableWholeLikeWindows() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let store = try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date })
        let note = try XCTUnwrap(store.captureText("ばら 한국 バス"))
        for query in ["は", "하", "ハ"] { XCTAssertTrue(try matches(store, .text, query).isEmpty, query) }
        for query in ["ば", "한", "バ", "ばら"] { XCTAssertEqual(try matches(store, .text, query), Set([note.id]), query) }
    }
    func testShelfSearchUsesTitlesTextNotesURLsTagsAndCurrentImageOCRWithLiteralUnicodeTerms() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let store = try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date })
        let note = try XCTUnwrap(store.captureText("İSTANBUL body 中文"))
        try store.update(note.id) { $0.title = "Planning headline"; $0.note = "private-notes 42%_" }
        try store.addTag("KAMERA", to: [note.id])
        let link = try store.captureLink(try XCTUnwrap(URL(string: "https://example.com/watch?topic=orbital")))
        try store.update(link.id) { $0.metadataTitle = "Orbital episode"; $0.note = "reference" }
        let image = try store.captureImage(f.image()), wrongPath = try store.captureImage(f.image())
        try indexOCR("İSTANBUL ORBITAL 8427", item: image, store: store)
        try indexOCR("ORBITAL 8427", item: wrongPath, store: store, path: "/synthetic/stale-path.png")
        XCTAssertEqual(try matches(store, .text, "istanbul 中文"), Set([note.id]))
        XCTAssertEqual(try matches(store, .text, "headline kamera private-notes"), Set([note.id]))
        XCTAssertEqual(try matches(store, .text, "42%_"), Set([note.id]))
        XCTAssertTrue(try matches(store, .text, "'; DROP TABLE items; --").isEmpty)
        XCTAssertEqual(try matches(store, .link, "episode example.com orbital reference"), Set([link.id]))
        XCTAssertEqual(try matches(store, .image, "istanbul 8427"), Set([image.id]))
        XCTAssertEqual(try matches(store, .image, "orbital"), Set([image.id]), "OCR for a previous path must not match")
        XCTAssertEqual(try store.item(note.id)?.text, "İSTANBUL body 中文")
        XCTAssertTrue(try store.item(image.id)?.retainedAt == nil, "Searching must not retain or pin records")
    }
    func testOpenPanelSearchFollowsEditsPinsRemovalAndOCRIndexChanges() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let store = try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date }), model = QuickPanelModel(store: store, debounce: 0)
        let text = try XCTUnwrap(store.captureText("original")), image = try store.captureImage(f.image())
        func shown() -> [UUID] { settle(model); return model.rows.map(\.id) }
        model.reset(); model.setQuery("newterm"); XCTAssertEqual(shown(), [])
        try store.update(text.id) { $0.text = "newterm" }; XCTAssertEqual(shown(), [text.id])
        model.togglePinnedOnly(); XCTAssertEqual(shown(), [])
        try store.toggleFavorite([text.id]); XCTAssertEqual(shown(), [text.id])
        try store.removeFromShelf([text.id]); XCTAssertEqual(shown(), [])
        model.togglePinnedOnly(); model.setQuery("8427"); XCTAssertEqual(shown(), [])
        try indexOCR("ORBITAL 8427", item: image, store: store); store.imageSearchChanged()
        XCTAssertEqual(shown(), [image.id], "Text found in an image after opening must appear")
    }
}

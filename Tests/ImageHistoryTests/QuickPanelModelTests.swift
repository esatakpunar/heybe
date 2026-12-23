import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor final class QuickPanelModelTests: HistoryTestCase {
    private func store(_ f: SyntheticFixture) throws -> LibraryStore {
        try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date }, moveToTrash: fixtureTrash(f.folder))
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
}

import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor final class QuickPanelWindowTests: HistoryTestCase {
    private func open(_ f: SyntheticFixture, _ texts: [String]) throws -> (QuickPanelWindow, QuickPanelModel, [UUID]) {
        let store = try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date }, moveToTrash: fixtureTrash(f.folder))
        let ids = try texts.map { text in f.date.addTimeInterval(1); return try XCTUnwrap(try store.captureText(text)).id }
        let model = QuickPanelModel(store: store, pasteboard: NSPasteboard(name: .init("quick-panel-window")), debounce: 0)
        let panel = QuickPanelWindow(model: model, reduceMotion: { true })
        model.reset(); settle(model); panel.present(on: NSScreen.main); panel.focusSearch()
        return (panel, model, ids)
    }
    func testFrameIsCenteredSlightlyAboveMiddle() {
        let frame = QuickPanelWindow.frame(in: NSRect(x: 100, y: 50, width: 1440, height: 900))
        XCTAssertEqual(frame.size, NSSize(width: 640, height: 440))
        XCTAssertEqual(frame.midX, 820); XCTAssertEqual(frame.midY, 50 + 504)
    }
    func testFrameFitsSmallScreen() {
        let screen = NSRect(x: 0, y: 0, width: 600, height: 400)
        XCTAssertTrue(screen.contains(QuickPanelWindow.frame(in: screen)))
    }
    func testPresentFocusesSearchFieldWithoutActivatingApp() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let (panel, _, _) = try open(f, ["a"]); defer { panel.close() }
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel)); XCTAssertTrue(panel.canBecomeKey)
        XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        XCTAssertTrue(panel.isVisible); XCTAssertEqual(panel.alphaValue, 1)
        XCTAssertTrue(panel.firstResponder is NSTextView)
    }
    func testTypingReachesModelAndCommandsDoNotReachTheField() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let (panel, model, ids) = try open(f, ["beta", "alpha"]); defer { panel.close() }
        var commands = [QuickPanelCommand](); panel.onCommand = { commands.append($0) }
        for (code, letter) in [(11, "b"), (14, "e")] { panel.sendEvent(panelKey(UInt16(code), letter, window: panel)) }
        settle(model)
        XCTAssertEqual(model.query, "be"); XCTAssertEqual(model.rows.map(\.id), [ids[0]])
        panel.sendEvent(panelKey(125, "\u{F701}", window: panel)); panel.sendEvent(panelKey(36, "\r", window: panel))
        panel.sendEvent(panelKey(49, " ", window: panel)); settle(model)
        XCTAssertEqual(commands, [.move(1, extending: false), .copyAndClose]); XCTAssertEqual(model.query, "be ")
    }
    func testMenuKeyEquivalentsReachThePanelFirst() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let (panel, _, _) = try open(f, ["a"]); defer { panel.close() }
        var commands = [QuickPanelCommand](); panel.onCommand = { commands.append($0) }
        XCTAssertTrue(panel.performKeyEquivalent(with: panelKey(8, "c", .command, window: panel)))
        XCTAssertEqual(commands, [.copy])
    }
    func testResetClearsTheVisibleField() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let (panel, model, _) = try open(f, ["a"]); defer { panel.close() }
        panel.sendEvent(panelKey(0, "a", window: panel)); XCTAssertEqual(panel.searchField.stringValue, "a")
        model.reset(); settle(model); XCTAssertEqual(panel.searchField.stringValue, "")
    }
    func testComposingTextKeepsReturnInTheEditor() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let (panel, _, _) = try open(f, ["a"]); defer { panel.close() }
        var commands = [QuickPanelCommand](); panel.onCommand = { commands.append($0) }
        let editor = try XCTUnwrap(panel.firstResponder as? NSTextView)
        editor.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        panel.sendEvent(panelKey(125, "\u{F701}", window: panel))
        XCTAssertTrue(commands.isEmpty)
    }
    func testDismissOrdersOutImmediately() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; let (panel, _, _) = try open(f, ["a"])
        panel.dismiss(); XCTAssertFalse(panel.isVisible)
    }
    /// QUICK_PANEL_SNAPSHOTS=<folder> writes the panel's states for review.
    func testSnapshots() throws {
        guard let folder = ProcessInfo.processInfo.environment["QUICK_PANEL_SNAPSHOTS"] else { return }
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for scene in ["full", "empty", "no-results", "long"] {
                let f = try SyntheticFixture(); defer { f.cleanup() }
                let texts = scene == "empty" ? [] : scene == "long" ? [String(repeating: "Very long single line ", count: 80), "first line\nsecond line\nthird line"] : ["npm run build", "Toplantı notları: yarın 10:00’da ekip toplantısı", "git push origin main"]
                let (panel, model, ids) = try open(f, texts); defer { panel.close() }
                panel.appearance = NSAppearance(named: appearance)
                if scene == "full" {
                    f.date.addTimeInterval(1); try model.store.captureImage(try f.image(name: "Ekran Resmi 2026-12-23.png"))
                    f.date.addTimeInterval(1); try model.store.captureLink(URL(string: "https://github.com/example/project")!)
                    try model.store.toggleFavorite([ids[1]]); settle(model); model.moveToBoundary(last: false); model.move(1)
                }
                if scene == "no-results" { model.setQuery("zzz"); settle(model) }
                RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                let view = try XCTUnwrap(panel.contentView), bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(scene).png"))
            }
        }
    }
}

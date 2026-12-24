import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

/// A new screenshot: history, clipboard, and the card in the corner.
@MainActor final class ScreenshotCardTests: HistoryTestCase {
    @MainActor private struct Setup {
        let f: SyntheticFixture, store: LibraryStore, app: AppDelegate, board: NSPasteboard
        var card: ScreenshotCard? { app.screenshotCard }
        var settings: ScreenshotCardSettings { .init(defaults: f.defaults) }
        func screenshot() throws -> URL { try f.image(name: "Screenshot \(UUID()).png") }
        func close() { app.screenshotCard?.dismiss(); app.previewWindow?.close(); board.releaseGlobally(); f.cleanup() }
    }
    private func setup() throws -> Setup {
        _ = NSApplication.shared
        let f = try SyntheticFixture()
        let store = try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date }, moveToTrash: fixtureTrash(f.folder))
        let board = NSPasteboard(name: .init("screenshot-card-\(UUID())")); board.clearContents()
        board.setString("before", forType: .string)
        let line = Line(defaults: f.defaults, inbox: f.inbox, now: { f.date }, library: store)
        return Setup(f: f, store: store, app: AppDelegate(line: line, watchesFiles: false, copyPasteboard: board, ownsKeyboardFocus: { true }), board: board)
    }
    private func wait(_ timeout: TimeInterval = 5, until done: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
    }
    private let mark = ImageMarkupDocument(elements: [ImageMarkupElement(tool: .rectangle, points: [.init(x: 0.1, y: 0.1), .init(x: 0.9, y: 0.9)])])

    func testScreenshotIsSavedCopiedAndShownWithoutTakingTheKeyboard() throws {
        let s = try setup(); defer { s.close() }
        let url = try s.screenshot()
        s.app.receiveScreenshot(url)
        let card = try XCTUnwrap(s.card), record = try XCTUnwrap(s.store.item(card.itemID))
        XCTAssertEqual(record.fileURL?.lastPathComponent, url.lastPathComponent)
        XCTAssertEqual(s.board.data(forType: .png), try Data(contentsOf: url))
        XCTAssertNotNil(record.lastCopiedAt)
        XCTAssertTrue(card.window.isVisible); XCTAssertFalse(card.window.canBecomeKey); XCTAssertFalse(card.window.isKeyWindow)
        XCTAssertEqual(card.status.stringValue, L("Copied")); XCTAssertTrue(card.copyButton.isHidden)
    }
    func testWithoutAutomaticCopyingTheCardOffersCopy() throws {
        let s = try setup(); defer { s.close() }
        s.settings.copiesAutomatically = false
        s.app.receiveScreenshot(try s.screenshot())
        XCTAssertEqual(s.board.string(forType: .string), "before")
        let card = try XCTUnwrap(s.card)
        XCTAssertFalse(card.copyButton.isHidden)
        card.copyButton.performClick(nil)
        XCTAssertNotNil(s.board.data(forType: .png)); XCTAssertEqual(card.status.stringValue, L("Copied"))
    }
    func testCardCanBeTurnedOffWhileCopyingStaysOn() throws {
        let s = try setup(); defer { s.close() }
        s.settings.showsCard = false
        s.app.receiveScreenshot(try s.screenshot())
        XCTAssertNil(s.card); XCTAssertNotNil(s.board.data(forType: .png))
    }
    func testCopiedImagesInTheSameFolderShowNoCardAndLeaveTheClipboardAlone() throws {
        let s = try setup(); defer { s.close() }
        s.app.receiveScreenshot(try s.f.image())
        XCTAssertNil(s.card); XCTAssertEqual(s.board.string(forType: .string), "before")
        XCTAssertEqual(try s.store.unsavedHistoryCount(kind: .image), 1)
    }
    func testNewerScreenshotReplacesTheCard() throws {
        let s = try setup(); defer { s.close() }
        s.app.receiveScreenshot(try s.screenshot()); let first = try XCTUnwrap(s.card)
        s.f.date += 1; s.app.receiveScreenshot(try s.screenshot())
        XCTAssertFalse(first.window.isVisible); XCTAssertNotEqual(s.card?.itemID, first.itemID); XCTAssertEqual(s.card?.window.isVisible, true)
    }
    func testDismissKeepsTheScreenshot() throws {
        let s = try setup(); defer { s.close() }
        s.app.receiveScreenshot(try s.screenshot()); let card = try XCTUnwrap(s.card)
        card.closeButton.performClick(nil)
        XCTAssertNil(s.card); XCTAssertFalse(card.window.isVisible); XCTAssertNil(try s.store.item(card.itemID)?.deletedAt)
    }
    func testEditOpensTheEditorAndSavedEditsAreCopied() throws {
        for copies in [true, false] {
            let s = try setup(); defer { s.close() }
            s.settings.copiesAutomatically = copies
            s.app.receiveScreenshot(try s.screenshot()); let id = try XCTUnwrap(s.card?.itemID)
            s.card?.editButton.performClick(nil)
            wait { s.app.preview != nil }
            let preview = try XCTUnwrap(s.app.preview)
            XCTAssertEqual(s.app.previewSession?.currentID, id); XCTAssertTrue(preview.isMarkupEditing); XCTAssertNil(s.card)
            let count = s.board.changeCount
            preview.canvas.load(mark); XCTAssertTrue(preview.finishMarkup())
            let edited = try XCTUnwrap(s.store.item(id)?.fileURL)
            if copies { XCTAssertEqual(s.board.data(forType: .png), try Data(contentsOf: edited)) }
            else { XCTAssertEqual(s.board.changeCount, count) }
        }
    }
    func testEditsOpenedElsewhereAreNotCopied() throws {
        let s = try setup(); defer { s.close() }
        s.app.receiveScreenshot(try s.screenshot()); let id = try XCTUnwrap(s.card?.itemID)
        s.app.panelModel?.reset(); settle(try XCTUnwrap(s.app.panelModel)); s.app.showPanelPreview(id)
        let preview = try XCTUnwrap(s.app.preview), count = s.board.changeCount
        preview.beginMarkup(); preview.canvas.load(mark); XCTAssertTrue(preview.finishMarkup())
        XCTAssertEqual(s.board.changeCount, count)
    }
    func testScreenshotLeavesUnfinishedEditsAlone() throws {
        let s = try setup(); defer { s.close() }
        s.app.receiveScreenshot(try s.screenshot()); let id = try XCTUnwrap(s.card?.itemID)
        s.card?.editButton.performClick(nil); wait { s.app.preview != nil }
        let preview = try XCTUnwrap(s.app.preview); preview.canvas.load(mark)
        s.f.date += 1; s.app.receiveScreenshot(try s.screenshot())
        XCTAssertTrue(preview.hasUnsavedMarkup); XCTAssertNil(try s.store.item(id)?.imageMarkup)
        preview.onSaveMarkup = { _ in true }
    }
    func testCopyTextPutsTheRecognizedTextOnTheClipboard() throws {
        let s = try setup(); defer { s.close() }
        let url = try s.screenshot()
        s.app.receiveScreenshot(url); let card = try XCTUnwrap(s.card)
        let stored = try XCTUnwrap(s.store.item(card.itemID)?.fileURL), key = try XCTUnwrap(ImageSearchWorker.fingerprint(stored))
        let connection = try LibraryDatabase(url: s.store.databaseURL, verify: false)
        try connection.execute("INSERT OR REPLACE INTO image_analysis VALUES(?,?,?,?,?,?,?)", [.text(card.itemID.uuidString), .text(stored.path), .text(key), .text("vision-ocr-v1"), .text("invoice 42"), .text("Invoice 42"), .blob(Data())])
        card.textButton.performClick(nil)
        wait { card.status.stringValue == L("Image text copied") }
        XCTAssertEqual(card.status.stringValue, L("Image text copied")); XCTAssertEqual(s.board.string(forType: .string), "Invoice 42")
    }
    func testFailedTextReadingLeavesTheCopiedScreenshot() throws {
        let s = try setup(); defer { s.close() }
        // One pixel is too small for text recognition.
        s.app.receiveScreenshot(try s.screenshot()); let card = try XCTUnwrap(s.card)
        card.textButton.performClick(nil)
        wait(20) { ![L("Copied"), L("Reading image text…")].contains(card.status.stringValue) }
        XCTAssertTrue([L("Could not copy image text"), L("No text found in image")].contains(card.status.stringValue))
        XCTAssertNotNil(s.board.data(forType: .png))
    }
    func testScreenRecordingShowsTheCardButIsNotCopied() throws {
        let s = try setup(); defer { s.close() }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let movie = s.f.inbox.appendingPathComponent("Screen Recording.mov")
        try FileManager.default.createDirectory(at: s.f.inbox, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: root.appendingPathComponent("Tests/Fixtures/recordings/synthetic-rgb-tone.mov"), to: movie)
        s.app.receiveScreenshot(movie); let card = try XCTUnwrap(s.card)
        XCTAssertEqual(s.board.string(forType: .string), "before"); XCTAssertFalse(card.copyButton.isHidden); XCTAssertTrue(card.editButton.isHidden)
        card.copyButton.performClick(nil)
        XCTAssertEqual(s.board.string(forType: .fileURL), movie.absoluteString)
    }

    private func looseCard(recording: Bool = false, copied: Bool = false, lifetime: TimeInterval = 0.05, inside: @escaping () -> Bool = { false }) -> ScreenshotCard {
        _ = NSApplication.shared
        return ScreenshotCard(itemID: UUID(), fileURL: URL(fileURLWithPath: "/tmp/none.png"), image: NSImage(size: NSSize(width: 1600, height: 900)),
                              isRecording: recording, copied: copied, lifetime: lifetime, pointerInside: inside)
    }
    func testCardLeavesByItselfButWaitsForThePointer() {
        var inside = true, closed = 0
        let card = looseCard(inside: { inside }); card.onClose = { closed += 1 }
        card.present(on: NSScreen.main); defer { card.dismiss() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(closed, 0); XCTAssertTrue(card.window.isVisible)
        inside = false; wait { closed > 0 }
        XCTAssertEqual(closed, 1); XCTAssertFalse(card.window.isVisible)
    }
    func testRecordingOffersOnlyCopy() {
        let card = looseCard(recording: true)
        XCTAssertTrue(card.editButton.isHidden); XCTAssertTrue(card.textButton.isHidden); XCTAssertFalse(card.copyButton.isHidden)
    }
    func testLongButtonTitlesDoNotWidenTheCard() {
        let card = looseCard()
        card.copyButton.title = "Copier"; card.editButton.title = "Modifier"; card.textButton.title = "Copier le texte"
        card.window.contentView?.layoutSubtreeIfNeeded(); card.window.layoutIfNeeded()
        XCTAssertEqual(card.window.frame.size, ScreenshotCard.size)
    }
    func testCardSitsInTheBottomRightCornerOfItsScreen() {
        let visible = NSRect(x: -1440, y: 100, width: 1440, height: 800)
        let frame = ScreenshotCard.frame(in: visible)
        XCTAssertTrue(visible.contains(frame)); XCTAssertEqual(visible.maxX - frame.maxX, frame.minY - visible.minY)
        XCTAssertLessThan(visible.maxX - frame.maxX, 40)
    }
    func testSettingsStartOnAndAreRemembered() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let settings = ScreenshotCardSettings(defaults: f.defaults)
        XCTAssertTrue(settings.showsCard); XCTAssertTrue(settings.copiesAutomatically)
        settings.showsCard = false; settings.copiesAutomatically = false
        XCTAssertFalse(ScreenshotCardSettings(defaults: f.defaults).showsCard); XCTAssertFalse(ScreenshotCardSettings(defaults: f.defaults).copiesAutomatically)
    }
}

import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor final class PreviewInteractionTests: HistoryTestCase {
    private func key(_ code: UInt16, flags: NSEvent.ModifierFlags = [], text: String = "") -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
    }
    func testTextEditsPreserveIdentityDatePinOrderAndExportedCopy() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let texts = f.texts(); texts.add("first note"); let before = texts.entries[0]
        texts.togglePin(before.id); texts.add("second note")
        let file = try texts.materialize(try XCTUnwrap(texts.entries.first { $0.id == before.id }))
        let edited = "İstanbul 👋\n中文\nEdited note"
        XCTAssertTrue(texts.updateText(before.id, to: edited))
        let after = try XCTUnwrap(texts.entries.first { $0.id == before.id })
        XCTAssertEqual(after.capturedAt, before.capturedAt); XCTAssertTrue(after.pinned)
        XCTAssertEqual(texts.entries.last?.id, before.id)
        XCTAssertEqual(f.texts().entries, texts.entries)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), edited)
        XCTAssertEqual(try texts.materialize(after), file)
        XCTAssertTrue(texts.updateText(before.id, to: ""))
        XCTAssertEqual(texts.entries.last?.text, "")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "")
    }
    func testEditingRejectsCorruptArchiveAndSymlinkWithoutChangingData() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let texts = f.texts(); texts.add("original note"); let id = texts.entries[0].id
        let target = f.folder.appendingPathComponent("outside.txt"); try Data("outside".utf8).write(to: target)
        let materialized = texts.folder.appendingPathComponent("Text \(id).txt")
        try FileManager.default.createSymbolicLink(at: materialized, withDestinationURL: target)
        XCTAssertFalse(texts.updateText(id, to: "edited"))
        XCTAssertEqual(f.texts().entries[0].text, "original note")
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "outside")
        let corrupt = Data("invalid archive".utf8); try corrupt.write(to: texts.archive)
        XCTAssertFalse(f.texts().updateText(id, to: "edited"))
        XCTAssertEqual(try Data(contentsOf: texts.archive), corrupt)
    }
    func testBorderlessTextPreviewSeparatesBrowsingAndEditingKeysAndFlushesEdits() throws {
        _ = NSApplication.shared
        let preview = TextPreview(text: "original")
        defer { preview.window.close() }
        XCTAssertFalse(preview.window.styleMask.contains(.titled)); XCTAssertTrue(preview.window.canBecomeKey)
        XCTAssertFalse(preview.textView.isEditable)
        var keys = 0; var saved = ""
        preview.onKey = { _ in keys += 1; return true }; preview.onSave = { saved = $0; return true }
        XCTAssertTrue(preview.routeKey(key(124))); XCTAssertEqual(keys, 1)
        preview.beginEditing(); XCTAssertTrue(preview.textView.isEditable)
        XCTAssertFalse(preview.routeKey(key(124))); XCTAssertFalse(preview.routeKey(key(49)))
        XCTAssertFalse(preview.routeKey(key(8, flags: .command, text: "c")))
        XCTAssertTrue(preview.routeKey(key(35, flags: .command, text: "p")))
        preview.textView.string = "updated 👋"; preview.textDidChange(Notification(name: NSText.didChangeNotification))
        XCTAssertTrue(preview.flushEdits()); XCTAssertEqual(saved, "updated 👋")
        preview.replaceText("neighbor"); XCTAssertFalse(preview.isEditing); XCTAssertFalse(preview.textView.isEditable)
        XCTAssertTrue(preview.routeKey(key(124)))
    }
    func testFailedTextSaveKeepsDraftForCorrection() throws {
        _ = NSApplication.shared
        let preview = TextPreview(text: "original"); defer { preview.window.close() }
        preview.onSave = { _ in false }; preview.beginEditing()
        preview.textView.string = "draft"; preview.textDidChange(Notification(name: NSText.didChangeNotification))
        XCTAssertFalse(preview.flushEdits()); XCTAssertEqual(preview.textView.string, "draft")
        XCTAssertTrue(preview.isEditing)
    }
    func testEditingMenuSelectsAndCopiesUnicodePreviewTextToPrivateClipboard() throws {
        _ = NSApplication.shared
        let board = NSPasteboard(name: NSPasteboard.Name("local.clipboardline.editing-test.\(UUID())"))
        defer { board.releaseGlobally() }
        let value = "İstanbul 👋\n中文\nA note"
        let preview = TextPreview(text: value, copyPasteboard: board)
        defer { preview.window.close() }
        preview.beginEditing()
        let menu = EditingMenu.makeMenu()
        let select = try XCTUnwrap(menu.items.firstIndex { $0.action == NSSelectorFromString("selectAll:") })
        let copy = try XCTUnwrap(menu.items.firstIndex { $0.action == NSSelectorFromString("copy:") })
        menu.items[select].target = preview.textView; menu.items[copy].target = preview.textView
        menu.performActionForItem(at: select)
        XCTAssertEqual(preview.textView.selectedRange(), NSRange(location: 0, length: (value as NSString).length))
        menu.performActionForItem(at: copy)
        XCTAssertEqual(board.string(forType: .string), value)
        preview.textView.setSelectedRange((value as NSString).range(of: "中文"))
        menu.performActionForItem(at: copy)
        XCTAssertEqual(board.string(forType: .string), "中文")
        XCTAssertEqual(preview.textView.string, value)
    }
    func testFastScrollLoadsOnlyTheLatestRangeOffMainThread() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let store = ThumbnailStore(), urls = try (0..<60).map { _ in try f.image() }
        for start in 0...50 { store.request(Array(urls[start..<(start + 10)]), pixels: 64) }
        let deadline = Date().addingTimeInterval(5), last = Array(urls.suffix(10))
        while (store.pendingCount > 0 || last.contains { store.image(for: $0, pixels: 64) == nil }) && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(last.allSatisfy { store.image(for: $0, pixels: 64) != nil }); XCTAssertNil(store.image(for: urls[25], pixels: 64))
        XCTAssertFalse(store.decodedOnMainThread); XCTAssertTrue(store.peakConcurrentDecodes <= 2)
        XCTAssertTrue(store.decodeCount <= 12, "Ranges passed on the way must not be decoded")
    }
    func testThumbnailBudgetDoesNotContinuouslyDecodeAnOversizedRange() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 512, pixelsHigh: 512,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.bitmapData?.initialize(repeating: 0, count: rep.bytesPerRow * rep.pixelsHigh)
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let urls = try (0..<40).map { _ in let url = try f.image(); try data.write(to: url); return url }
        let thumbnails = ThumbnailStore(); thumbnails.request(urls, pixels: 512)
        let deadline = Date().addingTimeInterval(4)
        while thumbnails.pendingCount > 0 && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(thumbnails.pendingCount, 0); XCTAssertTrue(thumbnails.decodeCount <= 32)
        XCTAssertTrue(thumbnails.cachedCount <= 64); XCTAssertTrue(thumbnails.cachedBytes <= ThumbnailStore.maximumBytes)
        let decoded = thumbnails.decodeCount
        thumbnails.request(urls, pixels: 512); RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(thumbnails.decodeCount, decoded)
        thumbnails.request(Array(urls.suffix(4)), pixels: 512)
        let latestDeadline = Date().addingTimeInterval(2)
        while thumbnails.pendingCount > 0 && Date() < latestDeadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(urls.suffix(4).allSatisfy { thumbnails.image(for: $0, pixels: 512) != nil })
        XCTAssertTrue(thumbnails.peakConcurrentDecodes <= 2); XCTAssertFalse(thumbnails.decodedOnMainThread)
    }
}

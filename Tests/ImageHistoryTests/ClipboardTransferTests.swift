import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

final class ClipboardTransferTests: HistoryTestCase {
    @MainActor private func fixture(_ body: (SyntheticFixture) throws -> Void) throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }; try body(f)
    }
    @MainActor func testNamedPasteboardContainsEveryImageAndFinderFileURL() throws {
        try fixture { f in
            let urls = try (0..<3).map { _ in try f.image() }
            let pasteboard = NSPasteboard.withUniqueName(); defer { pasteboard.releaseGlobally() }
            XCTAssertTrue(ClipboardTransfer.write(try ClipboardTransfer.imageItems(urls), to: pasteboard))
            XCTAssertEqual(pasteboard.pasteboardItems?.count, 3)
            XCTAssertEqual(pasteboard.pasteboardItems?.compactMap { $0.string(forType: .fileURL) }, urls.map(\.absoluteString))
            XCTAssertEqual(pasteboard.pasteboardItems?.compactMap { $0.data(forType: .png) }.count, 3)
            let objects = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
            XCTAssertEqual(objects?.map(\.path), urls.map(\.path))
            XCTAssertEqual((pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage])?.count, 3)
        }
    }
    @MainActor func testFailedTransferLeavesNamedPasteboardAndOriginalsUntouched() throws {
        try fixture { f in
            let pasteboard = NSPasteboard.withUniqueName(); defer { pasteboard.releaseGlobally() }
            pasteboard.setString("synthetic sentinel", forType: .string)
            let url = try f.image(), bytes = try Data(contentsOf: url); let change = pasteboard.changeCount
            var rejected = false
            do { _ = try ClipboardTransfer.imageItems([url, f.folder.appendingPathComponent("missing.png")]) } catch { rejected = true }
            XCTAssertTrue(rejected); XCTAssertEqual(pasteboard.changeCount, change)
            XCTAssertEqual(pasteboard.string(forType: .string), "synthetic sentinel"); XCTAssertEqual(try Data(contentsOf: url), bytes)
            XCTAssertFalse(ClipboardTransfer.write([], to: pasteboard)); XCTAssertEqual(pasteboard.changeCount, change)
        }
    }
    @MainActor func testPanelTextDragRefusesSymlinkWithoutOverwritingTarget() throws {
        try fixture { f in
            let store = try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date }), model = QuickPanelModel(store: store)
            let record = try XCTUnwrap(store.captureText("synthetic private text"))
            let file = try LibraryTransfer.materialize(record, store: store)
            XCTAssertEqual(model.dragItems(for: record.id).map(\.id), [record.id])
            let original = f.folder.appendingPathComponent("original.txt"), marker = Data("keep synthetic target".utf8); try marker.write(to: original)
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: original)
            XCTAssertTrue(model.dragItems(for: record.id).isEmpty); XCTAssertNotNil(model.notice)
            XCTAssertEqual(try Data(contentsOf: original), marker); XCTAssertNotNil(try store.item(record.id))
        }
    }
    @MainActor func testBorderlessPreviewHasNoFooterAndCannotZoomBelowFit() throws {
        try fixture { f in
            let url = try f.image(), bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600, pixelsHigh: 400, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
            let preview = try XCTUnwrap(ImagePreview(url: url))
            XCTAssertFalse(preview.window.styleMask.contains(.titled)); XCTAssertTrue(preview.window.canBecomeKey)
            XCTAssertFalse(preview.window.hidesOnDeactivate); XCTAssertEqual(preview.scroll.fittedSize, preview.window.frame.size)
            XCTAssertEqual(preview.scroll.documentView?.frame.size, preview.scroll.fittedSize)
            XCTAssertEqual(preview.scroll.superview, preview.window.contentView)
            XCTAssertEqual(preview.scroll.frame, preview.window.contentView?.bounds)
            XCTAssertTrue(preview.toolbar.isHidden)
            let down = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: -100, wheel2: 0, wheel3: 0))
            preview.scroll.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: down)))
            XCTAssertEqual(preview.scroll.zoom.scale, 1); XCTAssertEqual(preview.scroll.documentView?.frame.size, preview.scroll.fittedSize)
        }
    }
}

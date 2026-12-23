import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

/// People have to notice that an image can be edited without knowing a key.
@MainActor final class PreviewEditingEntryTests: HistoryTestCase {
    private func image(_ f: SyntheticFixture, _ width: Int, _ height: Int) throws -> URL {
        let url = try f.image()
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        if let bytes = bitmap.bitmapData { memset(bytes, 200, bitmap.bytesPerRow * height) }
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
        return url
    }
    func testEditButtonIsVisibleWithoutThePointerForEveryImageSize() throws {
        _ = NSApplication.shared
        let f = try SyntheticFixture(); defer { f.cleanup() }
        for (width, height) in [(900, 600), (60, 40), (1200, 30), (30, 500)] {
            let preview = try XCTUnwrap(ImagePreview(url: image(f, width, height)))
            defer { preview.requestClose() }
            preview.show(); let surface = try XCTUnwrap(preview.window.contentView); surface.layoutSubtreeIfNeeded()
            let button = try XCTUnwrap(preview.controls.markupButton), frame = button.convert(button.bounds, to: surface)
            XCTAssertFalse(button.isHiddenOrHasHiddenAncestor, "\(width)x\(height)")
            XCTAssertTrue(surface.bounds.contains(frame), "\(width)x\(height): \(frame) in \(surface.bounds)")
            XCTAssertEqual(button.title, L("Edit image")); XCTAssertGreaterThan(frame.width, 60)
            if height < 100 {
                XCTAssertFalse(preview.scroll.frame.intersects(preview.controls.frame), "A small image is not covered by its controls")
            }
            XCTAssertLessThanOrEqual(preview.scroll.frame.width, CGFloat(width) + 1, "A small image is not enlarged")
            button.performClick(nil); XCTAssertTrue(preview.isMarkupEditing)
            XCTAssertTrue(preview.finishMarkup()); XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
        }
    }
    func testAllToolsFitWhenEditingStarts() throws {
        _ = NSApplication.shared
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let preview = try XCTUnwrap(ImagePreview(url: image(f, 300, 200))); defer { preview.requestClose() }
        preview.show(); preview.beginMarkup(); preview.window.contentView?.layoutSubtreeIfNeeded()
        if (preview.window.screen?.visibleFrame.width ?? 0) > 1000 { XCTAssertFalse(preview.toolbar.isCompact) }
        XCTAssertGreaterThanOrEqual(preview.controls.frame.minX, 0)
    }
}

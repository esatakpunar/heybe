import AppKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor final class AppIconTests: HistoryTestCase {
    private func ink(_ image: NSImage) throws -> Int {
        let side = 72
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side)); NSGraphicsContext.current?.flushGraphics()
        return (0..<side).reduce(0) { sum, x in sum + (0..<side).filter { (bitmap.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.5 }.count }
    }
    func testMenuBarIconAdaptsToTheBarAndShowsWhetherAnythingIsCollected() throws {
        let on = AppIdentity.icon(HeybeIcon.filled, side: 18), off = AppIdentity.icon(HeybeIcon.outline, side: 18)
        XCTAssertTrue(on.isTemplate); XCTAssertTrue(off.isTemplate); XCTAssertEqual(on.size, NSSize(width: 18, height: 18))
        XCTAssertGreaterThan(try ink(off), 300); XCTAssertGreaterThan(try ink(on), try ink(off) + 200)
        XCTAssertTrue(CGRect(x: 0, y: 0, width: 100, height: 100).contains(HeybeIcon.filled.boundingBoxOfPath), "Nothing may be cut off")
    }
}

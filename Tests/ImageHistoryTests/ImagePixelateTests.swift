import AppKit
import ImageIO
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor final class ImagePixelateTests: HistoryTestCase {
    private typealias RGBA = [UInt8]

    /// `pixel` receives top-left coordinates.
    private func source(_ folder: URL, width: Int, height: Int, pixel: (Int, Int) -> RGBA) throws -> URL {
        let url = folder.appendingPathComponent("pixelate-\(UUID()).png")
        var bytes = [UInt8](); bytes.reserveCapacity(width * height * 4)
        for y in 0..<height { for x in 0..<width { bytes += pixel(x, y) } }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        let image = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil); XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }
    private func pixels(_ png: Data) throws -> (width: Int, height: Int, at: (Int, Int) -> RGBA) {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)), width = image.width
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: image.height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: image.height))
        let bytes = [UInt8](Data(bytes: try XCTUnwrap(context.data), count: width * image.height * 4))
        return (width, image.height, { x, y in Array(bytes[((y * width + x) * 4)..<((y * width + x) * 4 + 4)]) })
    }
    /// Columns 100–299 and rows 50–149, counted from the top left of 400 × 200.
    private let box = ImageMarkupElement(tool: .pixelate, points: [.init(x: 0.25, y: 0.25), .init(x: 0.75, y: 0.75)])
    /// Four-pixel stripes stand in for small text.
    private func stripes(_ x: Int, _ y: Int) -> RGBA { (x / 4) % 2 == 0 ? [0, 0, 0, 255] : [255, 255, 255, 255] }

    func testExportReplacesDetailWithLargeBlocksAndLeavesTheRestAlone() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let url = try source(f.folder, width: 400, height: 200, pixel: stripes)
        let result = try pixels(ImageMarkupRenderer.render(sourceURL: url, document: .init(elements: [box])))
        XCTAssertEqual(result.width, 400); XCTAssertEqual(result.height, 200)
        var blocks = Set<RGBA>(), narrowest = Int.max, run = 1
        for x in 100..<300 {
            let value = result.at(x, 100); blocks.insert(value)
            XCTAssertTrue((40...215).contains(value[0]), "No pixel keeps a stripe's own black or white")
            XCTAssertEqual(value[3], 255)
            if x > 100 { if result.at(x - 1, 100) == value { run += 1 } else { narrowest = min(narrowest, run); run = 1 } }
        }
        XCTAssertGreaterThanOrEqual(min(narrowest, run), 24); XCTAssertLessThanOrEqual(blocks.count, 8)
        for (x, y) in [(0, 0), (99, 100), (300, 100), (200, 49), (200, 150), (399, 199)] { XCTAssertEqual(result.at(x, y), stripes(x, y), "\(x),\(y)") }
    }
    func testBlocksKeepTheColorOfTheirOwnPlace() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let url = try source(f.folder, width: 400, height: 200) { x, y in y < 100 ? (x < 200 ? [255, 0, 0, 255] : [0, 255, 0, 255]) : [0, 0, 255, 255] }
        let result = try pixels(ImageMarkupRenderer.render(sourceURL: url, document: .init(elements: [box])))
        XCTAssertGreaterThan(result.at(105, 55)[0], 200); XCTAssertGreaterThan(result.at(295, 55)[1], 200); XCTAssertGreaterThan(result.at(105, 145)[2], 200)
    }
    /// Nothing below may shine through where the image itself is see-through.
    func testBlocksAreOpaqueOverTransparencyAndCoverEarlierMarks() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let url = try source(f.folder, width: 400, height: 200) { _, _ in [0, 0, 0, 0] }
        let mark = ImageMarkupElement(tool: .rectangle, points: [.init(x: 0.4, y: 0.4), .init(x: 0.6, y: 0.6)], color: .red, fill: true)
        let result = try pixels(ImageMarkupRenderer.render(sourceURL: url, document: .init(elements: [mark, box])))
        XCTAssertEqual(result.at(200, 100), [255, 255, 255, 255]); XCTAssertEqual(result.at(10, 10)[3], 0)
    }
    func testThinAndFullImageBoxesRender() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let url = try source(f.folder, width: 90, height: 30, pixel: stripes)
        for points in [[MarkupPoint(x: 0, y: 0), .init(x: 1, y: 1)], [.init(x: 0.9, y: 0.5), .init(x: 0.1, y: 0.5)], [.init(x: 1, y: 0), .init(x: 1, y: 1)]] {
            let result = try pixels(ImageMarkupRenderer.render(sourceURL: url, document: .init(elements: [.init(tool: .pixelate, points: points)])))
            XCTAssertEqual(result.width, 90)
        }
    }
    func testDocumentSurvivesSavingAndNeedsTwoPoints() throws {
        let document = ImageMarkupDocument(elements: [box])
        XCTAssertEqual(try JSONDecoder().decode(ImageMarkupDocument.self, from: JSONEncoder().encode(document)), document)
        XCTAssertNil(try? ImageMarkupDocument(elements: [.init(tool: .pixelate, points: [.init(x: 0, y: 0)])]).validated())
    }
    func testDrawnBoxIsSelectedByClickingItsMiddle() throws {
        _ = NSApplication.shared
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let preview = try XCTUnwrap(ImagePreview(url: source(f.folder, width: 600, height: 400, pixel: stripes)))
        preview.onSaveMarkup = { _ in true }; defer { preview.requestClose() }
        preview.show(); XCTAssertTrue(preview.perform(.markupPixelate)); XCTAssertEqual(preview.canvas.tool, .pixelate)
        let canvas = preview.canvas
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: canvas.convert(NSPoint(x: canvas.bounds.width * x, y: canvas.bounds.height * y), to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: preview.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        canvas.mouseDown(with: mouse(.leftMouseDown, 0.2, 0.2)); canvas.mouseDragged(with: mouse(.leftMouseDragged, 0.7, 0.7)); canvas.mouseUp(with: mouse(.leftMouseUp, 0.7, 0.7))
        XCTAssertEqual(preview.document.elements.map(\.tool), [.pixelate])
        canvas.setTool(.select); XCTAssertNil(canvas.selectedID)
        canvas.mouseDown(with: mouse(.leftMouseDown, 0.45, 0.45)); canvas.mouseUp(with: mouse(.leftMouseUp, 0.45, 0.45))
        XCTAssertNotNil(canvas.selectedID)
    }
}

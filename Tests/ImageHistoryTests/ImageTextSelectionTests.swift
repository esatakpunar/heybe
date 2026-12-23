import AppKit
import VisionKit
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor func textImage(_ url: URL, lines: [(String, CGFloat)], size: NSSize = NSSize(width: 900, height: 300)) throws {
    let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSColor.white.setFill(); NSRect(origin: .zero, size: size).fill()
    for (text, y) in lines { (text as NSString).draw(at: NSPoint(x: 60, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 26), .foregroundColor: NSColor.black]) }
    NSGraphicsContext.restoreGraphicsState()
    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
}

@MainActor final class ImageTextSelectionTests: HistoryTestCase {
    private let link = "https://github.com/example/project", other = "Some other line of text here"
    private func wait(_ message: String, _ predicate: () -> Bool) {
        let end = Date().addingTimeInterval(15)
        while !predicate() && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(predicate(), message)
    }
    private func opened(_ f: SyntheticFixture, board: NSPasteboard? = nil) throws -> ImagePreview {
        _ = NSApplication.shared
        let url = try f.image(); try textImage(url, lines: [(link, 200), (other, 50)])
        let preview = try XCTUnwrap(ImagePreview(url: url, copyPasteboard: board))
        preview.show(); wait("Text was not read") { preview.textSelection.transcript.contains(self.link) }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        return preview
    }
    /// Unit coordinates of the image, through the window as a real drag.
    private func drag(_ preview: ImagePreview, from: NSPoint, to: NSPoint) {
        let canvas = preview.canvas
        func event(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: canvas.convert(NSPoint(x: canvas.bounds.width * p.x, y: canvas.bounds.height * p.y), to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: preview.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        // Through the application's own queue: selecting text tracks events there.
        for value in [event(.leftMouseDown, from), event(.leftMouseDragged, NSPoint(x: (from.x + to.x) / 2, y: to.y)), event(.leftMouseDragged, to), event(.leftMouseUp, to)] {
            NSApp.postEvent(value, atStart: false)
        }
        func pump(_ seconds: TimeInterval, until done: (NSEvent) -> Bool) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                guard let next = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) else { continue }
                NSApp.sendEvent(next); if done(next) { return }
            }
        }
        // A tracking loop may take the release itself, so its absence is no failure.
        pump(2) { $0.type == .leftMouseUp }; pump(0.2) { _ in false }
    }
    private func hit(_ preview: ImagePreview, _ x: CGFloat, _ y: CGFloat) throws -> NSView {
        let canvas = preview.canvas, content = try XCTUnwrap(preview.window.contentView)
        return try XCTUnwrap(content.hitTest(canvas.convert(NSPoint(x: canvas.bounds.width * x, y: canvas.bounds.height * y), to: content.superview)))
    }

    func testDraggingOverALinkCopiesOnlyThatText() throws {
        guard ImageAnalyzer.isSupported else { return }
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let board = NSPasteboard(name: .init("image-text-selection-\(UUID())")); defer { board.releaseGlobally() }
        let preview = try opened(f, board: board); defer { preview.requestClose() }
        XCTAssertFalse(preview.copySelectedText(), "Nothing is selected yet")
        XCTAssertFalse(preview.window.isMovableByWindowBackground, "Dragging over text must not move the window")
        drag(preview, from: NSPoint(x: 0.069, y: 0.72), to: NSPoint(x: 0.8, y: 0.72))
        XCTAssertEqual(preview.textSelection.selectedText, link)
        XCTAssertTrue(preview.copySelectedText()); XCTAssertEqual(board.string(forType: .string), link)
    }
    func testCopiedSelectionIsRecordedLikeACopyFromAnotherApp() throws {
        guard ImageAnalyzer.isSupported else { return }
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let board = NSPasteboard(name: .init("image-text-recorded-\(UUID())")), oldOwn = ClipboardWatcher.ownChangeCount
        ClipboardTransfer.watchedName = board.name
        defer { ClipboardTransfer.watchedName = .general; ClipboardWatcher.recordOwnCopy(changeCount: oldOwn); board.releaseGlobally() }
        var links = [String](), texts = [String]()
        let watcher = TextClipboardWatcher(source: SystemClipboardSource(name: board.name), onText: { texts.append($0) }, onLink: { links.append($0.absoluteString) }, capturesLinks: { true })
        watcher.start(); defer { watcher.stop() }
        let preview = try opened(f, board: board); defer { preview.requestClose() }
        preview.textSelection.select(link); XCTAssertTrue(preview.copySelectedText()); watcher.check()
        XCTAssertEqual(links, [link])
        preview.textSelection.select(other); XCTAssertTrue(preview.copySelectedText()); watcher.check()
        XCTAssertEqual(texts, [other])
        XCTAssertTrue(ClipboardTransfer.write(ClipboardTransfer.textItems(["already in the history"]), to: board)); watcher.check()
        XCTAssertEqual(texts, [other], "Heybe's copies of its own items stay out"); XCTAssertEqual(links, [link])
    }
    func testEmptyPartsOfTheImageStillBelongToTheCanvasAndClearTheSelection() throws {
        guard ImageAnalyzer.isSupported else { return }
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let preview = try opened(f); defer { preview.requestClose() }
        XCTAssertTrue(try hit(preview, 0.95, 0.1) === preview.canvas)
        // Rows that are not mirror images of each other catch a flipped lookup.
        for (y, text) in [(CGFloat(0.72), true), (0.22, true), (0.5, false), (0.93, false), (0.06, false)] {
            XCTAssertEqual(try hit(preview, 0.2, y) !== preview.canvas, text, "Text at \(y)")
        }
        drag(preview, from: NSPoint(x: 0.069, y: 0.72), to: NSPoint(x: 0.8, y: 0.72)); XCTAssertNotNil(preview.textSelection.selectedText)
        drag(preview, from: NSPoint(x: 0.95, y: 0.1), to: NSPoint(x: 0.95, y: 0.1)); XCTAssertNil(preview.textSelection.selectedText)
    }
    func testTextIsNotSelectableWhileEditingNorWhereItWasPixelated() throws {
        guard ImageAnalyzer.isSupported else { return }
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let preview = try opened(f); defer { preview.requestClose() }
        let source = try XCTUnwrap(preview.currentURL)
        preview.onSaveMarkup = { [weak preview] document in
            let rendered = f.folder.appendingPathComponent("rendered-\(UUID()).png")
            guard let data = try? ImageMarkupRenderer.render(sourceURL: source, document: document), (try? data.write(to: rendered)) != nil else { return false }
            preview?.updateMarkupSource(source, renderedURL: rendered); return true
        }
        preview.perform(.markupPixelate)
        XCTAssertTrue(preview.textSelection.transcript.isEmpty); XCTAssertTrue(try hit(preview, 0.2, 0.72) === preview.canvas)
        drag(preview, from: NSPoint(x: 0.02, y: 0.55), to: NSPoint(x: 0.98, y: 0.95))
        XCTAssertEqual(preview.document.elements.map(\.tool), [.pixelate]); XCTAssertTrue(preview.finishMarkup())
        wait("The other line stays readable") { preview.textSelection.transcript.contains(self.other) }
        XCTAssertFalse(preview.textSelection.transcript.contains("github"))
    }
}

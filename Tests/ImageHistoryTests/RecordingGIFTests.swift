import AVFoundation
import AppKit
import ImageIO
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

/// The GIF is checked by decoding it with ImageIO, never with Heybe's own code.
final class GIFWriterTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("gif-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private struct Canvas {
        let width: Int, height: Int
        var bytes: [UInt8]
        init(_ width: Int, _ height: Int, _ color: (Int, Int) -> (UInt8, UInt8, UInt8)) {
            self.width = width; self.height = height; bytes = []
            for y in 0..<height { for x in 0..<width { let c = color(x, y); bytes += [c.2, c.1, c.0, 255] } }
        }
    }
    private func write(_ frames: [(Canvas, Double)], end: Double) throws -> URL {
        let url = folder.appendingPathComponent("\(UUID()).gif"), first = frames[0].0
        let writer = try GIFWriter(url: url, width: first.width, height: first.height)
        for (canvas, time) in frames { try canvas.bytes.withUnsafeBufferPointer { try writer.add($0.baseAddress!, bytesPerRow: canvas.width * 4, at: time) } }
        try writer.finish(at: end)
        return url
    }
    private func decode(_ url: URL) throws -> (delays: [Double], frames: [[UInt8]], loops: Int?) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let file = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let loops = (file?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFLoopCount] as? Int
        var delays = [Double](), frames = [[UInt8]]()
        for index in 0..<CGImageSourceGetCount(source) {
            let gif = (CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            delays.append(gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? -1)
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, index, nil))
            var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
            pixels.withUnsafeMutableBytes {
                CGContext(data: $0.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                          space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                    .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            frames.append(pixels)
        }
        return (delays, frames, loops)
    }
    private func largestError(_ decoded: [UInt8], _ canvas: Canvas) -> Int {
        var worst = 0
        for i in 0..<canvas.width * canvas.height {
            for (d, s) in [(0, 2), (1, 1), (2, 0)] { worst = max(worst, abs(Int(decoded[i * 4 + d]) - Int(canvas.bytes[i * 4 + s]))) }
        }
        return worst
    }

    func testFlatColorsSurviveExactlyAndTheLoopIsEndless() throws {
        let canvas = Canvas(61, 37) { x, y in x < 20 ? (255, 0, 0) : y < 10 ? (12, 200, 90) : (250, 250, 250) }
        let result = try decode(write([(canvas, 0)], end: 1))
        XCTAssertEqual(result.frames.count, 1); XCTAssertEqual(largestError(result.frames[0], canvas), 0); XCTAssertEqual(result.loops, 0)
    }
    func testManyColorsStayCloseAndLongCodeStreamsDecode() throws {
        // Enough different pixels to fill the code table several times.
        let canvas = Canvas(320, 200) { x, y in (UInt8(x * 255 / 319), UInt8(y * 255 / 199), UInt8((x * 7 + y * 13) % 64)) }
        let result = try decode(write([(canvas, 0)], end: 1))
        XCTAssertLessThan(largestError(result.frames[0], canvas), 48)
    }
    func testMovingShapeIsRightInEveryFrame() throws {
        let frames = (0..<6).map { step in Canvas(80, 50) { x, y in (step * 10..<step * 10 + 12).contains(x) && (15..<30).contains(y) ? (20, 40, 60) : (240, 240, 235) } }
        let result = try decode(write(frames.enumerated().map { ($1, Double($0) / 10) }, end: 0.6))
        XCTAssertEqual(result.frames.count, 6)
        for (index, frame) in result.frames.enumerated() { XCTAssertEqual(largestError(frame, frames[index]), 0, "frame \(index)") }
        for delay in result.delays { XCTAssertEqual(delay, 0.1, accuracy: 0.001) }
    }
    func testStillPictureLastsLongerInsteadOfAddingFrames() throws {
        let a = Canvas(30, 30) { _, _ in (10, 10, 10) }, b = Canvas(30, 30) { _, _ in (200, 10, 10) }
        let result = try decode(write([(a, 0), (a, 0.1), (a, 0.2), (b, 0.3), (b, 0.4)], end: 1.5))
        XCTAssertEqual(result.delays.count, 2)
        XCTAssertEqual(result.delays[0], 0.3, accuracy: 0.001); XCTAssertEqual(result.delays[1], 1.2, accuracy: 0.001)
    }
    func testFifteenFramesASecondDoNotDrift() throws {
        let frames = (0..<30).map { step in (Canvas(20, 20) { _, _ in (UInt8(step * 8), 0, 0) }, Double(step) / 15) }
        let result = try decode(write(frames, end: 2))
        XCTAssertEqual(result.delays.reduce(0, +), 2, accuracy: 0.001)
    }

    func testVideoBecomesAGIFOfTheSameLengthAndAtMostTheGivenWidth() async throws {
        let video = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/recordings/synthetic-rgb-silent.mp4")
        let asset = AVURLAsset(url: video), length = try await asset.load(.duration).seconds
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let size = try await tracks[0].load(.naturalSize)
        let out = folder.appendingPathComponent("video.gif")
        let bytes = try await RecordingGIF.write(video, to: out, maximumWidth: Int(size.width) / 2)
        let result = try decode(out)
        XCTAssertEqual(result.delays.reduce(0, +), length, accuracy: 0.08)
        XCTAssertGreaterThan(result.frames.count, 1)
        let image = try XCTUnwrap(CGImageSourceCreateWithURL(out as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertEqual(image.width, Int(size.width) / 2); XCTAssertEqual(Double(image.height), size.height / 2, accuracy: 1)
        XCTAssertEqual(bytes, try Data(contentsOf: out).count)
    }
    func testUnreadableVideoLeavesNoGIF() async throws {
        let video = folder.appendingPathComponent("broken.mp4"), out = folder.appendingPathComponent("broken.gif")
        try Data("not a video".utf8).write(to: video)
        do { _ = try await RecordingGIF.write(video, to: out); XCTFail("must throw") } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
    }
}

final class RecordingTargetTests: XCTestCase {
    private let back = RecordingWindow(id: 1, frame: CGRect(x: 0, y: 0, width: 800, height: 600))
    private let front = RecordingWindow(id: 2, frame: CGRect(x: 100, y: 100, width: 300, height: 200))

    func testFrontWindowUnderThePointerWins() {
        XCTAssertEqual(RecordingWindow.at(CGPoint(x: 150, y: 150), in: [front, back])?.id, 2)
        XCTAssertEqual(RecordingWindow.at(CGPoint(x: 700, y: 500), in: [front, back])?.id, 1)
        XCTAssertNil(RecordingWindow.at(CGPoint(x: 900, y: 500), in: [front, back]))
    }
    func testOnlyOrdinaryVisibleWindowsAreOffered() {
        func info(_ id: Int, layer: Int = 0, alpha: Double = 1, width: Double = 400) -> [String: Any] {
            [kCGWindowNumber as String: id, kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha,
             kCGWindowBounds as String: ["X": 0.0, "Y": 0.0, "Width": width, "Height": 300.0]]
        }
        let windows = RecordingWindow.list(from: [info(1, layer: 25), info(2), info(3, alpha: 0), info(4, width: 8), info(5)])
        XCTAssertEqual(windows.map(\.id), [2, 5])
    }
    func testDragMakesAnAreaInAnyDirectionInsideTheScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 700)
        XCTAssertEqual(RecordingArea.rect(from: CGPoint(x: 400, y: 300), to: CGPoint(x: 100, y: 100), in: screen), CGRect(x: 100, y: 100, width: 300, height: 200))
        XCTAssertEqual(RecordingArea.rect(from: CGPoint(x: 900, y: 600), to: CGPoint(x: 1400, y: 900), in: screen), CGRect(x: 900, y: 600, width: 100, height: 100))
        XCTAssertNil(RecordingArea.rect(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 20, y: 200), in: screen))
    }
    func testVideoSizeIsEvenAndBounded() {
        XCTAssertEqual(RecordingArea.videoSize(CGSize(width: 401, height: 333), scale: 1), CGSize(width: 400, height: 332))
        let large = RecordingArea.videoSize(CGSize(width: 5120, height: 2880), scale: 1)
        XCTAssertEqual(large, CGSize(width: 3840, height: 2160))
        XCTAssertEqual(RecordingArea.videoSize(CGSize(width: 800, height: 600), scale: 2), CGSize(width: 1600, height: 1200))
    }
}

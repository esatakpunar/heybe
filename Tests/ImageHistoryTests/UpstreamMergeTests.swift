import AppKit
import AVFoundation
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

@MainActor final class UpstreamMergeTests: HistoryTestCase {
    func testRecordingFileTransfersPreserveMixedItemsWithoutReadingMovieBytes() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let image = try f.image()
        let movie = f.folder.appendingPathComponent("Synthetic.mov")
        try Data([0, 1, 2]).write(to: movie) // file transfer must not decode video
        let board = NSPasteboard(name: .init("merge-test-\(UUID())")); defer { board.releaseGlobally() }
        let payload = try ClipboardTransfer.imageItems([image, movie, image])
        XCTAssertTrue(ClipboardTransfer.write(payload, to: board))
        XCTAssertEqual(board.pasteboardItems?.count, 3)
        XCTAssertEqual(board.pasteboardItems?[1].string(forType: .fileURL), movie.absoluteString)
        XCTAssertNil(board.pasteboardItems?[1].data(forType: .png))
        XCTAssertEqual(board.pasteboardItems?[0].data(forType: .png), try Data(contentsOf: image))
        let symlink = f.folder.appendingPathComponent("unsafe.mov")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: movie)
        var refused = false
        do { _ = try ClipboardTransfer.imageItems([symlink]) } catch { refused = true }
        XCTAssertTrue(refused)
        XCTAssertEqual(board.pasteboardItems?.count, 3)
    }
    func testFolderCandidatesRejectSymlinksAndRestrictRecordings() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let image = try f.image()
        let watcher = ScreenshotWatcher(folder: f.inbox, anyImage: true, onNew: { _ in }, onChange: {})
        XCTAssertTrue(watcher.isCandidate(image))
        let symlink = f.inbox.appendingPathComponent("unsafe.png")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: image)
        XCTAssertFalse(watcher.isCandidate(symlink))
        let movie = f.inbox.appendingPathComponent("Synthetic.mp4"); try Data([0]).write(to: movie)
        XCTAssertFalse(watcher.isCandidate(movie)) // arbitrary watched folders only import images
        XCTAssertTrue(isRecordingFile(movie))
        XCTAssertFalse(isRecordingFile(image))
    }
    func testGeneratedRecordingThumbnailAndPinnedExpiryKeepOriginal() throws {
        let f = try SyntheticFixture(); defer { f.cleanup() }
        let movie = f.folder.appendingPathComponent("Synthetic.mov")
        let writer = try AVAssetWriter(outputURL: movie, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 16, AVVideoHeightKey: 16])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                                         kCVPixelBufferWidthKey as String: 16, kCVPixelBufferHeightKey as String: 16])
        writer.add(input)
        XCTAssertTrue(writer.startWriting()); writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32ARGB, nil, &buffer), kCVReturnSuccess)
        let pixels = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(pixels, [])
        if let address = CVPixelBufferGetBaseAddress(pixels) {
            memset(address, 120, CVPixelBufferGetBytesPerRow(pixels) * 16)
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        for frame in 0..<2 {
            let deadline = Date().addingTimeInterval(5)
            while !input.isReadyForMoreMediaData && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            XCTAssertTrue(adaptor.append(pixels, withPresentationTime: CMTime(value: Int64(frame), timescale: 1)))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        XCTAssertEqual(done.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(writer.status, .completed)
        XCTAssertTrue(makeThumbnail(movie, maxPixels: 320) != nil)
        let line = f.line()
        let ownID = try XCTUnwrap(line.hang(movie))
        XCTAssertTrue(line.items[0].isRecording)
        XCTAssertTrue(try line.togglePin(ownID))
        XCTAssertTrue(line.items[0].url != movie)
        XCTAssertTrue(line.historyFiles.isAppCopy(line.items[0].url))
        f.date += 31 * 86400; line.prune()
        XCTAssertEqual(line.items.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: movie.path))
    }
    func testToggleShortcutValidationAndUpstreamLinkAreForkSafe() {
        XCTAssertTrue(Shortcut.standard.isUsable); XCTAssertEqual(Shortcut.standard.display, "⌃⌥V")
        XCTAssertFalse(Shortcut(keyCode: -1, modifiers: .command, key: "a").isUsable)
        XCTAssertFalse(Shortcut(keyCode: 200, modifiers: .command, key: "a").isUsable)
        XCTAssertFalse(Shortcut(keyCode: 0, modifiers: .shift, key: "a").isUsable)
        XCTAssertFalse(Shortcut(keyCode: 0, modifiers: [.command, .capsLock], key: "a").isUsable)
        XCTAssertEqual(AppDelegate.updatesURL.absoluteString, "https://github.com/esatakpunar/heybe/releases")
    }
}

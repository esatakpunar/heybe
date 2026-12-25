import AVFoundation
import AppKit
import ImageIO
#if !STANDALONE_TESTS
import XCTest
@testable import Tendedero
#endif

private let sampleVideo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/recordings/synthetic-rgb-silent.mp4")

/// Stands in for ScreenCaptureKit: the "recording" is a synthetic video.
@MainActor private final class FakeCapture: ScreenCapturing {
    struct Failed: Error {}
    var target: RecordingTarget?, ended: (() -> Void)?, stops = 0, failsToStart = false, holdsStart = false
    func start(_ target: RecordingTarget, to url: URL, ended: @escaping () -> Void) async throws {
        while holdsStart { try await Task.sleep(nanoseconds: 1_000_000) }
        if failsToStart { throw Failed() }
        self.target = target; self.ended = ended
        try FileManager.default.copyItem(at: sampleVideo, to: url)
    }
    func stop() async throws { stops += 1 }
}

@MainActor final class RecordingSessionTests: HistoryTestCase {
    private var folder: URL!, capture: FakeCapture!, session: RecordingSession!
    private var choose: ((RecordingTarget?) -> Void)?, cancelled = 0, recorded = [URL](), failures = 0, allowed = true
    private func make(limit: TimeInterval = 600) {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("recording-\(UUID())")
        capture = FakeCapture()
        session = RecordingSession(folder: folder, capture: capture, limit: limit, isAllowed: { [unowned self] in allowed }) { [unowned self] done in
            choose = done; return { [unowned self] in cancelled += 1 }
        }
        session.onRecorded = { [unowned self] in recorded.append($0) }
        session.onFailure = { [unowned self] in failures += 1 }
    }
    private func clean() { try? FileManager.default.removeItem(at: folder) }
    private func wait(until done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
    }
    private var isRunning: Bool { if case .recording = session.state { true } else { false } }

    func testShortcutPicksRecordsAndSaves() throws {
        make(); defer { clean() }
        session.toggle(); XCTAssertEqual(session.state, .picking)
        choose?(.window(7)); wait { isRunning }
        XCTAssertEqual(capture.target, .window(7))
        // Nothing is in the watched folder before the file is complete.
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        session.toggle(); wait { session.state == .idle }
        let url = try XCTUnwrap(recorded.first)
        XCTAssertEqual(url.deletingLastPathComponent().path, folder.path); XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: sampleVideo))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(failures, 0)
    }
    func testShortcutOrEscCancelsTheChoice() {
        make(); defer { clean() }
        session.toggle(); session.toggle()
        XCTAssertEqual(session.state, .idle); XCTAssertEqual(cancelled, 1)
        session.toggle(); choose?(nil)
        XCTAssertEqual(session.state, .idle); XCTAssertNil(capture.target)
    }
    func testWithoutPermissionNothingStarts() {
        make(); defer { clean() }
        allowed = false; session.toggle()
        XCTAssertEqual(session.state, .idle); XCTAssertNil(choose)
    }
    func testClosedWindowKeepsWhatWasRecorded() {
        make(); defer { clean() }
        session.toggle(); choose?(.window(7)); wait { isRunning }
        capture.ended?(); wait { session.state == .idle }
        XCTAssertEqual(recorded.count, 1)
    }
    func testLateEndOfAnOldRecordingLeavesTheNewOneRunning() {
        make(); defer { clean() }
        session.toggle(); choose?(.window(7)); wait { isRunning }
        let old = capture.ended
        session.toggle(); wait { session.state == .idle }
        session.toggle(); choose?(.window(8)); wait { isRunning }
        old?()
        XCTAssertTrue(isRunning)
    }
    func testLongRecordingStopsByItself() {
        make(limit: 0.05); defer { clean() }
        session.toggle(); choose?(.window(7)); wait { !recorded.isEmpty }
        XCTAssertEqual(recorded.count, 1)
    }
    func testStopDuringTheStartIsNotLost() {
        make(); defer { clean() }
        capture.holdsStart = true
        session.toggle(); choose?(.window(7)); session.toggle()
        XCTAssertEqual(session.state, .starting)
        capture.holdsStart = false; wait { session.state == .idle }
        XCTAssertEqual(capture.stops, 1); XCTAssertEqual(recorded.count, 1)
    }
    func testFailedStartIsReportedAndCanBeRepeated() {
        make(); defer { clean() }
        capture.failsToStart = true
        session.toggle(); choose?(.window(7)); wait { session.state == .idle }
        XCTAssertEqual(failures, 1); XCTAssertTrue(recorded.isEmpty)
        capture.failsToStart = false
        session.toggle(); choose?(.window(7)); wait { isRunning }
        XCTAssertTrue(isRunning)
    }
    func testQuittingWaitsForTheRecording() {
        make(); defer { clean() }
        session.toggle(); choose?(.window(7)); wait { isRunning }
        var finished = false
        session.finish { [unowned self] in finished = true; XCTAssertEqual(recorded.count, 1) }
        XCTAssertFalse(finished); wait { finished }
        XCTAssertTrue(finished)
        var idle = false; session.finish { idle = true }; XCTAssertTrue(idle)
    }
}

/// A real encoder fed with drawn pictures.
final class RecordingMovieTests: XCTestCase {
    private func sample(_ shade: UInt8, at seconds: Double) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 200, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixels)
        let buffer = try XCTUnwrap(pixels)
        CVPixelBufferLockBaseAddress(buffer, []); memset(CVPixelBufferGetBaseAddress(buffer), Int32(shade), CVPixelBufferGetDataSize(buffer)); CVPixelBufferUnlockBaseAddress(buffer, [])
        var format: CMVideoFormatDescription?, result: CMSampleBuffer?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 600), decodeTimeStamp: .invalid)
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: try XCTUnwrap(format), sampleTiming: &timing, sampleBufferOut: &result)
        return try XCTUnwrap(result)
    }
    func testStillScreenKeepsItsWholeLength() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4"); defer { try? FileManager.default.removeItem(at: url) }
        let movie = try RecordingMovie(url: url, size: CGSize(width: 320, height: 200))
        let first = try sample(40, at: 100), second = try sample(200, at: 100.5)
        movie.queue.sync { movie.append(first); movie.append(second) }
        try await movie.finish(at: CMTime(seconds: 103, preferredTimescale: 600))
        let length = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertEqual(length, 3, accuracy: 0.1)
    }
    func testPicturesAfterTheEndAreLeftOut() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4"); defer { try? FileManager.default.removeItem(at: url) }
        let movie = try RecordingMovie(url: url, size: CGSize(width: 320, height: 200))
        let samples = try (0..<4).map { try sample(UInt8($0 * 60), at: 50 + Double($0)) }
        movie.queue.sync { samples.forEach(movie.append) }
        try await movie.finish(at: CMTime(seconds: 51.5, preferredTimescale: 600))
        let length = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertEqual(length, 1.5, accuracy: 0.1)
    }
    func testClosedWindowIsToldFromOneOnAnotherSpace() {
        var gone = RecordingWindowPresence()
        XCTAssertFalse(gone.isClosed(exists: true, isVisible: true, changedSpace: false)); XCTAssertTrue(gone.isClosed(exists: false, isVisible: false, changedSpace: false))
        var hidden = RecordingWindowPresence()
        XCTAssertEqual((0..<5).map { _ in hidden.isClosed(exists: true, isVisible: false, changedSpace: false) }, [false, false, false, false, true])
        var elsewhere = RecordingWindowPresence()
        XCTAssertFalse(elsewhere.isClosed(exists: true, isVisible: false, changedSpace: false))
        XCTAssertFalse(elsewhere.isClosed(exists: true, isVisible: false, changedSpace: true))
        for _ in 0..<20 { XCTAssertFalse(elsewhere.isClosed(exists: true, isVisible: false, changedSpace: false)) }
        // Back in view and then closed.
        XCTAssertFalse(elsewhere.isClosed(exists: true, isVisible: true, changedSpace: true))
        XCTAssertTrue((0..<5).map { _ in elsewhere.isClosed(exists: true, isVisible: false, changedSpace: false) }.last!)
    }
    func testNothingRecordedIsAFailure() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4"); defer { try? FileManager.default.removeItem(at: url) }
        let movie = try RecordingMovie(url: url, size: CGSize(width: 320, height: 200))
        do { try await movie.finish(at: CMTime(seconds: 1, preferredTimescale: 600)); XCTFail("must throw") } catch {}
    }
}

/// The finished recording in the app: history, card, GIF, deletion.
@MainActor final class RecordingCardTests: HistoryTestCase {
    @MainActor private struct Setup { let f: SyntheticFixture, store: LibraryStore, line: Line, app: AppDelegate, board: NSPasteboard
        func close() { app.screenshotCard?.dismiss(); board.releaseGlobally(); f.cleanup() } }
    private func setup() throws -> Setup {
        _ = NSApplication.shared
        let f = try SyntheticFixture()
        let store = try LibraryStore(defaults: f.defaults, inbox: f.inbox, now: { f.date }, moveToTrash: fixtureTrash(f.folder))
        let board = NSPasteboard(name: .init("recording-card-\(UUID())")); board.clearContents()
        let line = Line(defaults: f.defaults, inbox: f.inbox, now: { f.date }, library: store)
        return Setup(f: f, store: store, line: line, app: AppDelegate(line: line, watchesFiles: false, copyPasteboard: board, ownsKeyboardFocus: { true }), board: board)
    }
    private func record(_ s: Setup, as format: AppDelegate.RecordingFormat = .gif) throws -> URL {
        try FileManager.default.createDirectory(at: s.f.inbox, withIntermediateDirectories: true)
        let url = s.f.inbox.appendingPathComponent("Recording \(UUID()).mp4")
        try FileManager.default.copyItem(at: sampleVideo, to: url)
        s.app.receiveRecording(url, as: format); return url
    }
    private func wait(until done: () -> Bool) {
        let end = Date().addingTimeInterval(20)
        while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
    }

    func testRecordingShowsItsCardAndCopiesTheGIF() throws {
        let s = try setup(); defer { s.close() }
        let url = try record(s), card = try XCTUnwrap(s.app.screenshotCard)
        XCTAssertEqual(try s.store.item(card.itemID)?.fileURL?.lastPathComponent, url.lastPathComponent)
        XCTAssertEqual(try s.store.item(card.itemID)?.displayTitle, L("Screen recording"))
        XCTAssertFalse(card.gifButton.isHidden); XCTAssertFalse(card.trimButton.isHidden); XCTAssertTrue(card.editButton.isHidden)
        // Nothing has to be pressed.
        wait { card.status.stringValue.hasPrefix(L("GIF copied")) }
        let data = try XCTUnwrap(s.board.data(forType: .init("com.compuserve.gif")))
        XCTAssertGreaterThan(CGImageSourceGetCount(try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))), 1)
        let file = try XCTUnwrap(s.board.string(forType: .fileURL).flatMap(URL.init(string:)))
        XCTAssertEqual(try Data(contentsOf: file), data)
        card.copyButton.performClick(nil)
        XCTAssertEqual(s.board.string(forType: .fileURL).flatMap(URL.init(string:))?.lastPathComponent, url.lastPathComponent)
    }
    private func picture() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 240, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // The corner stays clear, as around a window.
        context.setFillColor(CGColor(srgbRed: 0, green: 0.5, blue: 1, alpha: 1)); context.fill(CGRect(x: 20, y: 0, width: 380, height: 240))
        return try XCTUnwrap(context.makeImage())
    }
    func testWindowScreenshotIsCopiedShownAndDeletedLikeOwnFiles() throws {
        let s = try setup(); defer { s.close() }
        let image = try picture(); var asked: RecordingTarget?
        s.app.takePicture = { asked = $0; return (image, 2) }
        s.app.takeScreenshot(of: .window(9)); wait { s.app.screenshotCard != nil }
        let card = try XCTUnwrap(s.app.screenshotCard), record = try XCTUnwrap(s.store.item(card.itemID)), url = try XCTUnwrap(record.fileURL)
        XCTAssertEqual(asked, .window(9)); XCTAssertEqual(record.displayTitle, L("Screenshot"))
        XCTAssertFalse(card.editButton.isHidden); XCTAssertTrue(card.gifButton.isHidden)
        XCTAssertEqual(s.board.data(forType: .png), try Data(contentsOf: url))
        let saved = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: url)))
        XCTAssertEqual([saved.pixelsWide, saved.pixelsHigh], [400, 240]); XCTAssertEqual(saved.size.width, 200, accuracy: 0.5)
        XCTAssertEqual(saved.colorAt(x: 2, y: 2)?.alphaComponent, 0)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
        try s.store.trash([card.itemID]); XCTAssertEqual(try s.store.deletePermanently([card.itemID]), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
    func testFailedScreenshotLeavesNothing() throws {
        let s = try setup(); defer { s.close() }
        var asked = false
        s.app.takePicture = { _ in asked = true; throw RecordingTarget.Failure.targetGone }
        s.app.takeScreenshot(of: .window(9)); wait { asked }; RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertNil(s.app.screenshotCard); XCTAssertNil(s.board.types?.first)
        XCTAssertTrue((try? FileManager.default.contentsOfDirectory(atPath: s.f.inbox.path))?.filter { $0.hasPrefix("Capture") }.isEmpty ?? true)
    }
    func testVideoIsReadyToPasteAndMakesNoGIF() throws {
        let s = try setup(); defer { s.close() }
        let url = try record(s, as: .video), card = try XCTUnwrap(s.app.screenshotCard)
        XCTAssertEqual(s.board.string(forType: .fileURL).flatMap(URL.init(string:))?.lastPathComponent, url.lastPathComponent)
        XCTAssertNil(s.board.data(forType: .init("com.compuserve.gif"))); XCTAssertEqual(card.status.stringValue, L("Copied"))
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertFalse(FileManager.default.fileExists(atPath: s.line.historyFiles.gifFile(for: card.itemID).path))
        // The other format is still one click away.
        card.gifButton.performClick(nil); wait { card.status.stringValue == L("GIF copied") }
        XCTAssertNotNil(s.board.data(forType: .init("com.compuserve.gif")))
    }
    func testNewerCopyIsNotReplacedByAFinishedGIF() throws {
        let s = try setup(); defer { s.close() }
        _ = try record(s); let card = try XCTUnwrap(s.app.screenshotCard)
        s.board.clearContents(); s.board.setString("newer", forType: .string)
        wait { card.status.stringValue.hasPrefix("GIF ") }
        XCTAssertEqual(s.board.string(forType: .string), "newer"); XCTAssertNil(s.board.data(forType: .init("com.compuserve.gif")))
    }
    func testAutomaticCopyCanBeOff() throws {
        let s = try setup(); defer { s.close() }
        ScreenshotCardSettings(defaults: s.f.defaults).copiesAutomatically = false
        _ = try record(s, as: .video); XCTAssertNil(s.board.types?.first)
        _ = try record(s); let card = try XCTUnwrap(s.app.screenshotCard)
        wait { card.status.stringValue.hasPrefix("GIF ") }
        XCTAssertNil(s.board.types?.first)
    }
    func testDeletingPermanentlyRemovesVideoAndGIF() throws {
        let s = try setup(); defer { s.close() }
        let url = try record(s), id = try XCTUnwrap(s.app.screenshotCard?.itemID), gif = s.line.historyFiles.gifFile(for: id)
        wait { FileManager.default.fileExists(atPath: gif.path) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: gif.path))
        try s.store.trash([id]); XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try s.store.deletePermanently([id]), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path)); XCTAssertFalse(FileManager.default.fileExists(atPath: gif.path))
    }
    func testShortcutIsOnUntilItIsTurnedOff() throws {
        let s = try setup(); defer { s.close() }
        XCTAssertEqual(s.line.captureShortcut(.gif)?.title, "⌃⌥S"); XCTAssertEqual(s.line.captureShortcut(.screenshot)?.title, "⌃⌥A"); XCTAssertEqual(s.line.captureShortcut(.video)?.title, "⌃⌥W")
        s.line.saveCaptureShortcut(nil, for: .gif)
        XCTAssertNil(s.line.captureShortcut(.gif)); XCTAssertNotNil(s.line.captureShortcut(.screenshot), "each has its own setting")
        s.line.saveCaptureShortcut(CaptureShortcut.gif.standard, for: .gif); XCTAssertEqual(s.line.captureShortcut(.gif)?.title, "⌃⌥S")
    }
    /// The three buttons share one line in every language.
    func testRecordingButtonsFitInEveryLanguage() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/Tendedero/Resources")
        for folder in try FileManager.default.contentsOfDirectory(at: resources, includingPropertiesForKeys: nil) where folder.pathExtension == "lproj" {
            let words = try XCTUnwrap(NSDictionary(contentsOf: folder.appendingPathComponent("Localizable.strings")) as? [String: String])
            let row = NSStackView(views: try ["Copy GIF", "Copy video", "Trim"].map { CardButton(title: try XCTUnwrap(words[$0])) }); row.spacing = 6
            XCTAssertLessThanOrEqual(row.fittingSize.width, ScreenshotCard.size.width - 20, folder.lastPathComponent)
        }
    }
}

/// The choice of a window or area, driven by events without showing anything.
@MainActor final class RecordingPickerTests: XCTestCase {
    private var picked: [RecordingTarget?] = []
    private let front = RecordingWindow(id: 1, frame: CGRect(x: 100, y: 100, width: 300, height: 200))
    private let back = RecordingWindow(id: 2, frame: CGRect(x: 200, y: 150, width: 400, height: 300))
    private func make() throws -> (RecordingPicker, RecordingOverlay) {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("needs a screen") }
        let picker = RecordingPicker(windows: [front, back], screens: [screen]) { [unowned self] in picked.append($0) }
        return (picker, try XCTUnwrap(picker.overlays.first))
    }
    private func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, on overlay: RecordingOverlay) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: overlay.view.bounds.height - y), modifierFlags: [], timestamp: 0, windowNumber: overlay.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    private func key(_ code: UInt16, shift: Bool = false) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? .shift : [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
    }
    func testClickTakesTheFrontWindow() throws {
        let (picker, overlay) = try make(), view = overlay.view
        view.mouseMoved(with: try mouse(.mouseMoved, 250, 200, on: overlay)); XCTAssertEqual(picker.highlighted, front)
        view.mouseMoved(with: try mouse(.mouseMoved, 500, 400, on: overlay)); XCTAssertEqual(picker.highlighted, back)
        view.mouseDown(with: try mouse(.leftMouseDown, 250, 200, on: overlay)); view.mouseUp(with: try mouse(.leftMouseUp, 252, 201, on: overlay))
        XCTAssertEqual(picked, [.window(1)])
    }
    func testClickOnTheDesktopTakesTheScreen() throws {
        let (picker, overlay) = try make()
        overlay.view.mouseDown(with: try mouse(.leftMouseDown, 20, 20, on: overlay)); overlay.view.mouseUp(with: try mouse(.leftMouseUp, 20, 20, on: overlay))
        withExtendedLifetime(picker) {}
        XCTAssertEqual(picked, [.area(overlay.view.screenFrame, display: overlay.display)])
    }
    func testDragTakesAnAreaAndASlipDoesNot() throws {
        let (picker, overlay) = try make(), view = overlay.view
        view.mouseDown(with: try mouse(.leftMouseDown, 300, 300, on: overlay)); view.mouseDragged(with: try mouse(.leftMouseDragged, 310, 310, on: overlay)); view.mouseUp(with: try mouse(.leftMouseUp, 310, 310, on: overlay))
        XCTAssertTrue(picked.isEmpty)
        view.mouseDown(with: try mouse(.leftMouseDown, 400, 350, on: overlay)); view.mouseDragged(with: try mouse(.leftMouseDragged, 120, 130, on: overlay)); view.mouseUp(with: try mouse(.leftMouseUp, 120, 130, on: overlay))
        XCTAssertEqual(picked, [.area(CGRect(x: 120, y: 130, width: 280, height: 220), display: overlay.display)])
        withExtendedLifetime(picker) {}
    }
    func testKeyboardAloneIsEnough() throws {
        let (picker, overlay) = try make(), view = overlay.view
        view.keyDown(with: try key(48)); XCTAssertEqual(picker.highlighted, front)
        view.keyDown(with: try key(48)); XCTAssertEqual(picker.highlighted, back)
        view.keyDown(with: try key(48, shift: true)); XCTAssertEqual(picker.highlighted, front)
        view.keyDown(with: try key(36)); XCTAssertEqual(picked, [.window(1)])
    }
    func testEscCancelsOnce() throws {
        let (picker, overlay) = try make()
        overlay.view.keyDown(with: try key(53)); picker.finish(.window(2))
        XCTAssertEqual(picked, [nil])
    }
}

import AVFoundation
import AppKit
import ScreenCaptureKit

/// Writes the pictures of one recording to an MP4. Used only on its queue.
final class RecordingMovie: @unchecked Sendable {
    enum Failure: Error { case empty }
    let queue = DispatchQueue(label: "local.clipboardline.recording")
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private var first: CMTime?, last: CMSampleBuffer?

    init(url: URL, size: CGSize) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            // Small text needs more than the default rate.
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(max(2_000_000, size.width * size.height * 5))]
        ])
        input.expectsMediaDataInRealTime = true
        writer.add(input); writer.movieFragmentInterval = .invalid
        guard writer.startWriting() else { throw writer.error ?? Failure.empty }
    }
    func append(_ sample: CMSampleBuffer) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard writer.status == .writing else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        if first == nil { first = time; writer.startSession(atSourceTime: time) }
        else if let last, time <= CMSampleBufferGetPresentationTimeStamp(last) { return }
        if input.isReadyForMoreMediaData, input.append(sample) { last = sample }
    }
    /// A still screen sends no new pictures, so the last one is repeated at the end.
    func finish(at end: CMTime) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                guard let last, writer.status == .writing else { writer.cancelWriting(); return done.resume(throwing: writer.error ?? Failure.empty) }
                let repeated = end - CMTime(value: 1, timescale: 30)
                var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: repeated, decodeTimeStamp: .invalid), copy: CMSampleBuffer?
                if repeated > CMSampleBufferGetPresentationTimeStamp(last), input.isReadyForMoreMediaData,
                   CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: last, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy) == noErr,
                   let copy { input.append(copy) }
                input.markAsFinished()
                // Otherwise the last picture would last as long as the pause before it.
                // Pictures later than the end, such as of a closed window, are left out.
                writer.endSession(atSourceTime: max(end, (first ?? end) + CMTime(value: 1, timescale: 30)))
                writer.finishWriting { [self] in
                    if writer.status == .completed { done.resume() } else { done.resume(throwing: writer.error ?? Failure.empty) }
                }
            }
        }
    }
}

/// Tells a closed, hidden or minimized window from one left on another Space.
struct RecordingWindowPresence {
    private var misses = 0, isElsewhere = false
    mutating func isClosed(exists: Bool, isVisible: Bool, changedSpace: Bool) -> Bool {
        guard exists else { return true }
        if isVisible { misses = 0; isElsewhere = false; return false }
        if changedSpace { isElsewhere = true }
        misses += 1
        // The change of Space may be announced a moment after the window left.
        return !isElsewhere && misses >= 5
    }
}

@MainActor protocol ScreenCapturing: AnyObject {
    /// `ended` is called when macOS ends the recording, such as after the window closed.
    func start(_ target: RecordingTarget, to url: URL, ended: @escaping () -> Void) async throws
    func stop() async throws
}

extension RecordingTarget {
    enum Failure: Error { case targetGone }
    /// What ScreenCaptureKit needs for a picture or video of the target; the size is in points.
    @MainActor func capture() async throws -> (SCContentFilter, SCStreamConfiguration, CGSize) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let configuration = SCStreamConfiguration()
        configuration.scalesToFit = true; configuration.capturesAudio = false
        configuration.pixelFormat = kCVPixelFormatType_32BGRA; configuration.colorSpaceName = CGColorSpace.sRGB
        switch self {
        case let .window(id):
            guard let window = content.windows.first(where: { $0.windowID == id }) else { throw Failure.targetGone }
            configuration.ignoreShadowsSingleWindow = true
            return (SCContentFilter(desktopIndependentWindow: window), configuration, window.frame.size)
        case let .area(rect, display: id):
            guard let display = content.displays.first(where: { $0.displayID == id }) else { throw Failure.targetGone }
            configuration.sourceRect = rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            // The dimmed choice may still be fading from the screen.
            let own = content.windows.filter { $0.owningApplication?.processID == getpid() && $0.windowLayer == Int(CGWindowLevelForKey(.screenSaverWindow)) }
            return (SCContentFilter(display: display, excludingWindows: own), configuration, rect.size)
        }
    }
}

@MainActor final class ScreenRecorder: NSObject, ScreenCapturing {
    private typealias Failure = RecordingTarget.Failure
    private var stream: SCStream?, movie: RecordingMovie?, output: Output?
    private var watch: Timer?, closedAt: CMTime?, spaceObserver: NSObjectProtocol?

    func start(_ target: RecordingTarget, to url: URL, ended: @escaping () -> Void) async throws {
        let (filter, configuration, size) = try await target.capture()
        let video = RecordingArea.videoSize(size, scale: CGFloat(filter.pointPixelScale))
        configuration.width = Int(video.width); configuration.height = Int(video.height)
        configuration.showsCursor = true
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30); configuration.queueDepth = 6
        configuration.shouldBeOpaque = true
        let movie = try RecordingMovie(url: url, size: video), output = Output(movie: movie, ended: ended)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: output)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: movie.queue)
        try await stream.startCapture()
        self.stream = stream; self.movie = movie; self.output = output; closedAt = nil
        if case let .window(id) = target { watchWindow(id, ended: ended) }
    }
    /// macOS goes on recording an empty picture after the window closed.
    private func watchWindow(_ id: CGWindowID, ended: @escaping () -> Void) {
        var presence = RecordingWindowPresence(), lastSeen = CMClockGetTime(CMClockGetHostTimeClock()), changedSpace = false
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in changedSpace = true }
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.closedAt == nil else { return }
                let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first
                let isVisible = info?[kCGWindowIsOnscreen as String] as? Bool == true
                if isVisible { lastSeen = CMClockGetTime(CMClockGetHostTimeClock()) }
                guard presence.isClosed(exists: info != nil, isVisible: isVisible, changedSpace: changedSpace) else { changedSpace = false; return }
                self.closedAt = lastSeen; ended()
            }
        }
        RunLoop.main.add(timer, forMode: .common); watch = timer
    }
    func stop() async throws {
        guard let stream, let movie else { throw Failure.targetGone }
        let end = closedAt ?? CMClockGetTime(CMClockGetHostTimeClock())
        watch?.invalidate(); watch = nil
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }; spaceObserver = nil
        self.stream = nil; self.movie = nil
        // Fails when macOS already ended the stream; what was recorded is still saved.
        try? await stream.stopCapture()
        output = nil
        try await movie.finish(at: end)
    }

    private final class Output: NSObject, SCStreamOutput, SCStreamDelegate {
        private let movie: RecordingMovie
        private let ended: () -> Void
        init(movie: RecordingMovie, ended: @escaping () -> Void) { self.movie = movie; self.ended = ended }
        func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
            guard type == .screen, sample.isValid,
                  let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
                  info[.status] as? Int == SCFrameStatus.complete.rawValue else { return }
            movie.append(sample)
        }
        func stream(_ stream: SCStream, didStopWithError error: Error) {
            let ended = ended
            DispatchQueue.main.async { ended() }
        }
    }
}

/// One recording from the choice of a window to the finished file.
@MainActor final class RecordingSession {
    enum State: Equatable { case idle, picking, starting, recording(since: Date), saving }

    private(set) var state = State.idle { didSet { if state != oldValue { onStateChange() } } }
    var onStateChange: () -> Void = {}
    var onRecorded: (URL) -> Void = { _ in }
    var onFailure: () -> Void = {}
    /// Shows the choice; nil means it was cancelled. Returns how to take it away.
    var pick: (@escaping (RecordingTarget?) -> Void) -> () -> Void
    var isAllowed: () -> Bool
    private let capture: ScreenCapturing
    private let folder: URL, limit: TimeInterval
    private var cancelPicking: (() -> Void)?
    private var file: URL?, timer: Timer?, outline: RecordingOutline?
    private var stopsWhenStarted = false
    private var waiting = [() -> Void]()

    init(folder: URL, capture: ScreenCapturing, limit: TimeInterval = 600, isAllowed: @escaping () -> Bool,
         pick: @escaping (@escaping (RecordingTarget?) -> Void) -> () -> Void) {
        self.folder = folder; self.capture = capture; self.limit = limit; self.isAllowed = isAllowed; self.pick = pick
    }
    var isRecording: Bool { switch state { case .starting, .recording, .saving: true; case .idle, .picking: false } }

    /// The shortcut: starts, cancels the choice, or stops.
    func toggle() {
        switch state {
        case .idle:
            guard isAllowed() else { return }
            state = .picking
            cancelPicking = pick { [weak self] target in
                guard let self, self.state == .picking else { return }
                self.cancelPicking = nil
                if let target { self.start(target) } else { self.state = .idle }
            }
        case .picking: cancelPicking?(); cancelPicking = nil; state = .idle
        case .starting, .recording: stop()
        case .saving: break
        }
    }
    /// Runs `done` once nothing is being recorded any more, so quitting loses nothing.
    func finish(_ done: @escaping () -> Void) {
        if state == .picking { toggle() }
        guard isRecording else { return done() }
        waiting.append(done); stop()
    }

    private func start(_ target: RecordingTarget) {
        state = .starting; stopsWhenStarted = false
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4"); self.file = file
        if case let .area(rect, display) = target { outline = RecordingOutline(around: rect, display: display) }
        Task {
            do {
                try await capture.start(target, to: file) { [weak self] in if self?.file == file { self?.stop() } }
                state = .recording(since: Date())
                let timer = Timer(timeInterval: limit, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.stop() } }
                RunLoop.main.add(timer, forMode: .common); self.timer = timer
                if stopsWhenStarted { stop() }
            } catch {
                log.error("Recording could not start: \(error.localizedDescription, privacy: .private)")
                fail(file)
            }
        }
    }
    private func stop() {
        if state == .starting { stopsWhenStarted = true; return }
        guard case .recording = state, let file else { return }
        state = .saving; timer?.invalidate(); timer = nil; outline?.close(); outline = nil
        Task {
            do {
                try await capture.stop()
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                // Moved only when complete: the folder is watched for new files.
                let final = folder.appendingPathComponent("Recording \(UUID().uuidString).mp4")
                try FileManager.default.moveItem(at: file, to: final)
                self.file = nil
                onRecorded(final); end()
            } catch {
                log.error("Recording could not be saved: \(error.localizedDescription, privacy: .private)")
                fail(file)
            }
        }
    }
    private func fail(_ file: URL) {
        try? FileManager.default.removeItem(at: file)
        self.file = nil; outline?.close(); outline = nil
        onFailure(); end()
    }
    private func end() {
        state = .idle
        let done = waiting; waiting = []; done.forEach { $0() }
    }
}

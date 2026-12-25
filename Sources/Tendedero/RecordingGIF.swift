import AVFoundation
import Accelerate

/// Turns a recording into a GIF.
enum RecordingGIF {
    enum Failure: Error { case unreadable }
    static let framesPerSecond = 15.0
    static let maximumWidth = 960
    /// Longer recordings become a GIF only on request; a video is much smaller.
    static let automaticLimit: TimeInterval = 30

    /// Returns the size of the GIF in bytes. Nothing is left behind on failure.
    @discardableResult
    static func write(_ video: URL, to destination: URL, maximumWidth: Int = maximumWidth) async throws -> Int {
        let asset = AVURLAsset(url: video)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.unreadable }
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw Failure.unreadable }
        let partial = destination.deletingLastPathComponent().appendingPathComponent(".\(UUID()).gif")
        defer { try? FileManager.default.removeItem(at: partial) }
        let task = Task.detached(priority: .userInitiated) { try encode(asset, track: track, duration: duration, to: partial, maximumWidth: maximumWidth) }
        let bytes = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        guard rename(partial.path, destination.path) == 0 else { throw Failure.unreadable }
        return bytes
    }

    private static func encode(_ asset: AVAsset, track: AVAssetTrack, duration: Double, to url: URL, maximumWidth: Int) throws -> Int {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Failure.unreadable }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Failure.unreadable }
        var writer: GIFWriter?, scaled = [UInt8](), size = (width: 0, height: 0)
        var first: Double?, waiting: (buffer: CVPixelBuffer, slot: Int)?
        func add(_ buffer: CVPixelBuffer, slot: Int) throws {
            CVPixelBufferLockBaseAddress(buffer, .readOnly); defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw Failure.unreadable }
            let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
            if writer == nil {
                size.width = min(width, max(1, maximumWidth)); size.height = max(1, Int((Double(height * size.width) / Double(width)).rounded()))
                scaled = [UInt8](repeating: 0, count: size.width * size.height * 4)
                writer = try GIFWriter(url: url, width: size.width, height: size.height)
            }
            let time = Double(slot) / framesPerSecond
            if width == size.width, height == size.height {
                try writer?.add(base.assumingMemoryBound(to: UInt8.self), bytesPerRow: row, at: time); return
            }
            try scaled.withUnsafeMutableBufferPointer { target in
                var from = vImage_Buffer(data: base, height: UInt(height), width: UInt(width), rowBytes: row)
                var to = vImage_Buffer(data: target.baseAddress, height: UInt(size.height), width: UInt(size.width), rowBytes: size.width * 4)
                guard vImageScale_ARGB8888(&from, &to, nil, vImage_Flags(kvImageHighQualityResampling)) == kvImageNoError else { throw Failure.unreadable }
                try writer?.add(target.baseAddress!, bytesPerRow: size.width * 4, at: time)
            }
        }
        var reading = true
        while reading {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let sample = output.copyNextSampleBuffer() else { reading = false; return }
                guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds, start = first ?? time
                first = start
                // Of the pictures in one slot, only the last is used.
                let slot = Int((time - start) * framesPerSecond + 0.001)
                if let waiting, waiting.slot != slot { try add(waiting.buffer, slot: waiting.slot) }
                waiting = (buffer, slot)
            }
        }
        guard reader.status == .completed, let last = waiting else { throw reader.error ?? Failure.unreadable }
        try add(last.buffer, slot: last.slot)
        guard let writer else { throw Failure.unreadable }
        try writer.finish(at: max(duration, Double(last.slot + 1) / framesPerSecond))
        return writer.byteCount
    }
}

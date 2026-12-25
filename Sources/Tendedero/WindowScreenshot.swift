import AppKit
import ScreenCaptureKit
import UniformTypeIdentifiers

/// A picture of one window or a part of the screen, in full resolution.
enum WindowScreenshot {
    enum Failure: Error { case notWritten }

    @MainActor static func take(_ target: RecordingTarget) async throws -> (image: CGImage, scale: CGFloat) {
        let (filter, configuration, size) = try await target.capture(), scale = CGFloat(filter.pointPixelScale)
        configuration.width = Int((size.width * scale).rounded()); configuration.height = Int((size.height * scale).rounded())
        configuration.showsCursor = false; configuration.captureResolution = .best
        return (try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration), scale)
    }
    /// The file appears in the watched folder only when it is complete.
    static func save(_ image: CGImage, scale: CGFloat, in folder: URL) throws -> URL {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw Failure.notWritten }
        // Like the pictures of macOS, so other apps show it at the size of the window.
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure.notWritten }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = folder.appendingPathComponent("Capture \(UUID().uuidString).png")
        try (data as Data).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return url
    }
}

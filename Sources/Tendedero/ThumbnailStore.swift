import AppKit
import AVFoundation

/// Only two decodes can run at once. A fling replaces the pending work with
/// its latest visible range, rather than queuing every card it passed.
@MainActor
final class ThumbnailStore {
    struct Key: Hashable {
        let url: URL
        let pixels: Int
    }
    private var cache = [Key: (image: NSImage, cost: Int)]()
    private var recency = [Key]()
    private(set) var cachedBytes = 0
    var cachedCount: Int { cache.count }
    static let maximumBytes = 32 * 1024 * 1024
    static let maximumCount = 64
    private var wanted: [Key] = []
    private var inFlight = Set<Key>()
    private var failed = Set<Key>()
    private var delivered = Set<Key>()
    var onLoad: (() -> Void)?
    private(set) var decodeCount = 0
    private(set) var peakConcurrentDecodes = 0
    private(set) var decodedOnMainThread = false
    var pendingCount: Int { inFlight.count }

    struct Stats { let decodes: Int; let concurrent: Int; let onMain: Bool; let cachedCount: Int; let cachedBytes: Int; let pending: Int }
    var stats: Stats { Stats(decodes: decodeCount, concurrent: peakConcurrentDecodes, onMain: decodedOnMainThread, cachedCount: cachedCount, cachedBytes: cachedBytes, pending: pendingCount) }
    private func key(_ url: URL, _ pixels: Int) -> Key { Key(url: url.standardizedFileURL, pixels: pixels) }
    func image(for url: URL, pixels: Int) -> NSImage? {
        let key = key(url, pixels)
        guard let value = cache[key] else { return nil }
        recency.removeAll { $0 == key }; recency.append(key); return value.image
    }
    private func insert(_ image: NSImage, key: Key, cost: Int) {
        guard cost <= Self.maximumBytes else { return }
        if let old = cache.removeValue(forKey: key) { cachedBytes -= old.cost }; recency.removeAll { $0 == key }
        while cache.count >= Self.maximumCount || cachedBytes + cost > Self.maximumBytes {
            guard !recency.isEmpty else { break }; let oldest = recency.removeFirst()
            if let old = cache.removeValue(forKey: oldest) { cachedBytes -= old.cost }
        }
        cache[key] = (image, cost); recency.append(key); cachedBytes += cost
    }
    func request(_ urls: [URL], pixels: Int) {
        // An oversized visible/prefetched set must not endlessly decode the
        // entries evicted by its own cache budget. Prefer viewport order.
        let capacity = min(Self.maximumCount, max(1, Self.maximumBytes / (max(1, pixels) * max(1, pixels) * 4)))
        var seen = Set<Key>()
        wanted = Array(urls.map { key($0, pixels) }.filter { seen.insert($0).inserted }.prefix(capacity))
        failed.formIntersection(Set(wanted))
        delivered.formIntersection(Set(wanted))
        schedule()
    }
    private func schedule() {
        for key in wanted {
            guard inFlight.count < 2 else { break }
            guard !inFlight.contains(key), !failed.contains(key), !delivered.contains(key), cache[key] == nil else { continue }
            inFlight.insert(key); decodeCount += 1
            peakConcurrentDecodes = max(peakConcurrentDecodes, inFlight.count)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let onMain = Thread.isMainThread
                let cg = decodeThumbnail(key.url, maxPixels: key.pixels)
                DispatchQueue.main.async { self?.complete(key, image: cg, onMain: onMain) }
            }
        }
    }
    private func complete(_ key: Key, image: CGImage?, onMain: Bool) {
        inFlight.remove(key); decodedOnMainThread = decodedOnMainThread || onMain
        delivered.insert(key)
        if let image {
            let thumbnail = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            insert(thumbnail, key: key, cost: image.bytesPerRow * image.height)
        } else { failed.insert(key) }
        if wanted.contains(key) { onLoad?() }
        schedule()
    }
}

/// Screen recordings, as macOS saves them.
func isRecordingFile(_ url: URL) -> Bool {
    ["mov", "mp4"].contains(url.pathExtension.lowercased())
}

func makeThumbnail(_ url: URL, maxPixels: Int) -> NSImage? {
    guard let cg = decodeThumbnail(url, maxPixels: maxPixels) else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
}

func decodeThumbnail(_ url: URL, maxPixels: Int, maxSourcePixels: Int64 = Int64(ImageMarkupRenderer.maximumPixelCount)) -> CGImage? {
    if isRecordingFile(url) { return firstFrame(url, maxPixels: maxPixels) }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
    guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
          let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
          width > 0, height > 0 else { return nil }
    let (pixels, overflow) = Int64(width).multipliedReportingOverflow(by: Int64(height))
    guard !overflow, pixels <= maxSourcePixels else { return nil }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
    return cg
}

/// A recording shows its first frame.
private func firstFrame(_ url: URL, maxPixels: Int) -> CGImage? {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: maxPixels, height: maxPixels)
    guard let cg = try? generator.copyCGImage(at: .zero, actualTime: nil) else { return nil }
    return cg
}

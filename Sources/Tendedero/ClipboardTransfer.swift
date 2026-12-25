import AppKit

/// Build the entire transfer before replacing a pasteboard. Tests use a named
/// pasteboard; constructing these objects never reads the system clipboard.
@MainActor enum ClipboardTransfer {
    enum Failure: Error, LocalizedError {
        case unreadableImage, tooLarge
        var errorDescription: String? { self == .tooLarge ? L("This selection is too large to copy; select fewer items") : L("Selected files could not be read; nothing was copied") }
    }
    /// A stored image is copied at any size the shelf accepted; only the clipboard payload is bounded.
    private static let maximumPayloadBytes = 128 * 1024 * 1024
    static func imageItems(_ urls: [URL]) throws -> [NSPasteboardItem] {
        var total = 0
        return try urls.map { url in
            guard HistoryFiles(inbox: url.deletingLastPathComponent()).isRegularFile(url),
                  let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  (isRecordingFile(url) || size <= maximumPayloadBytes) else { throw Failure.unreadableImage }
            if isRecordingFile(url) {
                let item = NSPasteboardItem()
                item.setString(url.absoluteString, forType: .fileURL)
                return item
            }
            let png: Data
            if url.pathExtension.lowercased() == "png" { png = try Data(contentsOf: url) }
            else {
                // Other formats are decoded to make the PNG, so their header dimensions are bounded first.
                guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                      CGImageSourceGetCount(source) > 0 else { throw Failure.unreadableImage }
                for frame in 0..<CGImageSourceGetCount(source) {
                    guard let properties = CGImageSourceCopyPropertiesAtIndex(source, frame, nil) as? [CFString: Any],
                          let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
                          let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
                          width > 0, height > 0 else { throw Failure.unreadableImage }
                    guard width <= ImageMarkupRenderer.maximumPixelCount / height else { throw Failure.tooLarge }
                }
                guard let image = NSImage(contentsOf: url), let tiff = image.tiffRepresentation,
                      let bitmap = NSBitmapImageRep(data: tiff), let data = bitmap.representation(using: .png, properties: [:]) else {
                    throw Failure.unreadableImage
                }
                png = data
            }
            total += png.count
            guard total <= maximumPayloadBytes else { throw Failure.tooLarge }
            let item = NSPasteboardItem()
            item.setData(png, forType: .png)
            item.setString(url.absoluteString, forType: .fileURL)
            return item
        }
    }
    /// The animation itself for editors, and the file for apps that upload one.
    static func gifItems(_ url: URL) throws -> [NSPasteboardItem] {
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { throw Failure.unreadableImage }
        let item = NSPasteboardItem()
        if size <= maximumPayloadBytes { item.setData(try Data(contentsOf: url), forType: .init("com.compuserve.gif")) }
        item.setString(url.absoluteString, forType: .fileURL)
        return [item]
    }
    static func textItems(_ values: [String]) -> [NSPasteboardItem] {
        guard !values.isEmpty else { return [] }
        // Most text editors request only the first plain-text representation.
        // It therefore contains every selected entry in shelf order.
        let item = NSPasteboardItem()
        item.setString(values.joined(separator: "\n\n"), forType: .string)
        return [item]
    }
    static func linkItems(_ urls: [String]) -> [NSPasteboardItem] {
        guard !urls.isEmpty else { return [] }
        let item = NSPasteboardItem()
        item.setString(urls.joined(separator: "\n\n"), forType: .string)
        if urls.count == 1 { item.setString(urls[0], forType: .URL) }
        return [item]
    }
    /// The pasteboard the watchers read. Tests point it at their own.
    static var watchedName = NSPasteboard.Name.general
    /// Copying an item that is already in the history must not record it again.
    /// `recorded` is for new content, such as text taken out of an image: the
    /// watchers then treat it like a copy from any other app, with the same
    /// source settings and the same exclusions.
    @MainActor @discardableResult
    static func write(_ items: [NSPasteboardItem], to pasteboard: NSPasteboard = .general, recorded: Bool = false) -> Bool {
        guard !items.isEmpty else { return false }
        // Protected content must not travel to the user's other devices.
        if items.contains(where: { $0.types.contains(.init("org.nspasteboard.ConcealedType")) }) { pasteboard.prepareForNewContents(with: .currentHostOnly) }
        else { pasteboard.clearContents() }
        let success = pasteboard.writeObjects(items)
        if success, !recorded, pasteboard.name == watchedName {
            ClipboardWatcher.recordOwnCopy(changeCount: pasteboard.changeCount)
        }
        return success
    }
}

struct ShelfDragItem {
    let id: UUID
    let sourceURL: URL
    let writer: NSPasteboardWriting
    let image: NSImage?
}

import AppKit

/// What to record. All coordinates count from the top left of the main screen,
/// as the window list and ScreenCaptureKit do.
enum RecordingTarget: Equatable {
    case window(CGWindowID)
    case area(CGRect, display: CGDirectDisplayID)
}

struct RecordingWindow: Equatable {
    let id: CGWindowID
    let frame: CGRect

    /// Ordinary windows on screen, front to back. Reading their frames needs no permission.
    static func onScreen() -> [RecordingWindow] {
        list(from: CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
    }
    static func list(from info: [[String: Any]]) -> [RecordingWindow] {
        info.compactMap { entry in
            guard entry[kCGWindowLayer as String] as? Int == 0, (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let id = entry[kCGWindowNumber as String] as? Int, let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), frame.width >= RecordingArea.minimumSide, frame.height >= RecordingArea.minimumSide else { return nil }
            return RecordingWindow(id: CGWindowID(id), frame: frame)
        }
    }
    static func at(_ point: CGPoint, in windows: [RecordingWindow]) -> RecordingWindow? { windows.first { $0.frame.contains(point) } }
}

enum RecordingArea {
    static let minimumSide: CGFloat = 32
    /// The hardware encoder takes no larger H.264 pictures on every Mac.
    private static let longest: CGFloat = 3840, shortest: CGFloat = 2160

    /// The dragged area, or nil when it is too small to be meant.
    static func rect(from start: CGPoint, to end: CGPoint, in screen: CGRect) -> CGRect? {
        let area = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
            .intersection(screen).integral
        return area.width >= minimumSide && area.height >= minimumSide ? area : nil
    }
    /// H.264 needs even sides.
    static func videoSize(_ size: CGSize, scale: CGFloat) -> CGSize {
        let width = size.width * scale, height = size.height * scale
        let fit = min(1, longest / max(width, height), shortest / min(width, height))
        func even(_ value: CGFloat) -> CGFloat { max(2, (value * fit / 2 + 0.001).rounded(.down) * 2) }
        return CGSize(width: even(width), height: even(height))
    }
}
